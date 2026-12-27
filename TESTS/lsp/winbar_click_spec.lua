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
    assert.is_truthy(out:find("%3@v:lua.require'lsp.core.winbar.click'.on_click@", 1, true))
    local _, regions = out:gsub("%%%d+@v:lua", "")
    local _, ends = out:gsub("%%X", "")
    assert.are.equal(1, regions)
    assert.are.equal(1, ends)
  end)

  it("reaches the handler with a real mouse click, and adds no global", function()
    local bar = render.render({
      { role = "folder", text = "FOLDER", click = 3 },
      { role = "symbol", text = "SYMBOL" },
    }, { chips = false, separator = " > " })
    local chan = vim.fn.jobstart(
      { vim.v.progpath, "--embed", "--clean", "-n", "-i", "NONE" },
      { rpc = true }
    )
    local function child(...)
      return vim.rpcrequest(chan, ...)
    end
    local ok, result = pcall(function()
      child("nvim_ui_attach", 80, 20, {})
      child(
        "nvim_exec_lua",
        [[
          local bar, rtp = ...
          vim.o.runtimepath = rtp
          vim.o.mouse = "a"
          _G.clicks = {}
          require("lsp.core.winbar.click").dispatch = function(_, index, button)
            _G.clicks[#_G.clicks + 1] = index .. button
          end
          vim.wo.winbar = bar
          vim.cmd("redraw!")
        ]],
        { bar, vim.o.runtimepath }
      )
      local at = child("nvim_eval_statusline", bar, { use_winbar = true }).str:find("FOLDER") - 1
      -- One click at a time: Neovim drops a press that comes while it still reads the one before.
      local function press(button, col, want)
        child("nvim_input_mouse", button, "press", "", 0, 0, col)
        child("nvim_input_mouse", button, "release", "", 0, 0, col)
        vim.wait(3000, function()
          return child("nvim_exec_lua", "return #_G.clicks", {}) >= want
        end, 20)
      end
      press("left", at + 10, 0) -- the symbol: no region
      press("left", at + 1, 1)
      press("right", at + 1, 2)
      return {
        clicks = child("nvim_exec_lua", "return table.concat(_G.clicks, ' ')", {}),
        global = child("nvim_exec_lua", "return rawget(_G, 'LspNvimWinbarClick') ~= nil", {}),
      }
    end)
    vim.fn.jobstop(chan)
    vim.fn.jobwait({ chan }, 3000)
    assert.is_true(ok, tostring(result))
    assert.are.equal("3l 3r", result.clicks)
    assert.is_false(result.global)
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
    local real_has = vim.fn.has
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.fn.has = function(feature) -- not Windows or WSL, where `vim.ui.open` is not used
      return (feature == "win32" or feature == "wsl") and 0 or real_has(feature)
    end
    local seen
    vim.ui.open = function(path)
      seen = path
    end
    click.menu_items(win, file)[2].cmd()
    vim.ui.open = real
    vim.fn.has = real_has
    assert.are.equal(root .. "/src", seen)
  end)

  it("renames and deletes the file of the clicked window, and no other", function()
    local ran = {}
    -- A stand-in for fileops.nvim: it records what it would act on, nothing else.
    api.nvim_create_user_command("File", function(cmd)
      ran[#ran + 1] = cmd.args .. " " .. api.nvim_buf_get_name(0)
    end, { nargs = "*", force = true })
    local function buffer(name)
      local buf = api.nvim_create_buf(true, false)
      api.nvim_buf_set_name(buf, root .. "/" .. name)
      return buf, api.nvim_buf_get_name(buf)
    end
    local clicked_buf, clicked_name = buffer("clicked.lua")
    local other_buf = buffer("other.lua")
    local later_buf = buffer("later.lua")
    api.nvim_win_set_buf(win, clicked_buf)
    vim.cmd("split")
    local other = api.nvim_get_current_win()
    api.nvim_win_set_buf(other, other_buf)
    click.set_targets(win, { [1] = { path = clicked_name, kind = "file" } })

    local real_mouse = vim.fn.getmousepos
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.fn.getmousepos = function()
      return { winid = win }
    end
    click.on_click(1, 1, "r")
    vim.fn.getmousepos = real_mouse
    settle()

    local entry = {}
    for _, item in ipairs(opened[1]) do
      entry[item.name] = item.cmd
    end
    entry["Delete file"]()
    api.nvim_set_current_win(other)
    entry["Rename file…"]()
    assert.are.same({ "delete " .. clicked_name, "rename " .. clicked_name }, ran)

    -- The window shows another buffer by the time the entry is picked.
    ran = {}
    api.nvim_win_set_buf(win, later_buf)
    api.nvim_set_current_win(other)
    entry["Delete file"]()
    entry["Rename file…"]()
    assert.are.same({}, ran)
    assert.are.equal(other, api.nvim_get_current_win())

    api.nvim_win_close(other, true)
    api.nvim_del_user_command("File")
    for _, buf in ipairs({ clicked_buf, other_buf, later_buf }) do
      api.nvim_buf_delete(buf, { force = true })
    end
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
