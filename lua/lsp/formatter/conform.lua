---@module 'lsp.formatter.conform'
--- Conform setup and utilities.
--- Adds a helper to format while preserving all window views that display the buffer.
---
--- This is the file that *does* carry the OS-specific bits -- the PATH
--- separator, the Mason bin path, the `.cmd` suffix -- and it branches on all
--- three. The header used to say "Linux/macOS focused", which was already
--- untrue of the code below it on the day it was written.

local notify = require("lib.nvim.notify").create("[lsp.formatter.conform]")
local sys_env = require("lib.nvim.system.env")
local safe_cmd = require("lsp.core.safe_cmd")

local api = vim.api
local fn = vim.fn
local env = vim.env
local uv = vim.uv or vim.loop

---@class ConformPolicy
local M = {}

-- Add mason/bin to PATH defensively (works even if mason isn't loaded yet)
-- Keeps the user's PATH untouched beyond prepending a single path once.
local function ensure_mason_in_path()
  local sep = sys_env.get().is_windows and ";" or ":"
  local mason_bin = fn.stdpath("data") .. "/mason/bin"
  local PATH = env.PATH or ""
  if not string.find(PATH, mason_bin, 1, true) then
    env.PATH = mason_bin .. sep .. PATH
  end
end

-- Resolve an executable across common install locations (pipx, mason, pyenv, Windows)
-- Keeps the original behavior; prefer linux/macOS paths but does not break on Windows.
--
-- Called by conform when a formatter is first used, not at setup(): a tool that
-- is NOT installed costs a full $PATH x $PATHEXT walk (~40 ms on Windows), and
-- setup() used to pay that for every formatter in the table at startup.
---@param cmd string
---@return string
local function resolve(cmd)
  -- Memoized per name, and from the absolute entries of $PATH only: `exepath()`
  -- looks into the current folder first on Windows.
  local found = safe_cmd.find(cmd)
  if found then
    return found
  end
  local home = (uv.os_homedir and uv.os_homedir())
    or os.getenv("HOME")
    or os.getenv("USERPROFILE")
    or ""
  ---@type string[]
  local candidates = {
    fn.stdpath("data") .. "/mason/bin/" .. cmd .. (sys_env.get().is_windows and ".cmd" or ""),
    home .. "/.local/bin/" .. cmd,
    home .. "/.pyenv/shims/" .. cmd,
    home .. "/AppData/Roaming/Python/Scripts/" .. cmd .. ".exe",
  }
  for i = 1, #candidates do
    local p = candidates[i]
    if
      type(p) == "string"
      and p ~= ""
      and ((uv.fs_stat and uv.fs_stat(p)) or fn.filereadable(p) == 1)
    then
      return p
    end
  end
  -- Not installed anywhere we know. Hand conform an ABSOLUTE path -- the Mason
  -- location, which is also where a later Mason install would land -- and not
  -- the bare name: conform runs `vim.fn.executable(command)` on every format
  -- call, and for a bare name that is the full $PATH walk each time (~40 ms per
  -- missing formatter in the chain, on every save); for an absolute path it is
  -- one stat. `candidates[1]` is that Mason path.
  return candidates[1]
end

--- The `build_cmd` functions made by `guard_commands`, so that a second `setup()` wraps nothing.
---@type table<function, boolean>
local guarded = setmetatable({}, { __mode = "k" })

--- May `path` stand on a line a shell reads (cmd.exe, PowerShell or a Unix shell, whatever 'shell'
--- is)? Only what none of them reads as more than a part of a name; PowerShell takes the typographic
--- quotes (U+2018 to U+201F) for quotes too.
---@param path string
---@return boolean
local function plain_for_shell(path)
  return path:find("^[%w _%.%-:/\\+~\128-\255]*$") ~= nil
    and path:find("\226\128[\152-\159]") == nil
end

--- Check what conform is about to start, on Windows (`lsp.core.safe_cmd`): every formatter goes
--- through `conform.runner.build_cmd`, also conform's own definitions (`stylua`, `jq`, ...).
---
--- Conform resolves a bare command with `exepath()`, which looks into the current folder first, and
--- a `.cmd` formatter gets the file name (`--stdin-filepath`) read again by `cmd.exe`. So a bare
--- name is looked up on `$PATH` only, an npm or Mason shim is started as `node <script>`, and what
--- cmd.exe would read starts nothing. A formatter whose `args` are one string (conform's
--- `shellcheck`, `snakefmt`) runs through 'shell' with the file name in the line, unquoted: only for a
--- name no shell reads.
---@return nil
local function guard_commands()
  local ok, runner = pcall(require, "conform.runner")
  if not ok or type(runner.build_cmd) ~= "function" or guarded[runner.build_cmd] then
    return
  end
  local build = runner.build_cmd

  ---@param name string
  ---@param why string
  ---@return string[]
  local function refuse(name, why)
    notify.error(("%s not started: %s"):format(name, why))
    -- an empty program name: `vim.system` raises, conform reports the formatter as failed
    return { "" }
  end

  local function build_safe(name, ctx, config)
    if fn.has("win32") ~= 1 then
      return build(name, ctx, config)
    end
    local command = config.command
    if type(command) == "function" then
      command = command(config, ctx)
    end
    local program ---@type string|nil
    if not command:find("[/\\]") then
      program = safe_cmd.find(command)
    elseif command:match("^%a:[/\\]") or command:match("^[/\\]") then
      program = command
    end
    if not program then
      return refuse(name, command .. " is not on PATH (the current folder is not searched)")
    end
    local through_shell = false
    ---@param args any  # `args` / `range_args` of the formatter
    ---@return any      # the same, noting when they are one string
    local function watched(args)
      if type(args) == "function" then
        return function(...)
          local made = args(...)
          through_shell = through_shell or type(made) == "string"
          return made
        end
      end
      return args
    end
    local used = ctx.range and config.range_args and "range_args" or "args"
    through_shell = type(config[used]) == "string"
    local cmd = build(
      name,
      ctx,
      vim.tbl_extend("force", {}, config, { command = program, [used] = watched(config[used]) })
    )
    if through_shell and not (plain_for_shell(ctx.filename) and plain_for_shell(program)) then
      return refuse(name, "it runs through 'shell', which would read the path " .. ctx.filename)
    end
    local argv, why = safe_cmd.argv(cmd[1], vim.list_slice(cmd, 2))
    if not argv then
      return refuse(name, why or "cmd.exe would read its arguments")
    end
    return argv
  end

  guarded[build_safe] = true
  runner.build_cmd = build_safe
end

-- Collect per-window views for all windows currently showing bufnr.
---@param bufnr integer
---@return table<integer, table> views_by_win
local function collect_views(bufnr)
  local views = {} ---@type table<integer, table>
  for _, win in ipairs(api.nvim_list_wins()) do
    if api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == bufnr then
      -- winsaveview() is per-current-window; use nvim_win_call to scope it.
      local ok, view = pcall(api.nvim_win_call, win, function()
        return fn.winsaveview()
      end)
      if ok and type(view) == "table" then
        views[win] = view
      end
    end
  end
  return views
end

-- Restore all previously collected views if windows are still valid.
---@param views_by_win table<integer, table>
---@return nil
local function restore_views(views_by_win)
  for win, view in pairs(views_by_win) do
    if api.nvim_win_is_valid(win) then
      pcall(api.nvim_win_call, win, function()
        pcall(fn.winrestview, view)
      end)
    end
  end
end

-- Public helper: Format with Conform while preserving all window views.
-- Synchronous formatting is used to avoid race conditions with subsequent write.
-- `bufnr` and `async` are not negotiable: `opts` cannot override them, see below.
---@param bufnr integer|nil
---@param opts table|nil
---@return boolean
function M.format_preserve_view(bufnr, opts)
  -- The real number: `collect_views` compares it with what the windows show.
  if bufnr == nil or bufnr == 0 then
    bufnr = api.nvim_get_current_buf()
  end
  local ok_conform, conform = pcall(require, "conform")
  if not ok_conform or type(conform.format) ~= "function" then
    return false
  end
  if vim.bo[bufnr].buftype ~= "" then
    return false
  end
  local views = collect_views(bufnr)
  -- "Force synchronous" used to be a comment on a `tbl_extend("force", defaults,
  -- opts)` whose *caller* side won, so `async = true` passed in by a caller
  -- overrode the very thing this helper exists to guarantee. Measured with a
  -- fake Conform that edits the buffer from `vim.schedule` (what a real async
  -- formatter does): with `{ async = true }`, save 1 wrote the unformatted
  -- "save one" to disk and save 2 wrote the formatted text -- the edit landed
  -- one save late, and `restore_views` below ran before the edit existed.
  -- So: take the caller's options first, then nail down the two fields that
  -- are this function's contract rather than a preference.
  local call_opts = vim.tbl_extend("force", {
    timeout_ms = 1200,
    lsp_fallback = true,
  }, opts or {})
  call_opts.bufnr = bufnr
  call_opts.async = false -- critical for deterministic restore
  local ok = pcall(conform.format, call_opts)
  restore_views(views)
  return ok == true
end

---@return nil
function M.setup()
  local ok, conform = pcall(require, "conform")
  if not ok then
    return
  end

  ensure_mason_in_path()
  guard_commands()

  conform.setup({
    formatters_by_ft = {
      lua = { "stylua" },
      --   go = { "goimports", "gofmt" },
      javascript = { "prettierd", "prettier" },
      typescript = { "prettierd", "prettier" },
      typescriptreact = { "prettierd", "prettier" },
      javascriptreact = { "prettierd", "prettier" },
      json = { "jq" },
      css = { "prettierd", "prettier" },
      html = { "prettierd", "prettier" },
      --  zig = { "zigfmt" },
      --  c = { "clang_format" },
      --  cpp = { "clang_format" },
      cs = { "csharpier" },
      markdown = { "mdformat", "prettierd", "prettier" },
      sh = { "shfmt", "shellharden" }, -- shfmt first (idempotent), shellharden optional
      bash = { "shfmt", "shellharden" },
      zsh = { "shfmt" }, -- shellharden may warn on zsh-isms; keep optional
      -- ksh = { "shfmt" },
    },

    -- Explicit commands so Conform can find the executables reliably. Functions,
    -- resolved when the formatter is used: see `resolve`.
    formatters = {
      mdformat = {
        command = function()
          return resolve("mdformat")
        end,
        args = { "-" },
        stdin = true,
        env = { PYTHONIOENCODING = "utf-8", PYTHONUTF8 = "1" },
      },
      prettierd = {
        command = function()
          return resolve("prettierd")
        end,
      },
      prettier = {
        command = function()
          return resolve("prettier")
        end,
        -- No `--stdin-filepath` here: conform's own prettier args carry it.
      },

      shfmt = {
        command = function()
          return resolve("shfmt")
        end,
        -- -i 2 (indent=2), -ci (switch-case indent), -sr (space redirect), -bn (binary ops on new line)
        args = { "-i", "2", "-ci", "-sr", "-bn" },
        stdin = true,
      },
      shellharden = {
        command = function()
          return resolve("shellharden")
        end,
        -- Reads stdin and writes stdout; acts as a safe rewriter/formatter.
        -- Stdin is the empty file name: `-` is "No such option." and exit 3.
        args = { "--transform", "" },
        stdin = true,
      },
    },

    notify_on_error = true,
  })
end

-- Small helper to show which formatter chain is configured & available for current buffer
---@param bufnr integer|nil
---@return nil
function M.which(bufnr)
  bufnr = bufnr or 0
  local ft = vim.bo[bufnr].filetype
  ---@type string[]
  local chain = (ft == "markdown") and { "mdformat", "prettierd", "prettier" }
    or (ft == "markdown.mdx") and { "prettierd", "prettier" }
    or {}
  if #chain == 0 then
    notify.info("No formatter chain known for filetype=" .. tostring(ft))
    return
  end
  local lines = { "Formatters for filetype=" .. ft .. ":" }
  for i = 1, #chain do
    local name = chain[i]
    local cmd = (name == "mdformat" and resolve("mdformat"))
      or (name == "prettierd" and resolve("prettierd"))
      or resolve("prettier")
    local found = fn.exepath(cmd) or ""
    local ok = (found ~= "")
    lines[#lines + 1] = string.format(
      " - %s: %s%s",
      name,
      (ok and found or cmd),
      ok and " (available)" or " (NOT FOUND)"
    )
  end
  notify.info(table.concat(lines, "\n"))
end

return M
