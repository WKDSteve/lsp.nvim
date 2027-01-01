---@module 'lsp.core.real_dir'
---@brief List a folder and search upward from it by its real name.
---@description
--- `vim.fs.find`, `vim.fs.root` and `vim.fs.dir` put the value of a variable
--- in the place of a `$NAME` in the path, with no option against it. A folder
--- may really be called `$NAME`, and a buffer name or the working directory is
--- a finished path: with that variable set, the answer was another folder, and
--- a program was started there. Nothing here expands anything.

local uv = vim.uv or vim.loop

local M = {}

--- The entries of `dir` as `name, kind`, like `vim.fs.dir`; none when it cannot be read.
---@param dir string
---@return fun(): string|nil, string|nil
function M.entries(dir)
  local handle = uv.fs_scandir(dir)
  return function()
    if handle then
      return uv.fs_scandir_next(handle)
    end
  end
end

--- The nearest folder, `from` included, that holds one of `names`.
---@param from string # An absolute folder.
---@param names string[]|fun(name: string, dir: string): boolean # File names, or a test for one.
---@param kind? string # Only an entry of this type counts, e.g. `"file"`.
---@return string|nil dir
---@return string|nil name # The entry that was found there.
function M.holder(from, names, kind)
  local dir = vim.fs.normalize(from, { expand_env = false })
  while true do
    if type(names) == "function" then
      for name, entry_kind in M.entries(dir) do
        if (not kind or kind == entry_kind) and names(name, dir) then
          return dir, name
        end
      end
    else
      for _, name in ipairs(names) do
        local stat = uv.fs_stat(vim.fs.joinpath(dir, name))
        if stat and (not kind or kind == stat.type) then
          return dir, name
        end
      end
    end
    local parent = vim.fs.dirname(dir)
    if not parent or parent == dir then
      return nil
    end
    dir = parent
  end
end

--- The path Neovim searches the root of `bufnr` from, as `vim.fs.root` takes it.
---@param bufnr integer
---@return string
local function start_of(bufnr)
  local path = vim.api.nvim_buf_get_name(bufnr)
  if vim.bo[bufnr].buftype ~= "" or path == "" then
    return uv.cwd() or ""
  end
  return path
end

--- Whether `vim.fs.root(bufnr, …)` may put the value of a variable into the path.
---@param bufnr integer
---@return boolean
function M.is_expanded(bufnr)
  local path = start_of(bufnr)
  return path:find("$", 1, true) ~= nil and not path:find("^%a[%w+.-]+://")
end

--- `vim.fs.root(bufnr, markers)` for the `root_markers` of a server. It is that function, except below a folder
--- with a `$` in its name.
---@param bufnr integer
---@param markers (string|string[]|fun(name: string, path: string): boolean)[] # In order of priority; a nested list is one priority.
---@return string|nil
function M.root(bufnr, markers)
  if not M.is_expanded(bufnr) then
    return vim.fs.root(bufnr, markers)
  end
  local path = start_of(bufnr)
  for _, marker in ipairs(markers) do
    local dir = M.holder(path, type(marker) == "string" and { marker } or marker)
    if dir then
      return dir
    end
  end
end

return M
