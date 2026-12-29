--- A language server is never taken from the current folder (`lsp.core.server_cmd`): Neovim looks a
--- bare name up with `exepath()`, which on Windows finds a `gopls.cmd` of a cloned project first,
--- and opening a file there started it. So a bare name must not reach `vim.lsp.rpc.start`.
---
--- Nothing is started: `vim.lsp.rpc.start` and every way to a process are recorders
--- (TESTS/support/no_process.lua), the "programs" are empty text files in a temporary folder.
--- `has("win32")` is stubbed, so the Windows branch runs on every system.

local no_process = dofile(vim.fn.getcwd() .. "/TESTS/support/no_process.lua")
local tracker = dofile(vim.fn.getcwd() .. "/TESTS/support/scratch.lua")

--- Module below `lsp.servers`, the name it registers, and the program it starts.
local SERVERS = {
  { "gopls", "gopls", "gopls" },
  { "clangd", "clangd", "clangd" },
  { "zig", "zls", "zls" },
  { "marksman", "marksman", "marksman" },
  { "lua_ls", "lua_ls", "lua-language-server" },
  { "bashls", "bashls", "bash-language-server" },
  { "csharp", "omnisharp", "omnisharp" },
  { "mobiledev.dartls", "dartls", "dart" },
  { "mobiledev.kotlin_language_server", "kotlin_language_server", "kotlin-language-server" },
  { "webdev.astro", "astro", "astro-ls" },
  { "webdev.emmet_ls", "emmet_ls", "emmet-ls" },
  { "webdev.html", "html", "vscode-html-language-server" },
  { "webdev.ssp", "ssp", "some-sass-language-server" },
  { "webdev.tailwindcss", "tailwindcss", "tailwindcss-language-server" },
  { "webdev.ts_ls", "ts_ls", "typescript-language-server" },
  { "webdev.wasm_language_tools", "wasm_language_tools", "wat_server" },
}

---@param path string
---@return string # absolute, one spelling
local function canon(path)
  return (vim.fs.normalize(vim.fn.fnamemodify(path, ":p")):lower())
end

