---@module 'lsp.core.safe_cmd'
---@brief Keep a file or folder name from being read by `cmd.exe` as a command.
---@description
--- Windows runs a `.cmd` / `.bat` through `cmd.exe /c`, which reads the whole command line
--- again, and libuv quotes for the C runtime only. A formatter started through npm's `.cmd` shim
--- with a file called `a&b.ts` therefore runs `b.ts` as a second command.
---
--- Two answers, in this order:
---
--- 1. `argv()` starts the script behind the shim with `node` (`mason_node.from_shim`): no
---    `cmd.exe`, every name is fine.
--- 2. Where that is not possible the batch file is started only if `lib.nvim.cross.batch_argv`
---    says cmd.exe reads nothing into the words. With a lib.nvim that has no such module nothing
---    is started through a batch file.

local M = {}

---@param program string
---@return boolean
local function is_batch_on_windows(program)
  if vim.fn.has("win32") ~= 1 then
    return false
  end
  -- Windows ignores dots and blanks at the end of a file name
  local name = program:gsub("[. ]+$", ""):lower()
  return name:find("%.cmd$") ~= nil or name:find("%.bat$") ~= nil
end

--- Hits only: a tool installed while Neovim runs (`:MasonInstall`) must be found.
---@type table<string, { path_env: string, found: string }>
local looked_up = {}

--- Whether `path` says where it is without the current folder. An empty or relative entry of
--- `$PATH` means a folder below the current one.
---@param path string
---@return boolean
local function is_absolute(path)
  return path:match("^%a:[/\\]") ~= nil or path:match("^[/\\]") ~= nil
end

---@param path string
---@param windows boolean
---@return boolean
local function is_program(path, windows)
  local uv = vim.uv or vim.loop
  local stat = uv.fs_stat(path)
  if not stat or stat.type ~= "file" then
    return false
  end
  return windows or uv.fs_access(path, "X") == true
end

--- The program called `name`, from the absolute entries of `$PATH` only. Never from the current
--- folder: `exepath()` and `executable()` look there first on Windows, so a `prettier.cmd` lying
--- in a cloned project would be started. The first hit in `$PATH` order; on Windows only with an
--- extension Windows runs (in `PATHEXT` order), never the shell script without one that npm puts
--- beside `<name>.cmd`.
---@param name string  # a bare name, no folder
---@return string|nil path  # absolute
function M.find(name)
  local windows = vim.fn.has("win32") == 1
  local path_env = vim.env.PATH or ""
  local hit = looked_up[name]
  if hit and hit.path_env == path_env and is_program(hit.found, windows) then
    return hit.found
  end

  local native = package.config:sub(1, 1) == "\\"
  local dirs = {}
  for _, dir in ipairs(vim.split(path_env, native and ";" or ":", { plain = true })) do
    dir = dir:gsub('^"(.*)"$', "%1")
    if is_absolute(dir) then
      dirs[#dirs + 1] = (dir:gsub("[/\\]+$", ""))
    end
  end
  local files = { name }
  local ext = name:lower():match("%.(%a+)$")
  if windows and not (ext == "com" or ext == "exe" or ext == "bat" or ext == "cmd") then
    files = { name .. ".com", name .. ".exe", name .. ".bat", name .. ".cmd" }
  end

  local found ---@type string|nil
  for _, dir in ipairs(dirs) do
    for _, file in ipairs(files) do
      local candidate = dir .. "/" .. file
      if is_program(candidate, windows) then
        found = native and (candidate:gsub("/", "\\")) or candidate
        break
      end
    end
    if found then
      break
    end
  end
  looked_up[name] = found and { path_env = path_env, found = found } or nil
  return found
end

--- May `argv` be handed to a process as it is? Always for a program that is no batch file.
---@param argv string[]
---@return boolean ok
---@return string|nil err  # why it must not be started
function M.check(argv)
  if not is_batch_on_windows(argv[1]) then
    return true
  end
  local ok, batch_argv = pcall(require, "lib.nvim.cross.batch_argv")
  if not ok then
    return false,
      ("%s is a batch file and this lib.nvim cannot check what cmd.exe would read into its arguments (update lib.nvim)"):format(
        argv[1]
      )
  end
  return batch_argv.check(argv)
end

--- The command that starts `program` with `args`: `node <script> ...` for a Node tool behind a
--- batch shim, else `program` itself when `check()` allows it.
---@param program string    # resolved path of the tool
---@param args string[]
---@return string[]|nil argv
---@return string|nil err   # set when nothing may be started
function M.argv(program, args)
  if is_batch_on_windows(program) then
    local direct = require("lsp.core.mason_node").from_shim(program)
    if direct then
      return vim.list_extend(direct, args)
    end
  end
  local argv = vim.list_extend({ program }, args)
  local ok, err = M.check(argv)
  if not ok then
    return nil, err
  end
  return argv
end

return M
