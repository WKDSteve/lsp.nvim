--- A project file may switch and tune tools, but it does not move a key: not through
--- `tools.deprecated_help.keymap`, and not by replacing the table that holds the key set in `setup()`.

describe("lsp.config: keys under tools are not settable from a project file", function()
  local config = require("lsp.config")
  local dir, cwd, orig_notify

  before_each(function()
    orig_notify = vim.notify
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.notify = function() end
    cwd = vim.uv.cwd()
    dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    vim.cmd.cd(vim.fn.fnameescape(dir))
  end)

  after_each(function()
    vim.cmd.cd(vim.fn.fnameescape(cwd))
    vim.fn.delete(dir, "rf")
    vim.notify = orig_notify
    config.setup({})
  end)

  local function tool(json, mine)
    vim.fn.writefile({ json }, dir .. "/.nvim-lsp.json")
    config.setup({ tools = { deprecated_help = { keymap = mine } } })
    return config.get().tools.deprecated_help
  end

  local function warned()
    local _, warnings =
      require("lsp.config.project").read({ enable = true, file = ".nvim-lsp.json" }, dir)
    return table.concat(warnings, "\n"):find("tools.deprecated_help.keymap", 1, true) ~= nil
  end

  it("does not move the key, and says so", function()
    local got = tool('{ "tools": { "deprecated_help": { "keymap": "x" } } }', "<leader>zz")
    assert.are.equal("<leader>zz", got.keymap)
    assert.is_true(warned())
  end)

  it("does not give back a key that setup() switched off", function()
    local got = tool('{ "tools": { "deprecated_help": { "keymap": "x" } } }', false)
    assert.are.equal(false, got.keymap)
  end)

  it("still switches the tool and keeps the key, with a table or a boolean", function()
    for _, json in ipairs({
      '{ "tools": { "deprecated_help": { "enable": false } } }',
      '{ "tools": { "deprecated_help": false } }',
    }) do
      local got = tool(json, false)
      assert.are.equal(false, got.enable, json)
      assert.are.equal(false, got.keymap, json)
    end
  end)

  it("keeps the other values of a tool", function()
    local got = tool('{ "tools": { "deprecated_help": { "display": "split" } } }', "<leader>zz")
    assert.are.equal("split", got.display)
  end)

  it("does not let a tools section that is no table reset the keys", function()
    for _, json in ipairs({ '{ "tools": false }', '{ "tools": { "deprecated_help": 5 } }' }) do
      assert.are.equal("<leader>zz", tool(json, "<leader>zz").keymap, json)
    end
  end)
end)
