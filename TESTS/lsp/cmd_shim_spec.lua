--- A file name must never be read by `cmd.exe` as a command (`lsp.core.safe_cmd`,
--- `mason_node.from_shim`): eslint_d and prettier installed as `.cmd` shims are started as
--- `node <script>`, and a batch file that cannot be resolved is not started with a name cmd.exe
--- would read.
---
--- Nothing is started here: every way to a process is a recorder (TESTS/support/no_process.lua),
--- the shims are text files in a temporary folder, and `a&b.ts` is only ever a buffer name. No
--- `node.exe` is created; `fs_stat` answers for it. `has("win32")` is stubbed, so the Windows
--- branch runs on every system, and `lib.nvim.cross.batch_argv` is replaced by a stand-in (its own
--- rules are lib.nvim's specs) or made absent, as with an older lib.nvim.

local no_process = dofile(vim.fn.getcwd() .. "/TESTS/support/no_process.lua")
local mason_node = require("lsp.core.mason_node")

local uv = vim.uv or vim.loop
local BATCH_ARGV = "lib.nvim.cross.batch_argv"

---@param path string
---@param lines string[]
---@return string path
local function write(path, lines)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  vim.fn.writefile(lines, path)
  return path
end

---@param path string
---@return string
local function norm(path)
  return (vim.fs.normalize(path, { expand_env = false }))
end

--- The end of an npm `.bin/<name>.cmd` for a Node script.
---@param rel string  # backslashed, from the folder of the shim
---@param flags string|nil
---@return string[]
local function npm_shim(rel, flags)
  return {
    "@ECHO off",
    'IF EXIST "%dp0%\\node.exe" (',
    '  SET "_prog=%dp0%\\node.exe"',
    ") ELSE (",
    '  SET "_prog=node"',
    ")",
    'endLocal & "%_prog%"  "%dp0%\\' .. rel .. '" ' .. (flags or "") .. "%*",
  }
end

--- A Mason install of `name`: `bin/<name>.cmd` calls the package's `.bin/<name>.cmd`, which
--- runs the script.
---@param root string
---@param name string
---@return string shim   # bin/<name>.cmd
---@return string script
local function mason_install(root, name)
  local modules = root .. "/packages/" .. name .. "/node_modules"
  local script =
    write(modules .. "/" .. name .. "/bin/" .. name .. ".js", { "#!/usr/bin/env node" })
  write(
    modules .. "/.bin/" .. name .. ".cmd",
    npm_shim("..\\" .. name .. "\\bin\\" .. name .. ".js")
  )
  local shim = write(root .. "/bin/" .. name .. ".cmd", {
    "@ECHO off",
    'endLocal & "%dp0%\\..\\packages\\' .. name .. "\\node_modules\\.bin\\" .. name .. '.cmd" %*',
  })
  return shim, norm(script)
end

describe("lsp: no file name reaches cmd.exe", function()
  local root, calls, restore
  local saved = {}
  local spawned, said, buf

  --- Every word that would refuse in the stand-in: enough for these names.
  local function stand_in()
    return {
      check = function(argv)
        for _, word in ipairs(argv) do
          if word:find("&", 1, true) then
            return false, "stand-in: `&` in " .. word
          end
        end
        return true
      end,
    }
  end

  before_each(function()
    root = norm(vim.fn.tempname())
    vim.fn.mkdir(root, "p")
    calls, restore = no_process.install()
    spawned, said = {}, {}

    saved.has, saved.stat, saved.notify = vim.fn.has, uv.fs_stat, vim.notify
    saved.batch = package.loaded[BATCH_ARGV]
    saved.preload = package.preload[BATCH_ARGV]
    saved.spawn_capture = package.loaded["lib.nvim.cross.uv.spawn_capture"]
    vim.fn.has = function(feature)
      if feature == "win32" then
        return 1
      end
      return saved.has(feature)
    end
    -- the node beside a shim, without creating one
    uv.fs_stat = function(path, ...)
      if type(path) == "string" and path:sub(-#"/.bin/node.exe") == "/.bin/node.exe" then
        return { type = "file" }
      end
      return saved.stat(path, ...)
    end
    vim.notify = function(msg)
      said[#said + 1] = msg
    end
    package.loaded[BATCH_ARGV] = stand_in()
    package.loaded["lib.nvim.cross.uv.spawn_capture"] = function(argv)
      spawned[#spawned + 1] = argv
    end
  end)

  after_each(function()
    vim.fn.has, uv.fs_stat, vim.notify = saved.has, saved.stat, saved.notify
    package.loaded[BATCH_ARGV] = saved.batch
    package.preload[BATCH_ARGV] = saved.preload
    package.loaded["lib.nvim.cross.uv.spawn_capture"] = saved.spawn_capture
    package.loaded["lsp.tools.eslint_prettier.eslint.fix"] = nil
    package.loaded["lsp.tools.eslint_prettier.prettier.format"] = nil
    restore()
    if buf then
      pcall(vim.api.nvim_buf_delete, buf, { force = true })
      buf = nil
    end
    vim.fn.delete(root, "rf")
    assert.are.same({}, calls, "something tried to start a process")
  end)

  --- A buffer named `name` with nothing on disk.
  ---@param name string
  ---@return string full
  local function named_buffer(name)
    buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(buf, root .. "/src/" .. name)
    return vim.api.nvim_buf_get_name(buf)
  end

  ---@param shim string
  local function run_both(shim)
    require("lsp.tools.eslint_prettier.eslint").set_eslint_bin(shim)
    require("lsp.tools.eslint_prettier.prettier").set_prettier_bin(shim)
    require("lsp.tools.eslint_prettier.eslint.fix").eslint_fix(buf)
    require("lsp.tools.eslint_prettier.prettier.format").prettier_format(buf)
  end

  ---@param text string
  local function heard(text)
    vim.wait(500, function()
      return table.concat(said, "\n"):find(text, 1, true) ~= nil
    end, 10)
    assert.is_truthy(table.concat(said, "\n"):find(text, 1, true), table.concat(said, "\n"))
  end

  describe("mason_node.from_shim", function()
    it("follows Mason's shim to node and the script", function()
      local shim, script = mason_install(root, "tool")
      local cmd = mason_node.from_shim(shim)
      assert.are.same({ root .. "/packages/tool/node_modules/.bin/node.exe", script }, cmd)
    end)

    it("reads npm's older shim, one call per branch and both the same", function()
      local script = write(root .. "/.bin/pkg/x.js", { "" })
      local shim = write(root .. "/.bin/old.cmd", {
        '@IF EXIST "%~dp0\\node.exe" (',
        '  "%~dp0\\node.exe"  "%~dp0\\pkg\\x.js" %*',
        ") ELSE (",
        '  node  "%~dp0\\pkg\\x.js" %*',
        ")",
      })
      assert.are.same({ root .. "/.bin/node.exe", norm(script) }, mason_node.from_shim(shim))
    end)

    it("gives no answer where the shim does more than run one script", function()
      write(root .. "/.bin/pkg/x.js", { "" })
      write(root .. "/.bin/pkg/x.py", { "" })
      local cases = {
        flags = npm_shim("pkg\\x.js", "--inspect "),
        not_js = npm_shim("pkg\\x.py"),
        gone = npm_shim("pkg\\gone.js"),
        variable = npm_shim("%OTHER%\\x.js"),
        node_path = vim.list_extend({ '@SET "NODE_PATH=x"' }, npm_shim("pkg\\x.js")),
        two_scripts = vim.list_extend(npm_shim("pkg\\x.py"), npm_shim("pkg\\x.js")),
        no_arguments = { "@ECHO off" },
      }
      for name, lines in pairs(cases) do
        local shim = write(root .. "/.bin/" .. name .. ".cmd", lines)
        assert.is_nil(mason_node.from_shim(shim), name)
      end
    end)
  end)

  it("starts eslint_d and prettier with node, whatever the file is called", function()
    local shim, script = mason_install(root, "tool")
    local file = named_buffer("a&b.ts")
    run_both(shim)
    local node = root .. "/packages/tool/node_modules/.bin/node.exe"
    assert.are.same({
      { node, script, "--fix", file },
      { node, script, "--write", file },
    }, spawned)
  end)

  it("does not start a batch file it cannot see through with such a name", function()
    local shim = write(root .. "/bin/tool.cmd", { "@ECHO off", "tool.exe %*" })
    named_buffer("a&b.ts")
    run_both(shim)
    assert.are.same({}, spawned)
    heard("eslint_d not started")
    heard("prettier not started")
  end)

  it("starts that batch file when cmd.exe reads nothing into the words", function()
    local shim = write(root .. "/bin/tool.cmd", { "@ECHO off", "tool.exe %*" })
    local file = named_buffer("plain.ts")
    run_both(shim)
    assert.are.same({ { shim, "--fix", file }, { shim, "--write", file } }, spawned)
  end)

  it("starts no batch file at all with a lib.nvim that cannot check the words", function()
    package.loaded[BATCH_ARGV] = nil
    package.preload[BATCH_ARGV] = function()
      error("no such module")
    end
    local shim = write(root .. "/bin/tool.cmd", { "@ECHO off", "tool.exe %*" })
    named_buffer("plain.ts")
    run_both(shim)
    assert.are.same({}, spawned)
    heard("update lib.nvim")
  end)
end)
