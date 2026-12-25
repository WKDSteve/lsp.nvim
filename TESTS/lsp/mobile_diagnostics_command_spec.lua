--- The help documents `:LspMobileDiagnostics`, so the plugin has to register
--- it: not only the module's own `attach()`, which nothing called.

describe(":LspMobileDiagnostics", function()
  before_each(function()
    pcall(vim.api.nvim_del_user_command, "LspMobileDiagnostics")
  end)

  it("is registered together with the other LSP commands", function()
    require("lsp.usercmds").attach(true)
    assert.are.equal(2, vim.fn.exists(":LspMobileDiagnostics"))
  end)

  it("is no legacy alias: registered with legacy_aliases off too", function()
    require("lsp.usercmds").attach(false)
    assert.are.equal(2, vim.fn.exists(":LspMobileDiagnostics"))
  end)
end)
