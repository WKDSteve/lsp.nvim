--- No formatter conform starts may hand a file name to `cmd.exe` as a command, and none is taken
--- from the current folder (`lsp.formatter.conform` wraps `conform.runner.build_cmd`).
---
--- Nothing is started: conform is a stand-in whose `build_cmd` does what conform's does (resolve
--- with `exepath()`, put the file name into the arguments) and only returns the list; every way to
--- a process is a recorder (TESTS/support/no_process.lua); the shims are text files in a temporary
--- folder and `a&b.ts` is only a string. `has("win32")` is stubbed, so the Windows branch runs on
--- every system, and `lib.nvim.cross.batch_argv` is a stand-in (its rules are lib.nvim's specs).

local no_process = dofile(vim.fn.getcwd() .. "/TESTS/support/no_process.lua")

local uv = vim.uv or vim.loop
local BATCH_ARGV = "lib.nvim.cross.batch_argv"

---@param path string
---@param lines string[]
---@return string path
local function write(path, lines)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  vim.fn.writefile(lines, path)
  uv.fs_chmod(path, 493)
  return path
end

---@param path string
---@return string  # absolute, one spelling
local function canon(path)
  local full = vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
  return (vim.fn.has("win32") == 1 and full:lower() or full)
end

describe("lsp.formatter.conform: what conform starts", function()
  local root, project, bin, calls, restore, said, options, runner
  local saved = {}

  local function setup()
    require("lsp.formatter.conform").setup()
  end

  --- The command conform would start for `command` on a file called `name`.
  ---@param command string|function
  ---@param name string
  ---@return string[] cmd
  ---@return string file
  local function started(command, name)
    local file = root .. "/src/" .. name
    local cmd = runner.build_cmd(
      "tool",
      { filename = file },
      { command = command, args = { "--stdin-filepath", "$FILENAME" } }
    )
    return cmd, file
  end

  before_each(function()
    root = vim.fs.normalize(vim.fn.tempname())
    project, bin = root .. "/project", root .. "/bin"
    vim.fn.mkdir(project, "p")
    vim.fn.mkdir(bin, "p")
    calls, restore = no_process.install()
    said, options = {}, nil

    saved.path, saved.cwd = vim.env.PATH, vim.fn.getcwd()
    saved.has, saved.stat, saved.notify = vim.fn.has, uv.fs_stat, vim.notify
    saved.batch = package.loaded[BATCH_ARGV]
    saved.conform, saved.runner = package.loaded["conform"], package.loaded["conform.runner"]

    runner = {
      build_cmd = function(_, ctx, config)
        local command = config.command
        if type(command) == "function" then
          command = command(config, ctx)
        end
        local exe = vim.fn.exepath(command)
        local cmd = { exe ~= "" and exe or command }
        for _, arg in ipairs(config.args) do
          cmd[#cmd + 1] = arg == "$FILENAME" and ctx.filename or arg
        end
        return cmd
      end,
    }
    package.loaded["conform.runner"] = runner
    package.loaded["conform"] = {
      setup = function(opts)
        options = opts
      end,
    }
    package.loaded[BATCH_ARGV] = {
      check = function(argv)
        for _, word in ipairs(argv) do
          if word:find("&", 1, true) then
            return false, "stand-in: `&` in " .. word
          end
        end
        return true
      end,
    }
    vim.fn.has = function(feature)
      if feature == "win32" then
        return 1
      end
      return saved.has(feature)
    end
    -- the node beside a shim, without creating one
    uv.fs_stat = function(path, ...)
      if type(path) == "string" and path:sub(-#"/bin/node.exe") == "/bin/node.exe" then
        return { type = "file" }
      end
      return saved.stat(path, ...)
    end
    vim.notify = function(msg)
      said[#said + 1] = tostring(msg)
    end

    package.loaded["lsp.formatter.conform"] = nil
    vim.fn.chdir(project)
    local sep = package.config:sub(1, 1) == "\\" and ";" or ":"
    vim.env.PATH = table.concat({ ".", bin }, sep)
    require("lib.nvim.cross.executable").clear()
  end)

  after_each(function()
    vim.fn.chdir(saved.cwd)
    vim.env.PATH = saved.path
    vim.fn.has, uv.fs_stat, vim.notify = saved.has, saved.stat, saved.notify
    package.loaded[BATCH_ARGV] = saved.batch
    package.loaded["conform"], package.loaded["conform.runner"] = saved.conform, saved.runner
    package.loaded["lsp.formatter.conform"] = nil
    require("lib.nvim.cross.executable").clear()
    restore()
    vim.fn.delete(root, "rf")
    assert.are.same({}, calls, "something tried to start a process")
  end)

  ---@param cmd string[]
  local function assert_refused(cmd)
    assert.are.same({ "" }, cmd)
    vim.wait(500, function()
      return #said > 0
    end, 10)
    assert.is_truthy(table.concat(said, "\n"):find("not started", 1, true), vim.inspect(said))
  end

  it("starts an npm shim as node and the script, whatever the file is called", function()
    write(root .. "/pkg/x.js", { "" })
    write(bin .. "/tool.cmd", {
      "@ECHO off",
      'SET "_prog=node"',
      'endLocal & "%_prog%"  "%dp0%\\..\\pkg\\x.js" %*',
    })
    setup()
    local cmd, file = started("tool", "a&b.ts")
    assert.are.equal(4, #cmd, vim.inspect(cmd))
    assert.are.equal(canon(bin .. "/node.exe"), canon(cmd[1]))
    assert.are.equal(canon(root .. "/pkg/x.js"), canon(cmd[2]))
    assert.are.same({ "--stdin-filepath", file }, { cmd[3], cmd[4] })
  end)

  it("starts no batch file with a name cmd.exe would read", function()
    write(bin .. "/tool.cmd", { "@ECHO off", "tool.exe %*" })
    setup()
    assert_refused((started("tool", "a&b.ts")))
  end)

  -- conform joins string `args` into one line for 'shell' (its shellcheck and snakefmt do that)
  it("hands no file name a shell would read to a formatter that runs through 'shell'", function()
    write(bin .. "/tool.exe", { "" })
    local line = "--check $FILENAME"
    runner.build_cmd = function(_, ctx, config)
      local args = ctx.range and config.range_args or config.args
      if type(args) == "function" then
        args = args(config, ctx)
      end
      if type(args) == "string" then
        return { "the-shell", "/c", config.command .. " " .. args:gsub("$FILENAME", ctx.filename) }
      end
      return { config.command, unpack(args) }
    end
    setup()
    local function build(name, config, range)
      said = {}
      config.command = "tool"
      return runner.build_cmd("tool", { filename = "C:/x/" .. name, range = range }, config)
    end
    local function given()
      return line
    end

    for _, name in ipairs({
      "a&b.smk",
      "a;b.smk",
      "a$(b).smk",
      "a`b.smk",
      "a'b.smk",
      "a\226\128\152b.smk",
    }) do
      assert_refused(build(name, { args = line }))
      assert_refused(build(name, { args = given }))
      assert_refused(build(name, { args = {}, range_args = given }, {}))
    end
    for _, name in ipairs({ "plain.smk", "my dir/a+b~1.smk", "Gr\195\182\195\159e.smk" }) do
      assert.are.equal("the-shell", build(name, { args = line })[1], vim.inspect(said))
      assert.are.equal("the-shell", build(name, { args = given })[1], vim.inspect(said))
    end
    -- a list needs no shell: every name
    local cmd = build("a;b.smk", { args = { "--check" }, range_args = line })
    assert.are.equal(canon(bin .. "/tool.exe"), canon(cmd[1]))
  end)

  it("starts that batch file for a plain name", function()
    write(bin .. "/tool.cmd", { "@ECHO off", "tool.exe %*" })
    setup()
    local cmd, file = started("tool", "plain.ts")
    assert.are.equal(canon(bin .. "/tool.cmd"), canon(cmd[1]))
    assert.are.same({ "--stdin-filepath", file }, { cmd[2], cmd[3] })
  end)

  it("takes no formatter from the current folder", function()
    write(project .. "/tool", { "rem" })
    write(project .. "/tool.cmd", { "rem" })
    setup()
    assert_refused((started("tool", "plain.ts")))
    assert.is_truthy(said[1]:find("not on PATH", 1, true), said[1])
  end)

  it("resolves its own formatter commands outside the current folder", function()
    for _, name in ipairs({ "mdformat", "prettierd", "prettier", "shfmt", "shellharden" }) do
      write(project .. "/" .. name, { "rem" })
      write(project .. "/" .. name .. ".cmd", { "rem" })
    end
    setup()
    for _, name in ipairs({ "mdformat", "prettierd", "prettier", "shfmt", "shellharden" }) do
      local command = canon(options.formatters[name].command({}, {}))
      assert.is_nil(command:find(canon(project), 1, true), command)
    end
  end)

  it("wraps conform once, also after a second setup", function()
    write(bin .. "/tool.cmd", { "@ECHO off", "tool.exe %*" })
    setup()
    local first = runner.build_cmd
    setup()
    assert.are.equal(first, runner.build_cmd)
  end)
end)
