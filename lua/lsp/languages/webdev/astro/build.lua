---@module 'lsp.languages.webdev.astro.build'
--- The two Astro commands that run a program and wait for its end:
--- `:AstroBuild` (`astro build`, seconds to minutes) and `:AstroDevStop`
--- (`pkill -f "astro dev"`). Both used to wait with `vim.system():wait()`, so
--- the editor froze for the whole build (`testing perf`: a freeze at each
--- start, even with stand-ins that end at once). Now both run in the
--- background and report on the main loop:
---
--- - one build at a time: a second `:AstroBuild` is refused while one runs
--- - a build shows a progress indicator (lib.nvim progress, only after it has
---   run for a moment) and can be cancelled: `:AstroBuildCancel`, the progress
---   UI, or quitting Neovim (`VimLeavePre`); the cancel ends the whole process
---   tree (`astro` starts node and its workers), not only the direct child
--- - the outcome is said as before: the build's output, or a warning with the
---   exit code and what it wrote to stderr

local notify = require("lib.nvim.notify").create("[lsp.languages.webdev.astro.commands]")
local is_windows = require("lib.nvim.cross.platform.is_windows")
local run_argv = require("lib.nvim.cross.run_argv")

local M = {}

---The program to start for `name`: on Windows the one on `$PATH` (`<name>.cmd` first, as npm
---installs command line tools), never one from the current folder, where `exepath()` would look
---first: an `astro.cmd` in a cloned project is not astro. nil when there is none. Elsewhere the
---bare name, so that a stand-in on the PATH takes it.
---@param name string
---@return string|nil
function M.program(name)
  if is_windows() then
    return require("lsp.core.safe_cmd").find(name)
  end
  return name
end

---`astro <subcommand>` in a terminal in the current window. On Windows not through the shell:
---cmd.exe looks into the current folder first.
---@param subcommand string  "dev" or "preview"
---@return boolean started
function M.terminal(subcommand)
  if not is_windows() then
    vim.cmd("terminal astro " .. subcommand)
    return true
  end
  local program = M.program("astro")
  if not program then
    notify.warn("astro not found on PATH")
    return false
  end
  local argv, refused = require("lsp.core.safe_cmd").argv(program, { subcommand })
  if not argv then
    notify.error("astro not started: " .. refused)
    return false
  end
  vim.cmd("enew")
  vim.fn.jobstart(argv, { term = true })
  return true
end

---@class Lsp.Astro.Run
---@field cancel fun()  Stop it: the process tree ends, the outcome reads "cancelled".

---What runs now, by kind; nil when nothing does.
---@type table<string, Lsp.Astro.Run|nil>
local running = {}

---Start `argv` in the background, one run per `kind`. `on_done` hears the outcome on the
---main loop exactly once (also for a program that cannot be started, and for a cancel).
---@param kind string
---@param argv string[]
---@param opts { title: string, text: string, progress: boolean }
---@param on_done fun(result: { code: integer, stdout: string, stderr: string, cancelled: boolean })
---@return Lsp.Astro.Run|nil run  nil when another run of `kind` is still going.
local function start(kind, argv, opts, on_done)
  if running[kind] then
    return nil
  end
  local cancelled = false
  local progress = opts.progress and require("lib.nvim.progress").create({ title = opts.title })
    or nil
  local group = vim.api.nvim_create_augroup("AstroRun." .. kind, { clear = true })
  ---@type Lsp.Astro.Run
  local this = { cancel = function() end }
  running[kind] = this
  local handle ---@type { stop: fun(...), is_finished?: fun(): boolean }|nil

  ---@param result { code: integer, stdout?: string, stderr?: string }
  local function finish(result)
    if running[kind] ~= this then
      return
    end
    running[kind] = nil
    pcall(vim.api.nvim_del_augroup_by_id, group)
    local ok = result.code == 0 and not cancelled
    if progress then
      if ok then
        progress:finish("done")
      else
        progress:cancel(cancelled and "cancelled" or ("exited " .. result.code))
      end
    end
    on_done({
      code = result.code,
      stdout = result.stdout or "",
      stderr = result.stderr or "",
      cancelled = cancelled,
    })
  end

  function this.cancel()
    if running[kind] ~= this or cancelled then
      return
    end
    cancelled = true
    if handle and not (handle.is_finished and handle.is_finished()) then
      -- the tree: `astro` runs node, node runs its workers
      handle.stop("sigterm", { escalate_ms = 1500 })
    end
    -- the end arrives through the exit callback; a run whose end is already on its way
    -- (scheduled) reads as cancelled all the same
  end
  if progress then
    progress:on_cancel(this.cancel)
    progress:update({ text = opts.text })
  end
  -- a program started from the editor must not outlive it (`:qa` leaves `vim.system`
  -- children running)
  vim.api.nvim_create_autocmd("VimLeavePre", { group = group, once = true, callback = this.cancel })

  -- on_done of run_argv runs on the main loop (vim.schedule), also for a failed spawn
  handle = run_argv.run_async_captured(argv, function(_, stdout, code, stderr, signal)
    -- libuv reports a program a signal ended (the OOM killer, a crash) as exit code 0 plus
    -- the signal: that build did not succeed. The shell convention, 128 + signal.
    if code == 0 and signal and signal ~= 0 then
      code = 128 + signal
    end
    finish({ code = code, stdout = stdout, stderr = stderr })
  end, nil, { cwd = vim.fn.getcwd() })
  return running[kind] == this and this or nil
