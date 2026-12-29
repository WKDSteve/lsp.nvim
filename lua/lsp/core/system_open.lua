---@module 'lsp.core.system_open'
--- Open a path or URL in the application the system has for it: `vim.ui.open`, and on Windows and WSL
--- `lib.nvim.cross.open_default`, because the default command of `vim.ui.open` reads the target as command text there.

---@internal
--- `target` in a form `vim.ui.open` leaves alone. It takes `$NAME` in a path for a variable, so the real folder
--- `$HOME` below a project would open as another one; a `file://` address keeps its name. Every other path and any
--- URL stays as it is.
---@param target string
---@return string
local function real_name(target)
  if
    target:sub(1, 1) == "/"
    and vim.fs.normalize(target, { expand_env = true })
      ~= vim.fs.normalize(target, { expand_env = false })
  then
    -- "//x" is "/x" here, but the host x in an address
    return require("lsp.core.uri").from_fname((target:gsub("^/+", "/")))
  end
  return target
end

---@param target string  a URL or the real, absolute name of a file or folder: nothing in it is expanded
---@return any opened  a job object or true, nil or false when nothing could open it
---@return string|nil err
return function(target)
  if vim.fn.has("win32") == 1 or vim.fn.has("wsl") == 1 then
    return require("lib.nvim.cross.open_default")(target)
  end
  return vim.ui.open(real_name(target))
end
