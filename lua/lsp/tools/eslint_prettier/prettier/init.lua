---@module 'lsp.tools.eslint_prettier.prettier'
--- Resolves and caches the `prettier` executable (PATH, falling back to
--- Mason's bin dir) -- the one thing `format.lua` needs before it can
--- spawn anything.
local executable = require("lib.nvim.cross.executable")
local M = { prettier_bin = nil }

---@param name string
---@return string|nil
local function resolve_executable(name)
  -- An absolute path, not the bare name: on Windows npm installs the tool as `<name>.cmd`,
  -- which libuv's spawn of the bare name does not find. And only from `$PATH`
  -- (`lsp.core.safe_cmd.find`): a `<name>.cmd` in the current folder is somebody's project.
  return require("lsp.core.safe_cmd").find(name) or executable.mason_bin(name)
end

function M.get_prettier_bin()
  if M.prettier_bin then
    return M.prettier_bin
  end
  M.prettier_bin = resolve_executable("prettier")
  return M.prettier_bin
end

---@param path string
function M.set_prettier_bin(path)
  M.prettier_bin = path
end

return M