end

---`astro build` in the working directory, in the background.
---@return boolean started  false when astro is missing or a build already runs (said).
function M.build()
  if running.build then
    notify.warn("astro build is already running (:AstroBuildCancel stops it)")
    return false
  end
  -- `vim.system` raises outright on a missing executable rather than returning a
  -- non-zero result: without this, running it where astro is not installed said
  -- "vim/_core/system.lua:324: ENOENT: no such file or directory (cmd): 'astro'",
  -- which reads like a bug in Neovim.
  local program = vim.fn.executable("astro") == 1 and M.program("astro") or nil
  if not program then
    notify.warn("astro not found on PATH")
    return false
  end
  local argv, refused = require("lsp.core.safe_cmd").argv(program, { "build" })
  if not argv then
    notify.error("astro build not started: " .. refused)
    return false
  end
  local run = start(
    "build",
    argv,
    { title = "[astro build]", text = "astro build", progress = true },
    function(res)
      if res.cancelled then
        notify.warn("astro build cancelled")
        return
      end
      -- `res.stdout or res.stderr` never reached stderr: the output is "" (truthy in
      -- Lua), not nil, for an empty stream. A failing build therefore showed an empty
      -- INFO notification and swallowed the error the build wrote to stderr.
      local out = res.stdout
      if out == "" then
        out = res.stderr
      end
      if res.code == 0 then
        notify.info(out)
      else
        notify.warn(("astro build exited %d\n%s"):format(res.code, out))
      end
    end
  )
  return run ~= nil
end

---Stop the running `astro build`.
---@return boolean stopped  false when none runs.
function M.cancel()
  local run = running.build
  if not run then
    notify.info("no astro build is running")
    return false
  end
  run.cancel()
  return true
end

---Is an `astro build` running?
---@return boolean
function M.building()
  return running.build ~= nil
end

---`pkill -f "astro dev"` in the background (the dev server `:AstroDevStart` runs).
---@return boolean started
function M.dev_stop()
  local pkill = vim.fn.executable("pkill") == 1 and M.program("pkill") or nil
  if not pkill then
    notify.warn("pkill not available on this system")
    return false
  end
  if running.dev_stop then
    return false
  end
  local run = start(
    "dev_stop",
    { pkill, "-f", "astro dev" },
    { title = "[astro dev stop]", text = "pkill", progress = false },
    function(res)
      -- pkill: 0 = something matched and was signalled, 1 = nothing matched
      if res.code == 0 then
        notify.notify("Astro dev server stopped")
      elseif res.code == 1 and not res.cancelled then
        notify.info("No Astro dev server was running")
      else
        notify.warn(("pkill exited %d\n%s"):format(res.code, res.stderr))
      end
    end
  )
  return run ~= nil
end

return M
