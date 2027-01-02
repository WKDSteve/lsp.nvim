--- A program that is only in the current folder does not count as installed: `executable()` says yes on Windows for
--- such a file, and the setup of a server would go on and fail at the start. Nothing is started here
--- (TESTS/support/no_process.lua); the planted files are empty.

local no_process = dofile(vim.fn.getcwd() .. "/TESTS/support/no_process.lua")

local MODULES = {
  "lib.nvim.notify",
  "lsp.servers.mobiledev.dartls",
  "lsp.servers.mobiledev.jdtls",
  "lsp.servers.mobiledev.kotlin_language_server",
  "lsp.usercmds.mobile_diagnostics",
  "lsp.integrations.mason.ensure_install",
}

describe("installed programs and a file of the current folder", function()
  if vim.fn.has("win32") ~= 1 then
    it("a planted program", function()
      print("n/a  only Windows looks into the current folder")
    end)
    return
  end

  local calls, restore, said, root
  local saved = {}

  before_each(function()
    calls, restore = no_process.install()
    said = {}
    saved.modules = {}
    for _, name in ipairs(MODULES) do
      saved.modules[name] = package.loaded[name]
      package.loaded[name] = nil
    end
    local function record(msg)
      said[#said + 1] = msg
    end
    package.loaded["lib.nvim.notify"] = {
      create = function()
        return { info = record, warn = record, error = record }
      end,
    }

    root = vim.fn.tempname():gsub("\\", "/")
    vim.fn.mkdir(root .. "/here", "p")
    vim.fn.mkdir(root .. "/path", "p")
    for _, name in ipairs({ "dart", "java", "kotlin-language-server", "dotnet" }) do
      vim.fn.writefile({}, root .. "/here/" .. name .. ".cmd")
    end

    saved.cwd, saved.shell, saved.path = vim.fn.getcwd(), vim.o.shell, vim.env.PATH
    saved.java_home = vim.env.JAVA_HOME
    saved.opt_out = vim.env.NoDefaultCurrentDirectoryInExePath
    -- `executable()` looks into the folder with cmd.exe as 'shell' (the default on Windows), and not with the
    -- variable that the editor of a Claude session sets
    vim.env.NoDefaultCurrentDirectoryInExePath = nil
    vim.env.JAVA_HOME = nil
    vim.o.shell = "cmd.exe"
    -- nothing on the search path (an empty PATH would not search anywhere at all)
    vim.env.PATH = root .. "/path"
    vim.uv.chdir(root .. "/here")
    require("lib.nvim.cross.executable").clear()
    assert.are.equal(
      1,
      vim.fn.executable("java"),
      "the gap: executable() counts the file of the folder"
    )
  end)

  after_each(function()
    vim.uv.chdir(saved.cwd)
    vim.env.PATH, vim.o.shell = saved.path, saved.shell
    vim.env.JAVA_HOME = saved.java_home
    vim.env.NoDefaultCurrentDirectoryInExePath = saved.opt_out
    require("lib.nvim.cross.executable").clear()
    for _, name in ipairs(MODULES) do
      package.loaded[name] = saved.modules[name]
    end
    vim.fn.delete(root, "rf")
    restore()
    assert.are.same({}, calls, "something tried to start a process")
  end)

  local function text()
    return table.concat(said, "\n")
  end

  it("does not take a dotnet of the folder for the .NET SDK", function()
    assert.is_false(require("lsp.integrations.mason.ensure_install").has_dotnet())
  end)

  it("skips dartls, jdtls and kotlin", function()
    require("lsp.servers.mobiledev.dartls").setup({}, { enable = false })
    assert.truthy(text():find("dart executable not found", 1, true), text())
    said = {}
    require("lsp.servers.mobiledev.jdtls").setup({}, { enable = false })
    assert.truthy(text():find("'java' not in PATH", 1, true), text())
    said = {}
    require("lsp.servers.mobiledev.kotlin_language_server").setup({}, { enable = false })
    assert.truthy(text():find("kotlin-language-server not found", 1, true), text())
  end)

  it("does not take a java of the folder for the one kotlin needs", function()
    vim.fn.writefile({}, root .. "/path/kotlin-language-server.cmd")
    require("lib.nvim.cross.executable").clear()
    require("lsp.servers.mobiledev.kotlin_language_server").setup({}, { enable = false })
    assert.truthy(text():find("'java' not in PATH", 1, true), text())
  end)

  it(":LspMobileDiagnostics shows them as missing", function()
    require("lsp.usercmds.mobile_diagnostics").run()
    for _, name in ipairs({ "java", "dart", "kotlin-language-server" }) do
      assert.truthy(text():find("  " .. name .. ": ✗", 1, true), name .. "\n" .. text())
    end
  end)
end)
