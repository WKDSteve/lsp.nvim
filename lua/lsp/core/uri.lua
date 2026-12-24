---@module 'lsp.core.uri'
--- File names and buffers as URIs, spelled the way the running Neovim spells them.
---
--- Neovim 0.13 deprecated all of `vim.uri_*()` for `vim.uri.*()`. There these functions go through
--- `lib.nvim.uri`, which takes the new names. Before 0.13 they are Neovim's own functions, and not
--- lib.nvim's, because lib.nvim gives a network path (`//server/share`) its proper URI on every
--- version while Neovim's LSP client got that right in 0.13 only:
---
--- * A document is known to a server under the URI the client opened it with. Another spelling of
---   the same file is another document.
--- * `file://server/share/x` in a server's answer was a local path before 0.13. Read as a network
---   path it would make Windows connect to that machine, only because a server named it.
---
--- Encoding and decoding are the same everywhere: use `lib.nvim.uri` for those.

local M = {}

---@internal
--- lib.nvim's module where Neovim has the new functions, nil before 0.13.
---@return Lib.Uri|nil
local function modern()
  local ns = vim.uri
  if type(ns) == "table" and type(ns.to_fname) == "function" then
    return require("lib.nvim.uri")
  end
  return nil
end

--- The URI of a path.
---@param path string
---@return string uri
function M.from_fname(path)
  local uri = modern()
  if uri then
    return uri.from_fname(path)
  end
  return vim.uri_from_fname(path)
end

--- The URI of a buffer's name.
---@param bufnr integer
---@return string uri
function M.from_bufnr(bufnr)
  local uri = modern()
  if uri then
    return uri.from_buf(bufnr)
  end
  return vim.uri_from_bufnr(bufnr)
end

--- The file name of a `file:` URI; a URI of another scheme comes back unchanged. Raises for a
--- string without a scheme.
---@param uri string
---@return string fname
function M.to_fname(uri)
  local new = modern()
  if new then
    return new.to_fname(uri)
  end
  return vim.uri_to_fname(uri)
end

--- The buffer of a URI. *Creates* an unloaded one when there is none: not for a question whether
--- a file is open.
---@param uri string
---@return integer bufnr
function M.to_bufnr(uri)
  local new = modern()
  if new then
    return new.to_buf(uri)
  end
  return vim.uri_to_bufnr(uri)
end

return M