describe("lsp: no language server from the current folder", function()
  local root, project, bin, calls, restore, done_tracking
  local saved, started, said

  ---@param dir string
  ---@param name string
  local function install(dir, name)
    vim.fn.mkdir(dir, "p")
    vim.fn.writefile({ "rem" }, dir .. "/" .. name .. ".cmd")
  end

  local function forget()
    for _, server in ipairs(SERVERS) do
      package.loaded["lsp.servers." .. server[1]] = nil
    end
    package.loaded["lsp.languages.app.dart"] = nil
    package.loaded["lsp.tools.ts_type_lookup.cmds"] = nil
  end

  before_each(function()
    done_tracking = tracker.track()
    root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    -- the real path: Neovim names buffers and clients by it, and /tmp is a link on macOS
    root = vim.fs.normalize(assert(vim.uv.fs_realpath(root)))
    project, bin = root .. "/project", root .. "/bin"
    vim.fn.mkdir(project .. "/node_modules", "p")
    vim.fn.mkdir(bin, "p")
    started, said = {}, {}
    local exe = require("lib.nvim.cross.executable")
    saved = {
      path = vim.env.PATH,
      scoop = vim.env.SCOOP,
      cwd = vim.fn.getcwd(),
      has = vim.fn.has,
      executable = vim.fn.executable,
      exepath = vim.fn.exepath,
      stdpath = vim.fn.stdpath,
      notify = vim.notify,
      start = vim.lsp.rpc.start,
      exists = exe.exists,
      exe_path = exe.path,
      configs = {},
    }
    ---@diagnostic disable-next-line: invisible
    local configs = vim.lsp.config._configs
    for _, server in ipairs(SERVERS) do
      saved.configs[server[2]] = configs[server[2]] or false
      configs[server[2]] = nil
    end
    calls, restore = no_process.install()
    forget()

    vim.fn.has = function(feature)
      return feature == "win32" and 1 or saved.has(feature)
    end
    -- what Windows answers with the program in the current folder
    vim.fn.executable = function()
      return 1
    end
    vim.fn.exepath = function(name)
      local planted = vim.fn.getcwd() .. "/" .. name:gsub("%.cmd$", "") .. ".cmd"
      return vim.fn.filereadable(planted) == 1 and planted or ""
    end
    vim.fn.stdpath = function(what)
      return what == "data" and root .. "/data" or saved.stdpath(what)
    end
    exe.exists = function()
      return true
    end
    -- what html asks: the answer of a lib.nvim that leaves the current folder out
    exe.path = function(name)
      return require("lsp.core.safe_cmd").find(name)
    end
    vim.notify = function(msg)
      said[#said + 1] = tostring(msg)
    end
    vim.lsp.rpc.start = function(argv)
      started[#started + 1] = argv
      return {}
    end
    vim.env.SCOOP = root .. "/scoop"
    vim.env.PATH = table.concat({ ".", bin }, package.config:sub(1, 1) == "\\" and ";" or ":")
    vim.fn.chdir(project)
  end)

  after_each(function()
    local exe = require("lib.nvim.cross.executable")
    exe.exists, exe.path = saved.exists, saved.exe_path
    vim.fn.chdir(saved.cwd)
    vim.env.PATH, vim.env.SCOOP = saved.path, saved.scoop
    vim.fn.has, vim.fn.executable, vim.fn.exepath = saved.has, saved.executable, saved.exepath
    vim.fn.stdpath, vim.notify, vim.lsp.rpc.start = saved.stdpath, saved.notify, saved.start
    ---@diagnostic disable-next-line: invisible
    local configs = vim.lsp.config._configs
    for name, config in pairs(saved.configs) do
      configs[name] = config or nil
    end
    exe.clear()
    forget()
    restore()
    done_tracking()
    vim.fn.delete(root, "rf")
  end)

  --- Register a server and start what it registered, the way Neovim's client does.
  ---@param module string
  ---@param name string
  ---@return boolean ok
  ---@return string|nil err
  ---@return table config
  local function start(module, name)
    require("lsp.servers." .. module).setup({}, { enable = false })
    local config = vim.lsp.config[name]
    local ok, err = pcall(function()
      if type(config.cmd) == "function" then
        config.cmd({}, config)
      else
        vim.lsp.rpc.start(config.cmd, {}, {})
      end
    end)
    return ok, err, config
  end

  for _, server in ipairs(SERVERS) do
    local module, name, program = unpack(server)

    it(name .. " is the one on $PATH", function()
      if name == "ssp" then
        program = "vscode-html-language-server"
      end
      install(project, program)
      install(bin, program)
      local ok, err, config = start(module, name)
      assert.is_true(ok, tostring(err))
      assert.are.equal(1, #started)
      assert.are.equal(canon(bin .. "/" .. program .. ".cmd"), canon(started[1][1]))
      -- omnisharp has a probe of its own, html has none
      if name ~= "omnisharp" and name ~= "html" then
        local found, path = require("lsp.core.supervisor").probe_executable(config, name)
        assert.is_true(found)
        assert.are.equal(canon(bin .. "/" .. program .. ".cmd"), canon(path or ""))
      end
      assert.are.same({}, calls)
    end)
  end

  it("a server that lies in the current folder only is missing, and the probe says so", function()
    install(project, "gopls")
    local ok, err, config = start("gopls", "gopls")
    assert.is_false(ok)
    assert.is_nil(err)
    assert.are.same({}, started)
    local found, wanted = require("lsp.core.supervisor").probe_executable(config, "gopls")
    assert.is_false(found)
    assert.are.equal("gopls", wanted)
  end)

  it("a server installed after setup is found at the next start", function()
    assert.is_false((start("gopls", "gopls")))
    install(bin, "gopls")
    vim.lsp.config.gopls.cmd({}, {})
    assert.are.equal(canon(bin .. "/gopls.cmd"), canon(started[1][1]))
  end)

  -- The way a user gets a server: `vim.lsp.enable` and a file that is opened.
  describe("opening a file", function()
    local real_find = require("lsp.core.safe_cmd").find
    local enabled = { "gopls", "clangd", "marksman", "bashls" }
    local looked_for

    before_each(function()
      vim.fn.mkdir(project .. "/.git", "p")
      looked_for = {}
      require("lsp.core.safe_cmd").find = function(name)
        looked_for[#looked_for + 1] = name
        return real_find(name)
      end
      -- a server that answers nothing and ends when it is told to
      vim.lsp.rpc.start = function(argv, dispatchers)
        started[#started + 1] = argv
        local closing = false
        return {
          request = function()
            return true, 1
          end,
          notify = function()
            return true
          end,
          is_closing = function()
            return closing
          end,
          terminate = function()
            closing = true
            dispatchers.on_exit(0, 15)
          end,
        }
      end
      for _, name in ipairs(enabled) do
        require("lsp.servers." .. name).setup({}, { enable = false })
      end
      looked_for = {}
      vim.lsp.enable(enabled)
    end)

    after_each(function()
      vim.lsp.enable(enabled, false)
      for _, name in ipairs(enabled) do
        for _, client in ipairs(vim.lsp.get_clients({ name = name, _uninitialized = true })) do
          client:stop(true)
        end
      end
      require("lsp.core.safe_cmd").find = real_find
    end)

    ---@param file string
    ---@param filetype string
    local function open(file, filetype)
      vim.fn.writefile({ "x" }, project .. "/" .. file)
      vim.cmd.edit(vim.fn.fnameescape(project .. "/" .. file))
      -- one FileType event, whether or not the type is detected here
      if vim.bo.filetype ~= filetype then
        vim.bo.filetype = filetype
      end
      -- a config with a `root_dir` function starts a tick later
      local done = false
      vim.schedule(function()
        vim.schedule(function()
          done = true
        end)
      end)
      assert(vim.wait(5000, function()
        return done
      end, 5))
    end

    local function open_all()
      open("a.go", "go")
      open("b.c", "c")
      open("c.md", "markdown")
      open("d.sh", "sh")
    end

    it("starts nothing and says nothing for servers that are not installed", function()
      open_all()
      assert.are.same({}, said)
      assert.are.same({}, started)
      -- one walk over $PATH for each, like the check Neovim makes for a list
      table.sort(looked_for)
      assert.are.same({ "bash-language-server", "clangd", "gopls", "marksman" }, looked_for)
    end)

    it("starts nothing and says nothing when they lie in the current folder only", function()
      for _, program in ipairs({ "gopls", "clangd", "marksman", "bash-language-server" }) do
        install(project, program)
      end
      open_all()
      assert.are.same({}, said)
      assert.are.same({}, started)
      assert.are.same({}, calls)
    end)

    it("starts a server that was installed meanwhile with the next file", function()
      install(project, "gopls")
      open("a.go", "go")
      assert.are.same({}, started)
      install(bin, "gopls")
      open("b.go", "go")
      assert.are.equal(1, #started)
      assert.are.equal(canon(bin .. "/gopls.cmd"), canon(started[1][1]))
      assert.are.same({}, said)
      local client = vim.lsp.get_clients({ name = "gopls", _uninitialized = true })[1]
      assert.are.equal(canon(project), canon(client.root_dir))
    end)

    it("names what is missing when the start is asked for", function()
      open("a.go", "go")
      local ok, reason = require("lsp.core.supervisor").start("gopls", 0)
      assert.is_false(ok)
      assert.is_truthy(tostring(reason):find("gopls", 1, true), reason)
      local doctor = table.concat(require("lsp.lspdoctor.health").check(0), "\n")
      assert.is_truthy(doctor:find("Executable: ❌ gopls", 1, true), doctor)
    end)
  end)

  it("a Node server runs on the node of $PATH, and its command stays a list", function()
    install(project, "node")
    install(bin, "node")
    local packages = root .. "/data/mason/packages/typescript-language-server/node_modules"
    vim.fn.mkdir(packages .. "/.bin", "p")
    vim.fn.mkdir(packages .. "/ts", "p")
    vim.fn.writefile({ "" }, packages .. "/ts/cli.js")
    vim.fn.writefile(
      { [["%_prog%"  "%dp0%\..\ts\cli.js" %*]] },
      packages .. "/.bin/typescript-language-server.cmd"
    )
    local _, _, config = start("webdev.ts_ls", "ts_ls")
    assert.are.equal("table", type(config.cmd))
    assert.are.equal(canon(bin .. "/node.cmd"), canon(config.cmd[1]))
    assert.are.equal("--stdio", config.cmd[3])
  end)

  it("bash-language-server is not told of a shellcheck in the current folder", function()
    install(project, "shellcheck")
    local config = { settings = {} }
    require("lsp.servers.bashls")._before_init({}, config)
    assert.are.equal("", config.settings.bashIde.shellcheckPath)
  end)

  it("dartls is not told of a Flutter SDK around the current folder", function()
    install(project, "flutter")
    install(bin, "dart")
    local env = { vim.env.FLUTTER_ROOT, vim.env.FLUTTER_SDK }
    vim.env.FLUTTER_ROOT, vim.env.FLUTTER_SDK = nil, nil
    local _, _, config = start("mobiledev.dartls", "dartls")
    vim.env.FLUTTER_ROOT, vim.env.FLUTTER_SDK = env[1], env[2]
    local client = { settings = {}, notify = function() end }
    config.on_init(client, {})
    assert.is_nil(client.settings.dart)
  end)

  it("`flutter run` starts the flutter on $PATH, else nothing and opens no window", function()
    install(project, "flutter")
    local windows = #vim.api.nvim_list_wins()
    require("lsp.languages.app.dart")._run_or_focus()
    assert.are.same({}, calls)
    assert.are.equal(windows, #vim.api.nvim_list_wins())
    assert.is_truthy(table.concat(said, "\n"):find("flutter not found", 1, true))

    install(bin, "flutter")
    require("lsp.languages.app.dart")._run_or_focus()
    assert.are.equal(canon(bin .. "/flutter.cmd"), canon(calls[1][2][1]))
  end)

  it("the search in node_modules runs the rg on $PATH", function()
    install(project, "rg")
    local find = require("lsp.tools.ts_type_lookup.cmds").find_in_node_modules
    find("Foo")
    assert.are.same({}, calls)
    install(bin, "rg")
    find("Foo")
    assert.are.equal(canon(bin .. "/rg.cmd"), canon(calls[1][2][1]))
  end)
end)
