---@module 'lsp.tools.eslint_prettier.core.find_root'
--- Find project root by searching upward for markers. Not through
--- lib.nvim.fs.find_root: that one expands a folder that is really called
--- `$NAME`, and eslint and prettier are started in the answer.
local api = vim.api
local fn = vim.fn

---markers to detect project root
local markers = require("lsp.tools.eslint_prettier.core.check_config").file_names()
markers[#markers + 1] = ".git"

local real_dir = require("lsp.core.real_dir")

---@param bufnr number|nil
---@return string|nil
local function find_root(bufnr)
  bufnr = bufnr or api.nvim_get_current_buf()
  local bufname = api.nvim_buf_get_name(bufnr)
  if bufname == "" then
    return nil
  end
  local start_dir = fn.fnamemodify(bufname, ":p:h")
  return (real_dir.holder(start_dir, markers))
end

return find_root
