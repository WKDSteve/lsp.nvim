---@module 'lsp.integrations.picker'
---@brief The symbol and diagnostics picker.
---@description
--- Currently fzf-lua, hardwired: the catalogue's four picker entries go through
--- `M.open`, and `:TypeDefPick` calls `fzf_lua.lsp_workspace_symbols` directly
--- (`lsp.tools.ts_type_lookup.symbol_picker`). Both with the preview of
--- `M.guarded`.
---
--- Roadmap section 7 wants this to become a real abstraction over fzf-lua,
--- telescope, snacks and pickers.nvim. It is not one yet, and this adapter does
--- not pretend otherwise -- an indirection with a single implementation behind
--- it buys nothing and hides that the choice has not been made.
---
--- Roadmap M4a removed the one place that used a *different* backend: the
--- symbol picker behind `:TypeDefPick` was hand-rolled Telescope. That is the
--- cheaper half of the same trade -- one backend everywhere beats an
--- abstraction over two.
---
---@see lsp.config.KEYMAPS
---@see lsp.integrations

local M = {}

---@type string
M.plugin = "fzf-lua"

---@type boolean
M.hard = false

---@type string
M.note = "symbol/diagnostics pickers; not yet abstracted over other backends"

---@return boolean
function M.available()
  return (pcall(require, "fzf-lua"))
end

---@internal
--- The file of a line in the picker, as it stands there: fzf-lua's own parser looks for it on disk.
---@param line string
---@return string|nil path
---@return string|nil host # Another computer it is on (`lsp.core.foreign`).
local function other_computer(line, bufnr)
  local utils = require("fzf-lua.utils")
  for _, part in ipairs(vim.split(utils.strip_ansi_coloring(line), utils.nbsp, { plain = true })) do
    local path = part:match("^%s*(.-):%d+:") or vim.trim(part)
    local host = require("lsp.core.foreign").refused(path, bufnr)
    if host then
      return path, host
    end
  end
end

--- Options for an fzf-lua picker over what a language server answered: its preview leaves a file on another computer
--- alone and says which key goes there. Empty with a previewer that is a command (`bat`, ...), which stays as it is.
---@param name string # The picker's part of fzf-lua's `lsp` options, e.g. "workspace_symbols", or "diagnostics".
---@return table
function M.guarded(name)
  local ok, spec = pcall(function()
    local globals = require("fzf-lua.config").globals
    local previewer = (name == "diagnostics" and globals.diagnostics or {}).previewer
      or ((globals.lsp or {})[name] or {}).previewer
      or ((globals.lsp or {}).symbols or {}).previewer
    if type(previewer) == "function" then
      previewer = previewer()
    end
    return type(previewer) == "string" and globals.previewers[previewer] or previewer
  end)
  if not ok or type(spec) ~= "table" or type(spec._ctor) ~= "function" then
    return {}
  end
  local class = spec._ctor()
  if type(class) ~= "table" or not class.extend or not class.get_tmp_buffer then
    return {}
  end

  local bufnr = vim.api.nvim_get_current_buf()
  local guarded = class:extend()
  function guarded:populate_preview_buf(line)
    local path, host = other_computer(line, bufnr)
    if not path or not host then
      return class.populate_preview_buf(self, line)
    end
    if not self.win or not self.win:validate_preview() then
      return
    end
    -- An older entry that is still being read is dropped, and the next one is shown anew.
    self._last_entry = line
    self.loaded_entry = nil
    local actions = (self.opts or {}).actions or {}
    local key = actions.enter and "enter" or actions.default and "enter"
    local buf = self:get_tmp_buffer()
    local lines =
      require("lsp.core.foreign").notice(path, host, key and key .. " goes there." or nil)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    self:set_preview_buf(buf, true)
    self.win:update_preview_title(" on another computer ")
  end
  return {
    previewer = vim.tbl_extend("force", spec, {
      _ctor = function()
        return guarded
      end,
    }),
  }
end

--- Open one of fzf-lua's pickers with the preview of `guarded`. fzf-lua is loaded here, when the key is pressed.
---@param command string # As in `:FzfLua <command>`.
---@param name string # See `guarded`.
---@return nil
function M.open(command, name)
  local ok, fzf = pcall(require, "fzf-lua")
  if ok and type(fzf[command]) == "function" then
    fzf[command](M.guarded(name))
    return
  end
  -- A plugin manager may load it for its command only; without the plugin this is the error it always was.
  vim.cmd({ cmd = "FzfLua", args = { command } })
end

return M
