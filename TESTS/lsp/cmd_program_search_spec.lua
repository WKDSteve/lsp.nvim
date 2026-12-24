--- eslint_d, prettier, astro and jdtls are never taken from the current folder: on Windows
--- `exepath()` looks there first, so a `.cmd` lying in a cloned project would be started. Only the
--- absolute entries of `$PATH` count (`lsp.core.safe_cmd.find`).
---
--- Nothing is started: every way to a process is a recorder (TESTS/support/no_process.lua), a
--- `:terminal` command is recorded instead of run, and the "programs" are empty text files in a
--- temporary folder.

local no_process = dofile(vim.fn.getcwd() .. "/TESTS/support/no_process.lua")

local uv = vim.uv or vim.loop
local BATCH_ARGV = "lib.nvim.cross.batch_argv"
local IS_WINDOWS = "lib.nvim.cross.platform.is_windows"
local NAMES = { "eslint_d", "prettier", "astro", "jdtls", "pkill" }
local MODULES = {
  "lsp.tools.eslint_prettier.eslint",
  "lsp.tools.eslint_prettier.prettier",
  "lsp.languages.webdev.astro.build",
  "lsp.languages.webdev.astro.usercmds",
  "lsp.servers.mobiledev.jdtls",
}

---@param path string
---@return string  # absolute, one spelling
local function canon(path)
  local full = vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
  return (vim.fn.has("win32") == 1 and full:lower() or full)
end

