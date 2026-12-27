---@module 'lsp.tools.eslint_prettier.eslint.fix'
--- Run eslint_d --fix on current file (uses resolved bin)
local notify = require("lib.nvim.notify").create("[lsp.tools.eslint_prettier.eslint.fix]")
local spawn_capture = require("lib.nvim.cross.uv.spawn_capture")

local api = vim.api
local eslint = require("lsp.tools.eslint_prettier.eslint")

local M = {}

---@param text string
---@return string[] non-empty lines
local function non_empty_lines(text)
  local out = {}
  for _, l in ipairs(vim.split(text, "\n", { plain = true })) do
    if l ~= "" then
      out[#out + 1] = l
    end
  end
  return out
end

--- run async command and collect stdout/stderr
---@param argv string[] list of command + args
---@param opts table|nil
local function run_cmd_collect(argv, opts)
  opts = opts or {}
  spawn_capture(argv, { cwd = opts.cwd }, function(result)
    if opts.on_exit then
      -- code 0 with a signal is a process that was killed (the OOM killer), not a success
      local code = result.code
      if code == 0 and (result.signal or 0) ~= 0 then
        code = 128 + result.signal
      end
      opts.on_exit(code, non_empty_lines(result.stdout), non_empty_lines(result.stderr))
    end
  end)
end

--- May the next tool run on `bufnr`, now that eslint has exited with `code`?
---
--- eslint takes seconds, and the buffer lives on meanwhile. Deleted, there is
--- nothing to name. Edited, prettier would write it out first (it saves a
--- modified buffer): over what eslint has just fixed on disk, half-typed text
--- included. The next save runs both again. `code` -1 is "eslint never ran",
--- which leaves nothing on disk to lose.
---@internal
---@param bufnr integer
---@param code integer
---@return boolean
function M.may_chain(bufnr, code)
  if not api.nvim_buf_is_valid(bufnr) then
    return false
  end
  return code == -1 or not api.nvim_get_option_value("modified", { buf = bufnr })
end

--- Run `eslint_d --fix` over the buffer's file.
---
--- `on_done` exists because prettier has to wait for this: both tools rewrite
--- the same path, so started together the slower one's write lands last and
--- the other's is gone. It is called exactly once, on every exit -- including
--- the ones where nothing was run at all -- so a caller can chain on it
--- without having to guess whether eslint was reached.
---@param bufnr number|nil
---@param on_done fun(code: integer)|nil # called once, after eslint has exited
function M.eslint_fix(bufnr, on_done)
  local function done(code)
    if on_done then
      on_done(code)
    end
  end

  bufnr = bufnr or api.nvim_get_current_buf()
  local filename = api.nvim_buf_get_name(bufnr)
  if filename == "" then
    notify.warn("No file to lint")
    return done(-1)
  end

  local bin = eslint.get_eslint_bin()
  if not bin then
    notify.error("eslint_d not found (PATH or mason).")
    return done(-1)
  end

  -- Never through cmd.exe with a name it would read (`lsp.core.safe_cmd`).
  local args, refused = require("lsp.core.safe_cmd").argv(bin, { "--fix", filename })
  if not args then
    notify.error("eslint_d not started: " .. refused)
    return done(-1)
  end

  -- Write buffer before running eslint. 1, not -1: the buffer still holds what
  -- is not on disk, so nothing may follow.
  if not require("lsp.tools.eslint_prettier.core.save")(bufnr) then
    return done(1)
  end

  -- Resolve the project root and run from there.
  local root = require("lsp.tools.eslint_prettier.core.config_root").eslint(bufnr)
  if not root then
    notify.warn("Could not determine project root, using current directory.")
    root = vim.fn.getcwd()
  end

  -- Sammle stdout/stderr, setze cwd auf Projekt-Root
  run_cmd_collect(args, {
    cwd = root,
    on_exit = function(code, stdout, stderr)
      -- On every exit, not only on 0: eslint exits 1 when problems are left that
      -- `--fix` cannot solve, and has written the ones it could by then.
      vim.cmd("checktime") -- Refresh buffer
      if code == 0 then
        notify.info("eslint_d: fixed")
      else
        local msg = {}

        if stdout and #stdout > 0 then
          table.insert(msg, "[stdout]")
          vim.list_extend(msg, stdout)
        end

        if stderr and #stderr > 0 then
          table.insert(msg, "[stderr]")
          vim.list_extend(msg, stderr)
        end

        if #msg == 0 then
          table.insert(msg, "eslint_d returned non-zero exit code, but no output captured.")
        end

        notify.error(table.concat(msg, "\n"))
      end
      done(code)
    end,
  })
end

return M
