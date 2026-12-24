--- The rest of `tools/`: the eslint/prettier pair and the deprecated-help
--- helper. Between them they own four user commands, a `BufWritePre` hook and
--- a diagnostics interceptor, and none of it had a spec.
---
--- Every case here is one that ran green in the shipped code by doing nothing
--- observable -- a toggle that toggled nothing, a config probe that answered
--- for the wrong tool, two formatters started in the same tick, a "set this
--- mapping once" guard that never matched. That is the shape a suite misses:
--- the failures are silent, and each needs a project on disk or a client
--- behaving a particular way before it says anything at all.

local file_uri = require("lib.nvim.uri")
local uv = vim.uv or vim.loop

---@param files table<string, string>  # relative path -> contents
---@return string dir
local function project(files)
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  for name, contents in pairs(files) do
    vim.fn.writefile(vim.split(contents, "\n", { plain = true }), dir .. "/" .. name)
  end
  return dir
end

local tracker = dofile(vim.fn.getcwd() .. "/TESTS/support/scratch.lua")

describe("lsp.tools.eslint_prettier.core.check_config", function()
  -- the buffers and windows a case makes go with it (TESTS/support/scratch.lua)
  local done_tracking
  before_each(function()
    done_tracking = tracker.track()
  end)
  after_each(function()
    done_tracking()
  end)

  local check

  before_each(function()
    package.loaded["lsp.tools.eslint_prettier.core.check_config"] = nil
    check = require("lsp.tools.eslint_prettier.core.check_config")
  end)

  -- `package.json` counted for *both* tools as soon as it held either key,
  -- because one substring search answered both questions. A project carrying
  -- nothing but `.prettierrc` and `{ "prettier": {} }` therefore ran
  -- `eslint_d` on every save; measured live, eslint_d's own answer was
  -- "Could not find config file."
  it("does not let one tool's package.json key answer for the other", function()
    local eslint_only = project({ ["package.json"] = '{ "name": "x", "eslintConfig": {} }' })
    assert.is_true(check.has_eslint(eslint_only))
    assert.is_false(check.has_prettier(eslint_only), "eslintConfig counted as a prettier config")

    local prettier_only = project({ ["package.json"] = '{ "name": "y", "prettier": {} }' })
    assert.is_true(check.has_prettier(prettier_only))
    assert.is_false(check.has_eslint(prettier_only), "a prettier key counted as an eslint config")
  end)

  -- The substring search could not tell a declaration from a dependency
  -- either: `"prettier": "^3.3.3"` under devDependencies is in almost every
  -- JS project, configured or not.
  it("does not count prettier appearing as a devDependency", function()
    local dir = project({
      ["package.json"] = '{ "name": "z", "devDependencies": { "prettier": "^3.3.3" } }',
    })
    assert.is_false(check.has_prettier(dir))
  end)

  -- Flat config has been ESLint's default since v9 and is all v10 reads. It
  -- was absent from the pattern list, so a project scaffolded any time in the
  -- last two years got "No eslint config found in project root; skipping".
  it("recognises flat eslint config", function()
    local dir = project({ ["eslint.config.js"] = "export default []" })
    assert.is_true(check.has_eslint(dir))
  end)

  -- The names the two tools document. Each has to count as a config, and has to
  -- mark its directory as the project root: with no package.json next to it the
  -- root was the repository, where the config is not.
  it("knows every config file name the tools document", function()
    local find_root = require("lsp.tools.eslint_prettier.core.find_root")
    local names = { has_eslint = {}, has_prettier = { ".prettierrc" } }
    for _, ext in ipairs({ "js", "mjs", "cjs", "ts", "mts", "cts" }) do
      table.insert(names.has_eslint, "eslint.config." .. ext)
      table.insert(names.has_prettier, "prettier.config." .. ext)
      table.insert(names.has_prettier, ".prettierrc." .. ext)
    end
    for _, ext in ipairs({ "json", "yml", "yaml", "json5", "toml" }) do
      table.insert(names.has_prettier, ".prettierrc." .. ext)
    end

    local missed = {}
    for has, files in pairs(names) do
      for _, name in ipairs(files) do
        local repo = project({ [".git"] = "gitdir: elsewhere" })
        vim.fn.mkdir(repo .. "/web/src", "p")
        vim.fn.writefile({ "" }, repo .. "/web/" .. name)
        if not check[has](repo .. "/web") then
          missed[#missed + 1] = has .. ": " .. name
        end
        local buf = vim.fn.bufadd(repo .. "/web/src/a.ts")
        if vim.fs.basename(find_root(buf) or "") ~= "web" then
          missed[#missed + 1] = "find_root: " .. name
        end
      end
    end
    table.sort(missed)
    assert.are.same({}, missed)
  end)

  it("answers false for an unnamed buffer's nil root", function()
    assert.is_false(check.has_eslint(nil))
    assert.is_false(check.has_prettier(nil))
  end)
end)

describe("lsp.tools.eslint_prettier", function()
  -- the buffers and windows a case makes go with it (TESTS/support/scratch.lua)
  local done_tracking
  before_each(function()
    done_tracking = tracker.track()
  end)
  after_each(function()
    done_tracking()
  end)

  local dir, buf, spawned, pending, cwds

  ---@return table usercmds module, wired to a stubbed spawn
  local function reload_with_stubbed_spawn()
    spawned, pending, cwds = {}, {}, {}
    package.loaded["lib.nvim.cross.uv.spawn_capture"] = function(argv, opts, on_done)
      cwds[argv[1]] = vim.fs.normalize(opts.cwd)
      spawned[#spawned + 1] = argv[1]
      pending[#pending + 1] = on_done
    end
    for _, mod in ipairs({
      "lsp.tools.eslint_prettier.eslint.fix",
      "lsp.tools.eslint_prettier.prettier.format",
      "lsp.tools.eslint_prettier.usercmds",
      "lsp.tools.eslint_prettier.autocmds",
    }) do
      package.loaded[mod] = nil
    end
    require("lsp.tools.eslint_prettier.eslint").set_eslint_bin("ESLINT")
    require("lsp.tools.eslint_prettier.prettier").set_prettier_bin("PRETTIER")
    return require("lsp.tools.eslint_prettier.usercmds")
  end

  before_each(function()
    dir = project({
      ["package.json"] = '{ "name": "proj", "eslintConfig": {}, "prettier": {} }',
      ["a.ts"] = "const a = 1",
    })
    vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/a.ts"))
    buf = vim.api.nvim_get_current_buf()
  end)

  after_each(function()
    package.loaded["lib.nvim.cross.uv.spawn_capture"] = nil
    for _, mod in ipairs({
      "lsp.tools.eslint_prettier.eslint.fix",
      "lsp.tools.eslint_prettier.prettier.format",
      "lsp.tools.eslint_prettier.usercmds",
      "lsp.tools.eslint_prettier.autocmds",
    }) do
      package.loaded[mod] = nil
    end
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
  end)

  -- libuv: a killed process has exit code 0 plus the signal.
  it("a tool ended by a signal is not reported as done", function()
    reload_with_stubbed_spawn()
    local said, notify = {}, vim.notify
    vim.notify = function(msg)
      said[#said + 1] = msg
    end
    local code
    require("lsp.tools.eslint_prettier.eslint.fix").eslint_fix(buf, function(c)
      code = c
    end)
    require("lsp.tools.eslint_prettier.prettier.format").prettier_format(buf)
    for _, on_done in ipairs(pending) do
      on_done({ ok = false, code = 0, signal = 9, stdout = "", stderr = "" })
    end
    vim.wait(200, function()
      return #said >= 2
    end, 10)
    vim.notify = notify
    assert.equals(137, code)
    local all = table.concat(said, "\n")
    assert.is_nil(all:find("eslint_d: fixed", 1, true))
    assert.is_nil(all:find("prettier: formatted", 1, true))
    assert.is_truthy(all:find("prettier failed", 1, true))
  end)

  -- Both tools rewrite the same path on disk. Started in one tick they race,
  -- and the slower one's write is the file's final state -- the other's work
  -- is simply gone. Measured with a 2 s eslint stub and an instant prettier
  -- one: prettier finished at ~0.1 s, eslint at ~2 s, and the file held
  -- `ESLINT_WROTE_THIS` alone. The command's own description says "then".
  it(":LintAndFormat starts prettier only after eslint has exited", function()
    local usercmds = reload_with_stubbed_spawn()
    usercmds.attach({})

    vim.cmd("LintAndFormat")
    assert.are.same({ "ESLINT" }, spawned, "prettier was started before eslint had exited")

    pending[1]({ code = 0, stdout = "", stderr = "" })
    assert.are.same({ "ESLINT", "PRETTIER" }, spawned, "prettier never ran after eslint")
  end)

  -- The same ordering on the save path, which is where it actually bites --
  -- and on `BufWritePost`, so the formatters never hold the file open while
  -- Neovim is still writing it. Measured on a 25.8 MB buffer against the
  -- `BufWritePre` version: `:w` took 233 ms, the formatter got to the path
  -- first and died with "Der Prozess kann nicht auf die Datei zugreifen, da
  -- sie von einem anderen Prozess verwendet wird", and the file was left
  -- unformatted.
  it("the save hook runs after the write, and prettier only after eslint", function()
    reload_with_stubbed_spawn()
    local autocmds = require("lsp.tools.eslint_prettier.autocmds")
    vim.bo[buf].filetype = "typescript"
    autocmds.attach({ _enabled = true, filetypes = { "typescript" } })

    vim.api.nvim_exec_autocmds("BufWritePre", { buffer = buf })
    assert.are.same({}, spawned, "a formatter was started while Neovim was still writing")

    vim.api.nvim_exec_autocmds("BufWritePost", { buffer = buf })
    assert.are.same({ "ESLINT" }, spawned, "prettier was started before eslint had exited")

    pending[1]({ code = 0, stdout = "", stderr = "" })
    assert.are.same({ "ESLINT", "PRETTIER" }, spawned)
  end)

  -- `:w copy.ts` writes another file and leaves the buffer modified, and
  -- `BufWritePost` fires for the buffer all the same. The formatters write a
  -- modified buffer before they start, so the original was overwritten with
  -- the changes the user had just put somewhere else.
  it("the save hook leaves the buffer's own file alone on `:w copy.ts`", function()
    reload_with_stubbed_spawn()
    vim.bo[buf].filetype = "typescript"
    require("lsp.tools.eslint_prettier.autocmds").attach({
      _enabled = true,
      filetypes = { "typescript" },
    })
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "const b = 2" })

    vim.cmd("silent write " .. vim.fn.fnameescape(dir .. "/copy.ts"))

    assert.are.same({ "const b = 2" }, vim.fn.readfile(dir .. "/copy.ts"))
    assert.are.same({ "const a = 1" }, vim.fn.readfile(dir .. "/a.ts"))
    assert.are.same({}, spawned)
  end)

  -- eslint takes seconds and the user goes on typing. prettier writes a
  -- modified buffer before it starts: over eslint's fix on disk, with the
  -- half-typed line in it.
  it("prettier does not follow eslint into a buffer edited or deleted meanwhile", function()
    local usercmds = reload_with_stubbed_spawn()
    usercmds.attach({})
    vim.bo[buf].filetype = "typescript"
    require("lsp.tools.eslint_prettier.autocmds").attach({
      _enabled = true,
      filetypes = { "typescript" },
    })

    for _, start in ipairs({ "LintAndFormat", "silent write" }) do
      spawned, pending = {}, {}
      vim.cmd(start)
      assert.are.same({ "ESLINT" }, spawned, start)
      vim.fn.writefile({ "ESLINT WROTE THIS" }, dir .. "/a.ts")
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "const half =" })
      pending[1]({ code = 2, stdout = "", stderr = "" })
      assert.are.same({ "ESLINT WROTE THIS" }, vim.fn.readfile(dir .. "/a.ts"), start)
      assert.are.same({ "ESLINT" }, spawned, start)
      vim.cmd("silent edit!")
    end

    spawned, pending = {}, {}
    vim.cmd("LintAndFormat")
    vim.api.nvim_buf_delete(buf, { force = true })
    pending[1]({ code = 2, stdout = "", stderr = "" })
    assert.are.same({ "ESLINT" }, spawned)
  end)

  -- eslint exits 1 when a problem is left that `--fix` cannot solve, and has
  -- written its other fixes by then. The buffer kept the old text, and the next
  -- `:w` ran into "the file has changed since reading it".
  it("shows what eslint fixed when it exits 1 over the rest", function()
    reload_with_stubbed_spawn()
    local notify, autoread = vim.notify, vim.o.autoread
    vim.notify = function() end
    vim.o.autoread = true
    require("lsp.tools.eslint_prettier.eslint.fix").eslint_fix(buf)
    vim.fn.writefile({ "const a = 1; // fixed by eslint" }, dir .. "/a.ts")
    pending[1]({ code = 1, stdout = "1 problem", stderr = "" })
    vim.wait(200, function()
      return false
    end, 50)
    vim.notify, vim.o.autoread = notify, autoread
    assert.are.same(
      { "const a = 1; // fixed by eslint" },
      vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    )
  end)

  -- A monorepo keeps one config at the top and a package.json per package. The
  -- nearest package.json was the only place looked at: "No eslint config found".
  it("finds the config above the package, up to the repository", function()
    local usercmds = reload_with_stubbed_spawn()
    usercmds.attach({})
    require("lsp.tools.eslint_prettier.autocmds").attach({
      _enabled = true,
      filetypes = { "typescript" },
    })
    local notify = vim.notify
    vim.notify = function() end

    -- macOS: tempname() is below /tmp, a link to /private/tmp, and a buffer may
    -- carry the resolved name. Both sides are compared resolved.
    ---@param folder string|nil
    ---@return string|nil
    local function real(folder)
      return folder and vim.fs.normalize(uv.fs_realpath(folder) or folder)
    end

    ---@param files table<string, string>
    ---@param start string
    ---@param pkg string|nil
    ---@return string root, string[] ran
    local function run(files, start, pkg)
      local root = vim.fs.normalize(project(files))
      vim.fn.mkdir(root .. "/pkg/src", "p")
      vim.fn.writefile({ pkg or '{ "name": "pkg" }' }, root .. "/pkg/package.json")
      vim.fn.writefile({ "const a = 1" }, root .. "/pkg/src/a.ts")
      vim.cmd("silent edit " .. vim.fn.fnameescape(root .. "/pkg/src/a.ts"))
      vim.bo.filetype = "typescript"
      spawned, pending, cwds = {}, {}, {}
      vim.cmd(start)
      if spawned[1] == "ESLINT" then
        pending[1]({ code = 0, stdout = "", stderr = "" })
      end
      return root, spawned
    end

    local ok, err = pcall(function()
      local top = {
        [".git"] = "gitdir: elsewhere",
        ["eslint.config.js"] = "export default []",
        [".prettierrc"] = "{}",
      }
      for start, want in pairs({
        EslintFix = { "ESLINT" },
        PrettierFormat = { "PRETTIER" },
        LintAndFormat = { "ESLINT", "PRETTIER" },
        ["silent write"] = { "ESLINT", "PRETTIER" },
      }) do
        local root, ran = run(top, start)
        assert.are.same(want, ran, start)
        for _, tool in ipairs(want) do
          assert.are.equal(real(root), real(cwds[tool]), start .. ": " .. tool)
        end
      end

      -- Each tool has its own answer: the package's eslint config is nearer.
      local root = run(top, "LintAndFormat", '{ "eslintConfig": {} }')
      assert.are.same(
        { ESLINT = real(root .. "/pkg"), PRETTIER = real(root) },
        vim.tbl_map(real, cwds)
      )

      -- No repository around it: a config further up is somebody else's.
      local _, ran = run({ [".prettierrc"] = "{}" }, "PrettierFormat")
      assert.are.same({}, ran, "outside a repository")
    end)
    vim.notify = notify
    assert(ok, err)
  end)

  -- `setup({ binaries = ... })` called `set_bins` on the fix/format modules.
  -- Neither has such a field, so the documented way to point the tool at a
  -- binary of your own raised "attempt to call field 'set_bins' (a nil value)"
  -- and took the rest of `setup` -- the user commands and the save hook --
  -- down with it.
  it("setup() accepts custom binary paths instead of raising", function()
    for _, mod in ipairs({
      "lsp.tools.eslint_prettier",
      "lsp.tools.eslint_prettier.eslint",
      "lsp.tools.eslint_prettier.prettier",
    }) do
      package.loaded[mod] = nil
    end
    local ep = require("lsp.tools.eslint_prettier")

    local ok, err = pcall(ep.setup, {
      binaries = { eslint = "C:/tools/eslint_d.cmd", prettier = "C:/tools/prettier.cmd" },
    })
    assert.is_true(ok, "setup raised: " .. tostring(err))
    assert.are.equal(
      "C:/tools/eslint_d.cmd",
      require("lsp.tools.eslint_prettier.eslint").get_eslint_bin()
    )
    assert.are.equal(
      "C:/tools/prettier.cmd",
      require("lsp.tools.eslint_prettier.prettier").get_prettier_bin()
    )
  end)

  -- On Windows npm installs eslint_d and prettier as `.cmd` files: `executable`
  -- finds them through PATHEXT, but libuv's spawn of the bare name does not, so
  -- `:EslintFix` and `:PrettierFormat` answered "failed to spawn" every time
  -- (found by the feature sheet TESTS/sheets/lint-and-format.sheet.lua). Next
  -- to the `.cmd` npm puts an extensionless sh shim that `exepath()` prefers and
  -- Windows cannot start either; the stand-ins here get one too. The resolved
  -- binary is the absolute path of the program a spawn can start: the `.cmd` on
  -- Windows, the script itself elsewhere.
  it("resolves eslint_d and prettier on PATH to a path a spawn can start", function()
    local executable = require("lib.nvim.cross.executable")
    local windows = require("lib.nvim.cross.platform.is_windows")()
    local names = { "eslint_d", "prettier" }
    local fake = require("testing.fake_programs").new(names)
    if windows then
      for _, name in ipairs(names) do
        vim.fn.writefile({ "#!/bin/sh", "exit 0" }, fake.dir .. "/" .. name)
      end
    end
    local mods = { "lsp.tools.eslint_prettier.eslint", "lsp.tools.eslint_prettier.prettier" }
    local function forget()
      for _, name in ipairs(names) do
        executable.clear(name)
        executable.clear(name .. ".cmd")
      end
      for _, mod in ipairs(mods) do
        package.loaded[mod] = nil
      end
    end
    local got = {}
    fake:with_path(function()
      forget()
      got.eslint_d = require("lsp.tools.eslint_prettier.eslint").get_eslint_bin()
      got.prettier = require("lsp.tools.eslint_prettier.prettier").get_prettier_bin()
    end)
    forget()
    local function canon(path)
      path = vim.fs.normalize(path or "")
      return windows and path:lower() or path
    end
    for _, name in ipairs(names) do
      assert.are.equal(
        canon(fake.dir .. "/" .. name .. (windows and ".cmd" or "")),
        canon(got[name]),
        name
      )
    end
    fake:close()
  end)

  -- `not not not not x` is `x`. The command reported a toggle and changed
  -- nothing: `_enabled` measured true before the call and true after two of
  -- them, while `doc/autorun.md` promises it flips the flag and then says
  -- which way it went.
  it(":ToggleLintFormatOnSave actually flips the flag", function()
    local usercmds = require("lsp.tools.eslint_prettier.usercmds")
    local ctx = { _enabled = true }
    usercmds.attach(ctx)

    vim.cmd("ToggleLintFormatOnSave")
    assert.is_false(ctx._enabled, "the toggle left autorun on")
    vim.cmd("ToggleLintFormatOnSave")
    assert.is_true(ctx._enabled)
  end)
end)

describe("lsp.tools.deprecated_help", function()
  -- the buffers and windows a case makes go with it (TESTS/support/scratch.lua)
  local done_tracking
  before_each(function()
    done_tracking = tracker.track()
  end)
  after_each(function()
    done_tracking()
  end)

  local defaults

  before_each(function()
    for _, mod in ipairs({
      "lsp.tools.deprecated_help",
      "lsp.tools.deprecated_help.defaults",
      "lsp.tools.deprecated_help.helper",
      "lsp.tools.deprecated_help.lsp.lua_ls.lua_ls",
    }) do
      package.loaded[mod] = nil
    end
    defaults = require("lsp.tools.deprecated_help.defaults")
  end)

  -- `setup({ keymap = "<leader>lh" })` is the example in this module's own
  -- header and the only call the README shows. Nothing read it: the keymap
  -- reached `defaults` through `opts.lua_ls.keymap` and nowhere else, so the
  -- documented call measured `<leader>oh` afterwards, unchanged.
  it("honours the top-level `keymap` its own example passes", function()
    require("lsp.tools.deprecated_help").setup({ keymap = "<leader>lh" })
    assert.are.equal("<leader>lh", defaults.keymap)
  end)

  it("takes `keymap = false` (no key, no hint text)", function()
    local opts = { keymap = false }
    require("lsp.tools.deprecated_help").setup(opts)
    assert.is_false(defaults.keymap)
    assert.are.equal("", opts.diagnostic_hint)
  end)

  it("names the configured key in the diagnostic hint", function()
    local opts = { keymap = "<leader>lh" }
    require("lsp.tools.deprecated_help").setup(opts)
    assert.truthy(opts.diagnostic_hint:find("<leader>lh", 1, true))
  end)

  it("keeps the default key for a malformed keymap, with a warning", function()
    local real, seen = vim.notify, {}
    vim.notify = function(msg)
      seen[#seen + 1] = tostring(msg)
    end
    require("lsp.tools.deprecated_help").setup({ keymap = 3 })
    vim.notify = real
    assert.are.equal("<leader>oh", defaults.keymap)
    assert.truthy(seen[#seen] and seen[#seen]:find("keymap", 1, true))
  end)

  it("still lets an explicit lua_ls.keymap win", function()
    require("lsp.tools.deprecated_help").setup({
      keymap = "<leader>a",
      lua_ls = { keymap = "<leader>b" },
    })
    assert.are.equal("<leader>b", defaults.keymap)
  end)

  -- Neovim stores a mapping under the resolved key sequence: `<leader>oh`
  -- comes back out of `nvim_buf_get_keymap` as `\oh`. The guard compared
  -- against the notation it was handed, so it never matched and "once" was
  -- never once -- a user's own buffer-local `<leader>oh` was replaced without
  -- a word.
  it("set_buf_keymap_once leaves a mapping that is already there alone", function()
    local helper = require("lsp.tools.deprecated_help.helper")
    local b = vim.api.nvim_create_buf(false, true)
    vim.keymap.set("n", "<leader>oh", "<cmd>echo 1<cr>", { buffer = b, desc = "the user's own" })

    helper.set_buf_keymap_once(b, "<leader>oh", function() end, { desc = "deprecated_help's" })

    local maps = vim.api.nvim_buf_get_keymap(b, "n")
    assert.are.equal(1, #maps)
    assert.are.equal("the user's own", maps[1].desc, "the user's mapping was overwritten")
    vim.api.nvim_buf_delete(b, { force = true })
  end)

  -- `defaults.keymap` is documented as opening help for the *last* detected
  -- symbol. It used to get that only as a side effect of the broken guard
  -- re-setting the mapping on every diagnostic; with the guard fixed the
  -- mapping is installed once, so the symbol has to be looked up at press
  -- time rather than captured in the closure.
  it("the mapping opens the last deprecated symbol, not the first", function()
    local file = vim.fn.tempname() .. ".lua"
    vim.fn.writefile({ "vim.tbl_add_reverse_lookup(t)", "vim.lsp.buf_get_clients()" }, file)
    vim.cmd("edit " .. vim.fn.fnameescape(file))
    local buf = vim.api.nvim_get_current_buf()

    require("lsp.tools.deprecated_help").setup()
    local lua_ls = require("lsp.tools.deprecated_help.lsp.lua_ls.lua_ls")
    local opened = {}
    ---@diagnostic disable-next-line: duplicate-set-field
    lua_ls.show_help = function(_, symbol)
      opened[#opened + 1] = symbol
    end

    local dispatch
    local client_id = vim.lsp.start({
      name = "lua_ls",
      cmd = function(dispatchers)
        dispatch = dispatchers
        return {
          request = function(method, _, cb)
            if cb then
              cb(nil, method == "initialize" and { capabilities = {} } or {})
            end
            return true, 1
          end,
          notify = function()
            return true
          end,
          is_closing = function()
            return false
          end,
          terminate = function() end,
        }
      end,
      -- A fresh client per case: `vim.lsp.start` reuses one whose config
      -- matches, and a reused client never calls `cmd` again -- the second
      -- case would get no `dispatchers` at all.
    }, {
      bufnr = buf,
      reuse_client = function()
        return false
      end,
    })

    ---@param line integer
    ---@param to integer
    ---@param msg string
    local function diag(line, to, msg)
      return {
        range = {
          start = { line = line, character = 4 },
          ["end"] = { line = line, character = to },
        },
        severity = vim.diagnostic.severity.WARN,
        message = msg,
      }
    end

    dispatch.notification("textDocument/publishDiagnostics", {
      uri = file_uri.from_buf(buf),
      diagnostics = {
        diag(0, 26, "Field `tbl_add_reverse_lookup` is deprecated."),
        diag(1, 23, "Field `buf_get_clients` is deprecated."),
      },
    })
    vim.wait(200, function()
      return false
    end)

    local maps = vim.api.nvim_buf_get_keymap(buf, "n")
    local rhs
    for _, m in ipairs(maps) do
      if m.lhs == vim.api.nvim_replace_termcodes(defaults.keymap, true, true, true) then
        rhs = m.callback
      end
    end
    assert.is_function(rhs, "no mapping was installed for a deprecated symbol")
    rhs()
    -- `lsp.buf_get_clients`, not `buf_get_clients`: the symbol is the text the
    -- diagnostic range covers, minus the blacklisted `vim.api.`/`vim.fn.`/
    -- `vim.uv.` prefixes, and `vim.lsp.` is not one of them.
    assert.are.same({ "lsp.buf_get_clients" }, opened, "the mapping froze on the first symbol")

    local c = vim.lsp.get_client_by_id(client_id)
    if c then
      c:stop(true)
    end
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
  end)

  -- The interceptor is two stacked wrappers around
  -- `textDocument/publishDiagnostics`, which is exactly the arrangement that
  -- fails silently when it is wrong. It is not: the diagnostic still reaches
  -- `vim.diagnostic`, unmodified.
  it("does not swallow the diagnostics it intercepts", function()
    local file = vim.fn.tempname() .. ".lua"
    vim.fn.writefile({ "vim.tbl_add_reverse_lookup(t)" }, file)
    vim.cmd("edit " .. vim.fn.fnameescape(file))
    local buf = vim.api.nvim_get_current_buf()

    require("lsp.tools.deprecated_help").setup()

    local dispatch
    local client_id = vim.lsp.start({
      name = "lua_ls",
      cmd = function(dispatchers)
        dispatch = dispatchers
        return {
          request = function(method, _, cb)
            if cb then
              cb(nil, method == "initialize" and { capabilities = {} } or {})
            end
            return true, 1
          end,
          notify = function()
            return true
          end,
          is_closing = function()
            return false
          end,
          terminate = function() end,
        }
      end,
      -- A fresh client per case: `vim.lsp.start` reuses one whose config
      -- matches, and a reused client never calls `cmd` again -- the second
      -- case would get no `dispatchers` at all.
    }, {
      bufnr = buf,
      reuse_client = function()
        return false
      end,
    })

    dispatch.notification("textDocument/publishDiagnostics", {
      uri = file_uri.from_buf(buf),
      diagnostics = {
        {
          range = { start = { line = 0, character = 4 }, ["end"] = { line = 0, character = 26 } },
          severity = vim.diagnostic.severity.WARN,
          message = "Field `tbl_add_reverse_lookup` is deprecated.",
        },
      },
    })
    vim.wait(200, function()
      return false
    end)

    local got = vim.diagnostic.get(buf)
    assert.are.equal(1, #got)
    assert.are.equal("Field `tbl_add_reverse_lookup` is deprecated.", got[1].message)

    local c = vim.lsp.get_client_by_id(client_id)
    if c then
      c:stop(true)
    end
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
  end)

  -- A range counts in the client's encoding (UTF-16 for lua_ls), and it was
  -- used as a byte column: one umlaut before the call and `:help` was asked
  -- for `m.tbl_add_reverse_looku`.
  it("reads the symbol behind an umlaut", function()
    local b = vim.api.nvim_create_buf(false, true)
    local line = 'x["äö"] = vim.tbl_islist(t)'
    vim.api.nvim_buf_set_lines(b, 0, -1, false, { line })
    local from = assert(line:find("vim.tbl_islist", 1, true)) - 1
    local catch = require("lsp.tools.deprecated_help.lsp.lua_ls.catch")
    for _, encoding in ipairs({ "utf-16", "utf-8" }) do
      local first = vim.str_utfindex(line, encoding, from)
      local symbol = catch.extract_symbol(b, {
        message = "Deprecated.",
        range = {
          start = { line = 0, character = first },
          ["end"] = { line = 0, character = first + #"vim.tbl_islist" },
        },
      }, encoding)
      assert.are.equal("vim.tbl_islist", symbol, encoding)
    end
  end)

  -- For an empty range or one over several lines the word at its start is
  -- taken. It was `<cword>`: the word under the user's cursor, anywhere.
  it("falls back to the word at the range, not the one under the cursor", function()
    vim.cmd("new")
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "elsewhere" })
    local b = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(b, 0, -1, false, { "ü = getfenv(1)", "" })
    local helper = require("lsp.tools.deprecated_help.helper")
    local start = { line = 0, character = 5 }
    assert.are.equal("getfenv", helper.get_text_for_range(b, { start = start, ["end"] = start }))
    assert.are.equal(
      "getfenv",
      helper.get_text_for_range(b, { start = start, ["end"] = { line = 1, character = 0 } })
    )
  end)

  it("names no key in the notification when `keymap = false`", function()
    local b = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_name(b, vim.fn.tempname() .. ".lua")
    vim.api.nvim_buf_set_lines(b, 0, -1, false, { "getfenv(1)" })
    local lsp_common = require("lsp.tools.deprecated_help.lsp_common")
    require("lsp.tools.deprecated_help").setup({ keymap = false })

    local seen, real_notify, real_get = {}, vim.notify, vim.lsp.get_client_by_id
    vim.notify = function(msg)
      seen[#seen + 1] = tostring(msg)
    end
    vim.lsp.get_client_by_id = function()
      return { id = 1, name = "lua_ls", offset_encoding = "utf-16" }
    end
    local ok, err = pcall(lsp_common.server_callbacks.lua_ls, nil, {
      uri = file_uri.from_buf(b),
      diagnostics = {
        {
          message = "Deprecated.",
          code = "deprecated",
          severity = 2,
          tags = { 2 },
          range = { start = { line = 0, character = 0 }, ["end"] = { line = 0, character = 7 } },
        },
      },
    }, { client_id = 1 }, {})
    vim.wait(50, function()
      return #seen > 0
    end, 5)
    vim.notify, vim.lsp.get_client_by_id = real_notify, real_get
    assert.is_true(ok, tostring(err))
    assert.are.equal(1, #seen)
    assert.truthy(seen[1]:find("Deprecated.", 1, true))
    assert.is_nil(seen[1]:find("Press", 1, true), seen[1])
  end)

  -- `buf_symbol_cache` was a plain per-bufnr table cleared by no event: a
  -- buffer's entry (and whatever `set_buf_keymap_once` had already keyed to
  -- it) stayed alive for the rest of the session even after the buffer was
  -- deleted, growing by one entry per buffer ever visited (PERF-53).
  it("drops a buffer's cached symbols once the buffer is deleted", function()
    local helper = require("lsp.tools.deprecated_help.helper")
    local b = vim.api.nvim_create_buf(false, true)

    helper.ensure_buf_cache(b)
    assert.is_not_nil(helper.buf_symbol_cache[b])

    vim.api.nvim_buf_delete(b, { force = true })

    assert.is_nil(helper.buf_symbol_cache[b])
  end)
end)

describe("lsp.tools.deprecated_help display", function()
  -- the buffers and windows a case makes go with it (TESTS/support/scratch.lua)
  local done_tracking
  before_each(function()
    done_tracking = tracker.track()
  end)
  after_each(function()
    done_tracking()
  end)

  local defaults, help_float, lua_ls

  ---@return integer[]
  local function floats()
    local out = {}
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_win_get_config(win).relative ~= "" then
        out[#out + 1] = win
      end
    end
    return out
  end

  before_each(function()
    for _, mod in ipairs({
      "lsp.tools.deprecated_help",
      "lsp.tools.deprecated_help.defaults",
      "lsp.tools.deprecated_help.help_float",
      "lsp.tools.deprecated_help.lsp.lua_ls.lua_ls",
    }) do
      package.loaded[mod] = nil
    end
    defaults = require("lsp.tools.deprecated_help.defaults")
    help_float = require("lsp.tools.deprecated_help.help_float")
    lua_ls = require("lsp.tools.deprecated_help.lsp.lua_ls.lua_ls")
  end)

  after_each(function()
    for _, win in ipairs(floats()) do
      pcall(vim.api.nvim_win_close, win, true)
    end
    vim.cmd("silent! helpclose")
    for _, mod in ipairs({
      "lsp.tools.deprecated_help",
      "lsp.tools.deprecated_help.defaults",
      "lsp.tools.deprecated_help.help_float",
      "lsp.tools.deprecated_help.lsp.lua_ls.lua_ls",
    }) do
      package.loaded[mod] = nil
    end
  end)

  it("defaults to hover, in the tool and in lsp.nvim's DEFAULTS", function()
    assert.are.equal("hover", defaults.display)
    assert.are.equal("hover", require("lsp.config.DEFAULTS").tools.deprecated_help.display)
  end)

  it("takes display from setup and falls back to hover for an unknown value", function()
    require("lsp.tools.deprecated_help").setup({ display = "help" })
    assert.are.equal("help", defaults.display)
    require("lsp.tools.deprecated_help").setup({ display = "split" })
    assert.are.equal("hover", defaults.display)
  end)

  it("tries the symbol with vim. in front first, because the detected symbol loses it", function()
    assert.are.same({
      "vim.lsp.buf_get_clients",
      "vim.lsp.buf_get_clients()",
      "lsp.buf_get_clients",
      "lsp.buf_get_clients()",
    }, help_float.candidates("lsp.buf_get_clients"))
    assert.are.same({ "vim.x", "vim.x()" }, help_float.candidates("vim.x"))
  end)

  -- `split()` is a Vimscript function; a deprecated symbol of lua_ls is Lua.
  it("prefers the Lua API over the Vimscript function of the same name", function()
    local lines = help_float.lookup("split")
    assert.is_table(lines)
    assert.truthy(lines[1]:find("*vim.split()*", 1, true), lines[1])
  end)

  -- `deprecated.txt` defines its tags as bullets, the tag in the middle of the
  -- line; read as headings the entry ran on through every following bullet.
  it("cuts a bullet entry to its own line and its indented continuation", function()
    local lines = {
      "• *vim.a()*		Use |vim.b()| instead.",
      "  Still about a.",
      "• *vim.c()*		Use |vim.d()| instead.",
      "",
      "OPTIONS",
    }
    assert.are.same({ lines[1], lines[2] }, help_float.section(lines, "vim.a()"))
    assert.are.same({ lines[3] }, help_float.section(lines, "vim.c()"))
  end)

  it("shows one bullet of Neovim's own deprecated.txt, not the list after it", function()
    local file = vim.api.nvim_get_runtime_file("doc/deprecated.txt", false)[1]
    assert.is_string(file, "no deprecated.txt in the runtime")
    local tag
    for _, line in ipairs(vim.fn.readfile(file)) do
      tag = line:match("^%s*%S+%s+%*([^%s*]+)%*%s+%S")
      if tag then
        break
      end
    end
    assert.is_string(tag, "deprecated.txt has no bullet entry any more")
    local lines = help_float.lookup(tag)
    assert.is_table(lines)
    assert.truthy(
      #lines <= 3,
      ("%d lines for %s:\n%s"):format(#lines, tag, table.concat(lines, "\n"))
    )
  end)

  it("cuts an entry at the next tag after text, at a separator and at the cap", function()
    local lines = {
      "intro",
      "                                                  *a.alias*",
      "a({x})                                                *a()*",
      "    Does a.",
      "",
      "b({y})                                                *b()*",
      "    Does b.",
      "==============================================================================",
      "c                                                     *c*",
    }
    assert.are.same(
      { "                                                  *a.alias*", lines[3], "    Does a." },
      help_float.section(lines, "a.alias")
    )
    assert.are.same({ lines[6], "    Does b." }, help_float.section(lines, "b()"))
    assert.are.same({ lines[3], "    Does a.", "..." }, help_float.section(lines, "a()", 2))
    assert.is_nil(help_float.section(lines, "missing"))
  end)

  it("finds a real entry of Neovim's own help", function()
    local lines = help_float.lookup("tbl_contains")
    assert.is_table(lines, "vim.tbl_contains() was not found in the runtime help")
    assert.truthy(lines[1]:find("*vim.tbl_contains()*", 1, true))
  end)

  it("hover opens a float and keeps the window; help mode opens :help", function()
    local win = vim.api.nvim_get_current_win()
    lua_ls.show_help(vim.api.nvim_get_current_buf(), "tbl_contains")
    assert.are.equal(1, #floats(), "no float was opened")
    assert.are.equal(win, vim.api.nvim_get_current_win(), "the focus moved")
    for _, w in ipairs(floats()) do
      vim.api.nvim_win_close(w, true)
    end

    defaults.display = "help"
    lua_ls.show_help(vim.api.nvim_get_current_buf(), "vim.tbl_contains()")
    assert.are.equal("help", vim.bo.buftype)
    assert.are.equal(0, #floats())
  end)

  -- The symbol comes from the buffer or from the server's message (the text in
  -- backticks): `vim.cmd("help " .. symbol)` ran every line of it.
  it("never runs a second command hidden in the symbol", function()
    vim.g.deprecated_help_pwned = nil
    local orig = vim.notify
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.notify = function() end
    local ok, err = pcall(function()
      for _, display in ipairs({ "help", "hover" }) do
        defaults.display = display
        lua_ls.show_help(
          vim.api.nvim_get_current_buf(),
          "vim.split\nlet g:deprecated_help_pwned = 1"
        )
      end
    end)
    vim.notify = orig
    assert(ok, err)
    assert.is_nil(vim.g.deprecated_help_pwned, "a line of the symbol ran as a command")
    assert.are.equal(0, #floats())
  end)

  it("hover warns and opens nothing for a symbol without help", function()
    local warned = {}
    local orig = vim.notify
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.notify = function(msg)
      warned[#warned + 1] = msg
    end
    local ok, err =
      pcall(lua_ls.show_help, vim.api.nvim_get_current_buf(), "no_such_symbol_anywhere")
    vim.notify = orig
    assert(ok, err)
    assert.are.equal(0, #floats())
    assert.truthy(
      table.concat(warned, "\n"):find("Help not found for: no_such_symbol_anywhere", 1, true)
    )
  end)
end)

describe("lsp.tools -- the commands, run", function()
  -- the buffers and windows a case makes go with it (TESTS/support/scratch.lua)
  local done_tracking
  before_each(function()
    done_tracking = tracker.track()
  end)
  after_each(function()
    done_tracking()
  end)

  -- Nothing here raises on an empty unnamed buffer with no client attached,
  -- which is the state every one of these commands is reachable in. Kept as a
  -- case because it is the shape of failure this plugin keeps producing, and
  -- because `uv` is referenced so the timing note above stays accurate.
  it("every registered command survives an empty buffer and no client", function()
    require("lsp.tools.eslint_prettier").setup({})
    require("lsp.tools.ts_type_lookup.symbol_picker").attach()
    require("lsp.tools.ts_type_lookup.noice_integration")
    require("lsp.tools.deprecated_help").setup()

    vim.cmd("enew")
    local t0 = uv.hrtime()
    for _, name in ipairs({
      "EslintFix",
      "PrettierFormat",
      "LintAndFormat",
      "ToggleLintFormatOnSave",
      "TypeDefPick",
      "TypeDefAttachNoiceKeys",
    }) do
      local ok, err = pcall(vim.cmd, name)
      assert.is_true(ok, ":" .. name .. " raised: " .. tostring(err))
    end
    -- None of them may block: every one of these paths is either a guard that
    -- returns or an async spawn. Measured at well under 100 ms for all six.
    assert.is_true((uv.hrtime() - t0) / 1e6 < 2000, "a command blocked the editor")
  end)
end)
