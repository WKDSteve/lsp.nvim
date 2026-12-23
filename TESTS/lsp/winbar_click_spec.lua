--- Covers `lsp.core.winbar.click`: the mouse on the breadcrumb's path parts.
---
--- Nothing is renamed, deleted or opened outside the editor: the context menu
--- and `vim.ui.open` are stubs, and the paths are names that do not exist.

local click = require("lsp.core.winbar.click")
local render = require("lsp.core.winbar.render")
local winbar = require("lsp.core.winbar")
local contextmenu = require("lib.nvim.contextmenu")

local api = vim.api

---@param items table[]
---@return string
local function labels(items)
  local out = {}
  for _, item in ipairs(items) do
    out[#out + 1] = item.name
  end
  return table.concat(out, "|")
end

describe("lsp.core.winbar.click", function()
  local win, opened, real_open
  local root = vim.fs.normalize(vim.fn.tempname()) .. "/proj"
  local file = { path = root .. "/src/init.lua", kind = "file" }
  local folder = { path = root .. "/src", kind = "folder" }

  before_each(function()
    click.setup(nil)
    click.take()
    win = api.nvim_get_current_win()
    click.set_targets(win, { [1] = folder, [2] = file })
    opened = {}
    real_open = contextmenu.open
    contextmenu.open = function(items)
      opened[#opened + 1] = items
    end
  end)

  after_each(function()
    contextmenu.open = real_open
    click.set_targets(win, nil)
  end)

  local function settle()
    vim.wait(200, function()
      return #opened > 0
    end, 10)
  end

  it("gives folder and file parts their path, symbols none", function()
    winbar.setup({ folder_level = 2, enable = false })
    local parts = winbar.parts({
      name = root .. "/src/init.lua",
      filetype = "lua",
      path = { { name = "M", kind = 2 } },
    })
    assert.are.equal("src", parts[2].text)
    assert.are.equal(root .. "/src", vim.fs.normalize(parts[2].path))
    assert.are.equal(root, vim.fs.normalize(parts[1].path))
    assert.are.equal(root .. "/src/init.lua", vim.fs.normalize(parts[3].path))
    assert.is_nil(parts[4].path)
    winbar.detach()
  end)

  it("wraps a part with a click number in its click region, others not", function()
    local out = render.render({
      { role = "file", text = "a.lua", click = 3 },
      { role = "symbol", text = "M" },
    }, { chips = false, separator = " > " })
    assert.is_truthy(out:find("%3@v:lua.LspNvimWinbarClick@", 1, true))
    local _, regions = out:gsub("%%%d+@v:lua", "")
    local _, ends = out:gsub("%%X", "")
    assert.are.equal(1, regions)
    assert.are.equal(1, ends)
  end)

  it("opens the copy menu on a left click and the context menu on a right click", function()
    click.dispatch(win, 2, "l")
    settle()
    assert.are.equal("Copy absolute path|Copy relative path|Copy name", labels(opened[1]))

    opened = {}
    click.dispatch(win, 1, "r")
    settle()
    assert.is_truthy(labels(opened[1]):find("Open folder|Show in system explorer", 1, true))
    assert.is_nil(labels(opened[1]):find("Delete file", 1, true))
  end)

  it("copies what the entry says", function()
    local items = click.copy_items(win, file)
    items[1].cmd()
    assert.are.equal(file.path, vim.fn.getreg('"'))
    items[3].cmd()
    assert.are.equal("init.lua", vim.fn.getreg('"'))
  end)

  it("shows the folder of a file in the system explorer", function()
    local real = vim.ui.open
    local seen
    vim.ui.open = function(path)
      seen = path
    end
    click.menu_items(win, file)[2].cmd()
    vim.ui.open = real
    assert.are.equal(root .. "/src", seen)
  end)

  it("forgets the targets of a closed window", function()
    winbar.setup({ enable = false })
    vim.cmd("split")
    local other = api.nvim_get_current_win()
    click.set_targets(other, { [1] = file })
    api.nvim_win_close(other, true)
    assert.is_false(click.has_targets(other))
    winbar.detach()
  end)

  it("says once that a click was answered", function()
    click.dispatch(win, 2, "r")
    assert.is_true(click.take())
    assert.is_false(click.take())
    settle()
  end)

  it("does nothing for an unknown part, a button set to false, or switched off", function()
    click.dispatch(win, 9, "l")
    click.setup({ left = false })
    click.dispatch(win, 2, "l")
    click.setup({ enable = false })
    click.dispatch(win, 2, "r")
    vim.wait(50)
    assert.are.equal(0, #opened)
    assert.is_false(click.take())
  end)
end)
