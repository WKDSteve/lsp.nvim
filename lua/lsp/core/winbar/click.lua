---@module 'lsp.core.winbar.click'
---@brief Mouse clicks on the path segments of the LSP breadcrumb.
---@description
--- The folder and file parts of the breadcrumb carry a `%N@...@ … %X` click
--- region (|'statusline'|). `N` is the index of the part, and this module keeps,
--- per window, what each index stands for: a path and whether it is a folder or
--- the file. So a bar that Neovim truncates still answers for the real segment.
---
--- A left click opens a small copy menu (absolute path, relative path, name), a
--- right click the segment's context menu. Symbol parts have no click region.
---
--- The click handler only records and schedules: a handler of `'winbar'` may
--- not change windows or buffers itself.

local notify = require("lib.nvim.notify").create("[lsp.core.winbar]")

local api = vim.api

local M = {}

---@class LspWinbar.Target
---@field path string
---@field kind "folder"|"file"

---@class LspWinbar.ClickOpts
---@field enable boolean
---@field left "copy"|"menu"|false
---@field right "copy"|"menu"|false

---@type LspWinbar.ClickOpts
local opts = { enable = true, left = "copy", right = "menu" }

---@type table<integer, table<integer, LspWinbar.Target>>
local targets = {}

--- Set by a click this module answered, read once by `take()`.
---@type boolean
local answered = false

---@param raw table|nil
---@return nil
function M.setup(raw)
  opts = { enable = true, left = "copy", right = "menu" }
  if type(raw) == "table" then
    opts.enable = raw.enable ~= false
    for _, button in ipairs({ "left", "right" }) do
      local value = raw[button]
      if value == "copy" or value == "menu" or value == false then
        opts[button] = value
      end
    end
  end
end

---@return boolean
function M.enabled()
  return opts.enable
end

--- Remember what the click regions of a window's breadcrumb stand for.
---@param win integer
---@param by_index table<integer, LspWinbar.Target>|nil
---@return nil
function M.set_targets(win, by_index)
  targets[win] = by_index
end

--- Whether a window has anything to click.
---@param win integer
---@return boolean
function M.has_targets(win)
  return targets[win] ~= nil
end

--- Whether the last mouse click was answered here, asked once. A host that
--- replays a right click on the winbar and then opens a menu of its own uses it
--- to leave that menu closed.
---@return boolean
function M.take()
  local was = answered
  answered = false
  return was
end

---@param text string
---@return nil
local function copy(text)
  pcall(vim.fn.setreg, "+", text)
  vim.fn.setreg('"', text)
  notify.info("copied " .. text)
end

---@param win integer
---@param target LspWinbar.Target
---@return Lib.ContextMenu.Item[]
function M.copy_items(win, target)
  local contextmenu = require("lib.nvim.contextmenu")
  local relative = api.nvim_win_call(win, function()
    return vim.fn.fnamemodify(target.path, ":.")
  end)
  local name = vim.fn.fnamemodify(target.path, ":t")
  local out = {}
  contextmenu.group(
    out,
    contextmenu.entry(true, "Copy absolute path", function()
      copy(target.path)
    end),
    contextmenu.entry(true, "Copy relative path", function()
      copy(relative)
    end),
    contextmenu.entry(true, "Copy name", function()
      copy(name)
    end)
  )
  return out
end

--- Run `fn` with `win` as the current window.
---@param win integer
---@param fn fun()
---@return nil
local function in_window(win, fn)
  if api.nvim_win_is_valid(win) then
    api.nvim_set_current_win(win)
    fn()
  end
end

--- Show the folder `path` in the system file manager. Not `vim.ui.open`: on Windows that is
--- `cmd.exe /c start`, which reads a `&` in the folder's name as the start of a command.
---@param path string
---@return nil
local function show_folder(path)
  -- only what is there under exactly this name: nothing is expanded or taken for a URL
  if not (vim.uv or vim.loop).fs_lstat(path) then
    notify.warn("No such folder: " .. path)
    return
  end
  local ok, open_default = pcall(require, "lib.nvim.cross.open_default")
  if not ok then
    notify.warn("Cannot open the folder: lib.nvim has no cross.open_default")
    return
  end
  local opened, err = open_default(path, { literal = true })
  if not opened then
    notify.warn("Could not open " .. path .. ": " .. tostring(err))
  end
end

---@param win integer
---@param target LspWinbar.Target
---@return Lib.ContextMenu.Item[]
function M.menu_items(win, target)
  local contextmenu = require("lib.nvim.contextmenu")
  local is_file = target.kind == "file"
  local out = {}

  contextmenu.group(
    out,
    contextmenu.entry(true, is_file and "Open in split" or "Open folder", function()
      in_window(win, function()
        local cmd = is_file and vim.cmd.vsplit or vim.cmd.edit
        cmd(vim.fn.fnameescape(target.path))
      end)
    end),
    contextmenu.entry(true, "Show in system explorer", function()
      show_folder(is_file and vim.fs.dirname(target.path) or target.path)
    end)
  )

  -- Rename and delete are fileops.nvim's, which acts on the current buffer:
  -- only for the file segment, and only when its command is there.
  local fileops = is_file and vim.fn.exists(":File") == 2
  contextmenu.group(
    out,
    contextmenu.entry(fileops, "Rename file…", function()
      in_window(win, function()
        vim.cmd("File rename")
      end)
    end),
    contextmenu.entry(fileops, "Delete file", function()
      in_window(win, function()
        vim.cmd("File delete")
      end)
    end)
  )

  contextmenu.group(out, contextmenu.submenu("Copy", M.copy_items(win, target)))

  -- What the other plugins contribute for this buffer, composed by ui.nvim.
  if is_file then
    local ok, menu = pcall(require, "ui.menu")
    if ok and type(menu.items) == "function" then
      local built, items = pcall(menu.items, api.nvim_win_get_buf(win), true)
      if built and #items > 0 then
        contextmenu.group(out, contextmenu.submenu("More", items))
      end
    end
  end

  return out
end

--- What a click on part `index` of window `win` does.
---@param win integer
---@param index integer
---@param button string  `"l"`, `"r"` or `"m"`
---@return nil
function M.dispatch(win, index, button)
  local target = targets[win] and targets[win][index]
  local action = (button == "l" and opts.left) or (button == "r" and opts.right) or false
  if not (opts.enable and target and action and api.nvim_win_is_valid(win)) then
    return
  end
  answered = true
  vim.schedule(function()
    answered = false
    if not api.nvim_win_is_valid(win) then
      return
    end
    local items = action == "copy" and M.copy_items(win, target) or M.menu_items(win, target)
    require("lib.nvim.contextmenu").open(items, { mouse = true })
  end)
end

--- What the `%@` item of the bar calls (`v:lua.require'…'.on_click`).
---@param index integer  The number of the click region.
---@param _ integer      Clicks in a row.
---@param button string
---@return nil
function M.on_click(index, _, button)
  local win = vim.fn.getmousepos().winid
  M.dispatch(win ~= 0 and win or api.nvim_get_current_win(), index, button)
end

return M
