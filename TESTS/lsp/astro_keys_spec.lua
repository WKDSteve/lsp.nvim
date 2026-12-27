--- `languages.astro.keys`: the astro keymaps are remappable and can be switched
--- off one by one or all at once; the defaults are the keys they always had.

describe("lsp.languages.webdev.astro.keymaps: languages.astro.keys", function()
  local api = vim.api
  local config = require("lsp.config")
  local buf, shown, leader

  local DEFAULT = {
    ["Find Astro Components"] = " aC",
    ["Find Astro Layouts"] = " aL",
    ["Find Astro Pages"] = " aP",
    ["Jump to <script>"] = " as",
    ["Jump to <style>"] = " ay",
    ["Jump to template (after frontmatter)"] = " at",
    ["Jump to frontmatter"] = " af",
    ["Next Astro section"] = " an",
    ["Jump to next import"] = " ai",
    ["Add component import"] = " aI",
    ["Extract to component"] = " ax",
    ["Preview in browser"] = " ap",
    ["Format Astro file"] = " aF",
  }

  --- `desc -> lhs` of the buffer-local maps the astro module put on `buf`.
  local function attached(opts)
    config.setup(opts)
    require("lsp.languages.webdev.astro.keymaps").attach()
    local out = {}
    for _, mode in ipairs({ "n", "x" }) do
      for _, m in ipairs(api.nvim_buf_get_keymap(buf, mode)) do
        out[m.desc] = m.lhs
      end
    end
    return out
  end

  local function keys(value)
    return { languages = { astro = { keys = value } } }
  end

  local function warned(pattern)
    for _, w in ipairs(config.warnings()) do
      if w:find(pattern, 1, true) then
        return true
      end
    end
    return false
  end

  before_each(function()
    leader = vim.g.mapleader
    vim.g.mapleader = " "
    shown = api.nvim_get_current_buf()
    buf = api.nvim_create_buf(true, true)
    api.nvim_win_set_buf(0, buf)
  end)

  after_each(function()
    api.nvim_win_set_buf(0, shown)
    pcall(api.nvim_buf_delete, buf, { force = true })
    vim.g.mapleader = leader
    config.setup({})
  end)

  it("binds the same keys as before by default", function()
    assert.are.same(DEFAULT, attached({}))
    assert.are.same({}, config.warnings())
  end)

  it("remaps one action and drops another, leaving the rest", function()
    local expected = vim.deepcopy(DEFAULT)
    expected["Preview in browser"] = " ob"
    expected["Extract to component"] = nil
    assert.are.same(expected, attached(keys({ preview = "<leader>ob", extract_component = false })))
    assert.are.same({}, config.warnings())
  end)

  it("binds nothing with keys = false", function()
    assert.are.same({}, attached(keys(false)))
    assert.are.same({}, config.warnings())
  end)

  it("warns about an unknown action and keeps the default for a bad value", function()
    assert.are.same(DEFAULT, attached(keys({ nope = "x", preview = 42 })))
    assert.is_true(warned('ignoring entry "nope"'))
    assert.is_true(warned('ignoring entry "preview"'))
  end)

  it("warns when keys is neither a table nor false", function()
    assert.are.same(DEFAULT, attached(keys(true)))
    assert.is_true(warned("languages.astro.keys: expected an action -> key map or false"))
  end)

  it("does not let a project file move or restore a key", function()
    local project = require("lsp.config.project")
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    for _, json in ipairs({
      '{ "languages": { "astro": { "keys": { "format": "x" } } } }',
      '{ "languages": { "astro": { "keys": false } } }',
      '{ "languages": { "astro": false } }',
    }) do
      vim.fn.writefile({ json }, dir .. "/.nvim-lsp.json")
      local layer, warnings = project.read({ enable = true, file = ".nvim-lsp.json" }, dir)
      assert.is_nil(layer, json)
      assert.are.equal(1, #warnings, json)
      assert.is_truthy(warnings[1]:find("languages.astro.keys", 1, true))
    end
    vim.fn.delete(dir, "rf")
  end)

  it("is not loaded by setup()", function()
    package.loaded["lsp.languages.webdev.astro.keymaps"] = nil
    config.setup(keys({ preview = "<leader>ob" }))
    assert.is_nil(package.loaded["lsp.languages.webdev.astro.keymaps"])
  end)
end)
