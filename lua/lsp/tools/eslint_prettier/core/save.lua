---@module 'lsp.tools.eslint_prettier.core.save'
--- Saves a modified buffer before eslint or prettier rewrites its file.
---
--- Never with `!`: that writes over a file another program changed since the
--- buffer read it, and over a read-only one. Without it `:update` asks first
--- (changed on disk) or refuses (read-only), as `:w` would.

local notify = require("lib.nvim.notify").create("[lsp.tools.eslint_prettier.core.save]")

local api = vim.api

--- True when the buffer's file holds the buffer. Otherwise says so, and no tool
--- may be started: it would work on a file the buffer is not.
---@param bufnr integer
---@return boolean saved
return function(bufnr)
  if not api.nvim_get_option_value("modified", { buf = bufnr }) then
    return true
  end
  local ok, err = pcall(api.nvim_buf_call, bufnr, function()
    vim.cmd("update")
  end)
  if ok and not api.nvim_get_option_value("modified", { buf = bufnr }) then
    return true
  end
  local why = ok and "the write was not confirmed"
    or (tostring(err):match("E%d+:.*") or tostring(err))
  notify.warn(("not saved, nothing run on it: %s (%s)"):format(api.nvim_buf_get_name(bufnr), why))
  return false
end
