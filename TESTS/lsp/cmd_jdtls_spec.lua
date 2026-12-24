--- `jdtls` is a batch file on Windows, and its `-data` folder carries the name of the project:
--- `cmd.exe` must not read that name. Only the registered command is looked at; nothing is
--- enabled or started (TESTS/support/no_process.lua), the project name is a string that
--- `getcwd()` answers, and `has("win32")` is stubbed so the Windows branch runs everywhere.

local no_process = dofile(vim.fn.getcwd() .. "/TESTS/support/no_process.lua")

local BATCH_ARGV = "lib.nvim.cross.batch_argv"

describe("lsp.servers.mobiledev.jdtls: the project name and cmd.exe", function()
  local calls, restore
  local saved = {}
  local said

  before_each(function()
    calls, restore = no_process.install()
    said = {}
    local exe = require("lib.nvim.cross.executable")
    saved.exe, saved.mason, saved.executable = exe, exe.mason_bin, vim.fn.executable
    saved.has, saved.getcwd, saved.notify = vim.fn.has, vim.fn.getcwd, vim.notify
    saved.batch, saved.preload = package.loaded[BATCH_ARGV], package.preload[BATCH_ARGV]
    saved.config = rawget(vim.lsp.config, "_configs") and vim.lsp.config._configs.jdtls

    vim.notify = function(msg)
      said[#said + 1] = msg
    end
    vim.fn.executable = function(name)
      return name == "java" and 1 or saved.executable(name)
    end
    vim.fn.has = function(feature)
      if feature == "win32" then
        return 1
      end
      return saved.has(feature)
    end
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
  end)

  after_each(function()
    saved.exe.mason_bin, vim.fn.executable = saved.mason, saved.executable
    vim.fn.has, vim.fn.getcwd, vim.notify = saved.has, saved.getcwd, saved.notify
    package.loaded[BATCH_ARGV], package.preload[BATCH_ARGV] = saved.batch, saved.preload
    package.loaded["lsp.servers.mobiledev.jdtls"] = nil
    if vim.lsp.config._configs then
      vim.lsp.config._configs.jdtls = saved.config
    end
    restore()
    assert.are.same({}, calls, "something tried to start a process")
  end)

  --- The command registered for a project folder called `project`, with `jdtls` at `shim`.
  ---@param project string
  ---@param shim string|nil
  ---@return string[]|nil
  local function registered(project, shim)
    saved.exe.mason_bin = function(name)
      return name == "jdtls" and (shim or "C:/x/bin/jdtls.cmd") or nil
    end
    -- with the slash `:p` gives an existing folder, so that `:h:t` names the project
    vim.fn.getcwd = function()
      return "C:/x/" .. project .. "/"
    end
    if vim.lsp.config._configs then
      vim.lsp.config._configs.jdtls = nil
    end
    package.loaded["lsp.servers.mobiledev.jdtls"] = nil
    require("lsp.servers.mobiledev.jdtls").setup({}, { enable = false })
    local config = vim.lsp.config._configs and vim.lsp.config._configs.jdtls
    return config and config.cmd
  end

  it("keeps an ordinary project name, blanks included", function()
    assert.matches("/jdtls/my app$", registered("my app")[3])
  end)

  it("gives the cache folder a name cmd.exe reads nothing into", function()
    local first = registered("a&b")[3]
    assert.matches("/jdtls/a_b%-%x%x%x%x%x%x%x%x$", first)
    local second = registered("a(b")[3]
    assert.matches("/jdtls/a_b%-%x%x%x%x%x%x%x%x$", second)
    assert.are_not.equal(first, second)
  end)

  it("registers no command when the path of jdtls itself is one cmd.exe would read", function()
    assert.is_nil(registered("app", "C:/x&y/bin/jdtls.cmd"))
    assert.is_truthy(table.concat(said, "\n"):find("Java LSP setup skipped", 1, true))
  end)

  it("registers no batch file with a lib.nvim that cannot check", function()
    package.loaded[BATCH_ARGV] = nil
    package.preload[BATCH_ARGV] = function()
      error("no such module")
    end
    assert.is_nil(registered("app"))
  end)
end)
