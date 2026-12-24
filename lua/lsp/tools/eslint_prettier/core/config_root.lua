---@module 'lsp.tools.eslint_prettier.core.config_root'
--- The directory whose eslint/prettier config applies to a buffer.
---
--- `find_root` answers the nearest `package.json`, which in a monorepo is the
--- package, while the config often sits once at the top of the repository. Both
--- tools look for it upwards themselves; so does this, up to the directory that
--- holds `.git`. Without a `.git` above, only the project root itself counts: a
--- stray config in the home directory is not a project's choice.
local find_root = require("lsp.tools.eslint_prettier.core.find_root")
local check = require("lsp.tools.eslint_prettier.core.check_config")

local uv = vim.uv or vim.loop

local M = {}

---@param bufnr integer|nil
---@param has_config fun(root: string|nil): boolean
---@return string|nil root the project root when no config is found, nil for an unnamed buffer
local function config_root(bufnr, has_config)
  local root = find_root(bufnr)
  if not root then
    return nil
  end
  if has_config(root) then
    return root
  end
  local found
  local dir = root
  while not uv.fs_stat(dir .. "/.git") do
    local parent = vim.fs.dirname(dir)
    if not parent or parent == dir then
      return root
    end
    dir = parent
    if not found and has_config(dir) then
      found = dir
    end
  end
  return found or root
end

---@param bufnr integer|nil
---@return string|nil
function M.eslint(bufnr)
  return config_root(bufnr, check.has_eslint)
end

---@param bufnr integer|nil
---@return string|nil
function M.prettier(bufnr)
  return config_root(bufnr, check.has_prettier)
end

return M
