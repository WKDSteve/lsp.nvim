---@module 'lsp.core.guarded_preview'
---@brief The preview of a picker over a language server's answer, which leaves a file on another computer alone.
---@description
--- In the core because `lsp.core.call_hierarchy` opens such a picker too, and the core requires no adapter.
--- `lsp.integrations.picker.guarded` is the same function for the adapters. fzf-lua is loaded when it is called.

local M = {}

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
function M.options(name)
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

return M
