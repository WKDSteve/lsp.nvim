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

M.guarded = require("lsp.core.guarded_preview").options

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
