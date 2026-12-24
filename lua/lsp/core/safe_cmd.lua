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