describe("lsp: no program from the current folder", function()
  local root, project, bin, calls, restore
  local saved = {}
  local terminals, said

  --- `name` (a shell script) and `name.cmd` for every tool in `dir`.
  ---@param dir string
  local function install(dir)
    vim.fn.mkdir(dir, "p")
    for _, name in ipairs(NAMES) do
      for _, file in ipairs({ name, name .. ".cmd" }) do
        vim.fn.writefile({ "rem" }, dir .. "/" .. file)
        uv.fs_chmod(dir .. "/" .. file, 493)
      end
    end
  end

  ---@param entries string[]
  local function set_path(entries)
    local sep = package.config:sub(1, 1) == "\\" and ";" or ":"
    vim.env.PATH = table.concat(entries, sep)
    require("lib.nvim.cross.executable").clear()
  end

  local function forget()
    package.loaded["lsp.core.safe_cmd"] = nil
    for _, mod in ipairs(MODULES) do
      package.loaded[mod] = nil
    end
  end

  before_each(function()
    root = vim.fs.normalize(vim.fn.tempname())
    project, bin = root .. "/project", root .. "/bin"
    install(project)
    vim.fn.mkdir(bin, "p")
    terminals, said = {}, {}

    saved.path, saved.cwd, saved.cmd = vim.env.PATH, vim.fn.getcwd(), vim.cmd
    saved.cmdheight = vim.o.cmdheight
    saved.has, saved.executable, saved.notify = vim.fn.has, vim.fn.executable, vim.notify
    saved.windows, saved.batch = package.loaded[IS_WINDOWS], package.loaded[BATCH_ARGV]
    saved.jdtls = vim.lsp.config._configs and vim.lsp.config._configs.jdtls
    saved.mason = require("lib.nvim.cross.executable").mason_bin
    calls, restore = no_process.install()
    forget()

    -- the Windows branch on every system
    package.loaded[IS_WINDOWS] = function()
      return true
    end
    vim.fn.has = function(feature)
      if feature == "win32" then
        return 1
      end
      return saved.has(feature)
    end
    vim.fn.executable = function(name)
      return (name == "astro" or name == "pkill" or name == "java") and 1 or saved.executable(name)
    end
    vim.notify = function(msg)
      said[#said + 1] = tostring(msg)
    end
    require("lib.nvim.cross.executable").mason_bin = function()
      return nil
    end
    -- `:terminal` and `:!` start a process from inside Vim: recorded, never run
    vim.cmd = setmetatable({}, {
      __call = function(_, command)
        if type(command) == "string" and (command:find("^terminal") or command:find("^!")) then
          terminals[#terminals + 1] = command
          return
        end
        return saved.cmd(command)
      end,
      __index = saved.cmd,
    })

    vim.fn.chdir(project)
    set_path({ ".", "", bin })
  end)

  after_each(function()
    vim.cmd = saved.cmd
    -- `:resize` with one window grows the command line
    vim.o.cmdheight = saved.cmdheight
    vim.fn.chdir(saved.cwd)
    vim.env.PATH = saved.path
    vim.fn.has, vim.fn.executable, vim.notify = saved.has, saved.executable, saved.notify
    package.loaded[IS_WINDOWS], package.loaded[BATCH_ARGV] = saved.windows, saved.batch
    require("lib.nvim.cross.executable").mason_bin = saved.mason
    require("lib.nvim.cross.executable").clear()
    if vim.lsp.config._configs then
      vim.lsp.config._configs.jdtls = saved.jdtls
    end
    for _, name in ipairs({
      "DevStart",
      "DevStop",
      "Build",
      "BuildCancel",
      "Preview",
      "NewComponent",
      "NewPage",
      "ListComponents",
      "FindUsage",
      "CheckStructure",
    }) do
      pcall(vim.api.nvim_del_user_command, "Astro" .. name)
    end
    forget()
    restore()
    vim.fn.delete(root, "rf")
  end)

  it("takes eslint_d and prettier from $PATH only", function()
    local eslint = require("lsp.tools.eslint_prettier.eslint").get_eslint_bin()
    local prettier = require("lsp.tools.eslint_prettier.prettier").get_prettier_bin()
    assert.is_nil(eslint)
    assert.is_nil(prettier)

    install(bin)
    set_path({ ".", bin })
    forget()
    assert.are.equal(
      canon(bin .. "/eslint_d.cmd"),
      canon(require("lsp.tools.eslint_prettier.eslint").get_eslint_bin())
    )
    assert.are.equal(
      canon(bin .. "/prettier.cmd"),
      canon(require("lsp.tools.eslint_prettier.prettier").get_prettier_bin())
    )
  end)

  it("follows the order of $PATH, only with an extension Windows runs", function()
    local first, second = root .. "/first", root .. "/second"
    vim.fn.mkdir(first, "p")
    vim.fn.mkdir(second, "p")
    for _, file in ipairs({ first .. "/tool", first .. "/tool.exe", second .. "/tool.cmd" }) do
      vim.fn.writefile({ "rem" }, file)
      uv.fs_chmod(file, 493)
    end
    set_path({ first, second })
    assert.are.equal(
      canon(first .. "/tool.exe"),
      canon(require("lsp.core.safe_cmd").find("tool") or "")
    )
  end)

  it("finds a tool installed after a first miss", function()
    local safe_cmd = require("lsp.core.safe_cmd")
    assert.is_nil(safe_cmd.find("prettier"))
    install(bin)
    assert.are.equal(canon(bin .. "/prettier.cmd"), canon(safe_cmd.find("prettier") or ""))
  end)

  it("starts no astro, pkill or build from the current folder", function()
    require("lsp.languages.webdev.astro.usercmds").setup()
    for _, command in ipairs({ "AstroDevStart", "AstroPreview", "AstroBuild", "AstroDevStop" }) do
      vim.cmd(command)
    end
    assert.are.same({}, terminals)
    assert.are.same({}, calls)
  end)

  it("starts astro from $PATH in a terminal without a shell", function()
    install(bin)
    set_path({ bin })
    package.loaded[BATCH_ARGV] = {
      check = function()
        return true
      end,
    }
    local before = vim.api.nvim_get_current_buf()
    require("lsp.languages.webdev.astro.usercmds").setup()
    vim.cmd("AstroDevStart")
    local made = vim.api.nvim_get_current_buf()
    if made ~= before then
      vim.api.nvim_set_current_buf(before)
      vim.api.nvim_buf_delete(made, { force = true })
    end

    assert.are.same({}, terminals)
    assert.are.equal(1, #calls, vim.inspect(said))
    assert.are.equal("jobstart", calls[1][1])
    assert.are.equal(canon(bin .. "/astro.cmd"), canon(calls[1][2][1]))
    assert.are.equal("dev", calls[1][2][2])
  end)

  it("registers no jdtls from the current folder", function()
    if vim.lsp.config._configs then
      vim.lsp.config._configs.jdtls = nil
    end
    require("lsp.servers.mobiledev.jdtls").setup({}, { enable = false })
    local config = vim.lsp.config._configs and vim.lsp.config._configs.jdtls
    assert.is_nil(config, vim.inspect(config and config.cmd))
    assert.are.same({}, calls)
  end)
end)
