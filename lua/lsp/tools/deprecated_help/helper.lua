---@module 'lsp.tools.deprecated_help.helper'
--- Helper utilities used by other modules.
--- Provides safe buffer/diagnostic helpers and small caches.

local map = require("lib.nvim.bindings.keymap")
local autocmd = require("lib.nvim.bindings.autocmd")

local M = {}

-- Cache per-buffer mapped symbols to avoid duplicated mappings/notifications.
---@type table<number, table<string, boolean>>
M.buf_symbol_cache = {}

-- Without this, `buf_symbol_cache` grows by one entry per buffer ever
-- visited and is never reclaimed for the rest of the session (PERF-53).
-- Registered on the first cache entry (not at require time): there is nothing
-- to drop before one exists, and requiring this module stays free of side effects.
local cleanup_registered = false
local function register_cleanup()
  if cleanup_registered then
    return
  end
  cleanup_registered = true
  autocmd.create({ "BufDelete", "BufWipeout" }, function(args)
    M.clear_buf_cache(args.buf)
  end, {
    group = autocmd.group("DeprecatedHelpBufCache", true),
    desc = "lsp.nvim: drop a deleted buffer's cached deprecated-symbol mappings",
  })
end

-- Utility: ensure per-buffer cache table exists.
---@param bufnr number
---@return table<string, boolean>
function M.ensure_buf_cache(bufnr)
  -- create table if missing
  if M.buf_symbol_cache[bufnr] == nil then
    register_cleanup()
    M.buf_symbol_cache[bufnr] = {}
  end
  return M.buf_symbol_cache[bufnr]
end

-- Drop a buffer's cached symbols. Exposed for tests as well as the
-- BufDelete/BufWipeout autocmd below.
---@param bufnr number
---@return nil
function M.clear_buf_cache(bufnr)
  M.buf_symbol_cache[bufnr] = nil
end

-- Safely get a line from buffer (returns empty string if invalid)
---@param bufnr number
---@param linenr number 0-indexed
---@return string
function M.get_line(bufnr, linenr)
  local ok, line = pcall(vim.api.nvim_buf_get_lines, bufnr, linenr, linenr + 1, false)
  if not ok or type(line) ~= "table" then
    return ""
  end
  return line[1] or ""
end

-- Given a diagnostic range, return the substring covered by it.
-- Fallback: return word under start position if range length is zero.
---@param bufnr number
---@param range table  LSP range table: { start = { line, character }, ["end"] = { line, character } }
---@param encoding string|nil Offset encoding of the client that sent the range (default utf-16).
---@return string
function M.get_text_for_range(bufnr, range, encoding)
  -- defensive checks
  if not range or not range.start then
    return ""
  end
  local s_row = range.start.line or 0
  local s_col = range.start.character or 0
  local e_row = (range["end"] and range["end"].line) or s_row
  local e_col = (range["end"] and range["end"].character) or s_col

  -- if single-line range
  if s_row == e_row then
    local line = M.get_line(bufnr, s_row)
    -- `character` counts code units of the client's encoding, not bytes; not
    -- strict, so a column past the end is the end of the line
    encoding = encoding or "utf-16"
    s_col = vim.str_byteindex(line, encoding, math.max(0, s_col), false)
    e_col = vim.str_byteindex(line, encoding, math.max(0, e_col), false)
    local text = line:sub(s_col + 1, e_col) -- Lua strings are 1-indexed
    if text ~= "" then
      return text
    end
  end

  -- fallback: the word at the start position. Not `<cword>`, which is the one
  -- under the user's cursor, in whatever window that is.
  local line = M.get_line(bufnr, s_row)
  local at = vim.str_byteindex(line, encoding or "utf-16", math.max(0, s_col), false)
  local before = line:sub(1, at):match("[%w_]*$")
  return before .. line:sub(at + 1):match("^[%w_]*")
end

-- Create a buffer-local normal mode mapping only once per (bufnr, lhs).
-- Uses vim.keymap.set for modern API and sets {silent=true, noremap=true, buffer=bufnr}.
---@param bufnr number
---@param lhs string
---@param rhs function|string
---@param opts table|nil
function M.set_buf_keymap_once(bufnr, lhs, rhs, opts)
  opts = opts or {}
  opts.buffer = bufnr
  opts.noremap = true
  opts.silent = true

  -- The comparison has to happen on the resolved key sequence. Neovim stores a
  -- mapping under the expanded lhs -- `<leader>oh` comes back out of
  -- `nvim_buf_get_keymap` as `\oh` -- so comparing against the notation the
  -- caller passed never matched, and "once" was never once: measured with a
  -- user's own buffer-local `<leader>oh` in place, the guard fell through and
  -- the mapping was replaced. `nvim_replace_termcodes` expands `<leader>` the
  -- same way the mapping did.
  local resolved = vim.api.nvim_replace_termcodes(lhs, true, true, true)
  local existing = vim.api.nvim_buf_get_keymap(bufnr, "n")
  for _, m in ipairs(existing) do
    if m.lhs == resolved then
      return -- mapping already exists; do nothing
    end
  end

  -- set mapping
  if type(rhs) == "function" then
    map("n", lhs, rhs, opts)
  else
    map("n", lhs, rhs, opts)
  end
end

return M
