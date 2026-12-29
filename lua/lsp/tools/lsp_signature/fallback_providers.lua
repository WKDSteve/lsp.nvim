---@module 'lsp.tools.lsp_signature.fallback_providers'
--- Query alternative LSP providers when signatureHelp and hover return nothing.
--- Tries a sequence of LSP methods (typeDefinition, implementation, references)
--- and formats the first non-empty result into a list of lines suitable for
--- `open_floating_preview`. The preview will receive a `footer` (shortened path)
--- so the UI can show the origin centered at the bottom.
---
--- API:
---   M.try_providers(clients, params, opts)
--- opts:
---   - mode: string|nil  -- passed to open_floating_preview / callbacks
---   - callback: fun(buf,win)|nil
---   - providers: string[]|nil  -- override default provider list
local notify = require("lib.nvim.notify").create("[lsp.tools.lsp_signature.fallback_providers]")

local M = {}

local open_floating_preview = require("lsp.tools.lsp_signature.open_floating_preview")
local state = require("lsp.tools.lsp_signature.state")
local helper = require("lsp.tools.lsp_signature.utils.helper")
local api = vim.api
local schedule = vim.schedule
local uri_to_fname = require("lsp.core.uri").to_fname

--- Provider list in preferred order. Can be adjusted.
local DEFAULT_PROVIDERS = {
  "textDocument/typeDefinition",
  "textDocument/implementation",
  "textDocument/references",
}

--- The jump of the user that leads where a provider's answer points: `vim.lsp.buf.<name>()`.
---@type table<string, string>
local JUMP = {
  ["textDocument/typeDefinition"] = "type_definition",
  ["textDocument/implementation"] = "implementation",
  ["textDocument/references"] = "references",
}

-- Helper: obtain a short preview snippet from a file/uri at a 0-based line index.
--- @param uri_or_fname string
--- @param lnum0 integer
--- @param from integer # The buffer the server was asked for.
--- @return string snippet
--- @return string|nil host # Another computer the file is on: it is not read there.
local function get_line_preview(uri_or_fname, lnum0, from)
  local fname = uri_or_fname or ""
  -- if it looks like a URI, convert
  if fname:match("^%a[%w+.-]*://") then
    fname = uri_to_fname(fname)
  end

  -- try to read the buffer for that file, or load file contents temporarily
  -- (compared by key: on Windows a buffer name and a server's URI differ in separators and case)
  local ok, lines
  local key = require("lsp.core.workspace_projects").key
  local wanted = key(fname)
  -- cheap test first: this runs for every buffer, once per location of the answer
  local tail = (fname:match("[^/\\]+$") or fname):lower()
  for _, bufnr in ipairs(api.nvim_list_bufs()) do
    if api.nvim_buf_is_loaded(bufnr) then
      local bufname = api.nvim_buf_get_name(bufnr)
      if bufname:sub(-#tail):lower() == tail and key(bufname) == wanted then
        ok = true
        lines = api.nvim_buf_get_lines(bufnr, lnum0, lnum0 + 1, false)
        break
      end
    end
  end

  if not ok then
    local host = require("lsp.core.foreign").refused(fname, from)
    if host then
      return "", host
    end
    local f_ok, f = pcall(io.open, fname, "r")
    if f_ok and f then
      local skip = 0
      local content_line
      for line in f:lines() do
        if skip == lnum0 then
          content_line = line
          break
        end
        skip = skip + 1
      end
      f:close()
      if content_line then
        lines = { content_line }
      end
    end
  end

  local snippet = ""
  if type(lines) == "table" and lines[1] then
    snippet = lines[1]:gsub("^%s+", ""):gsub("%s+$", "")
    if #snippet > 140 then
      snippet = snippet:sub(1, 137) .. "..."
    end
  end
  return snippet
end

-- Helper: normalize Location, LocationLink, or array into a flat list of {uri, lnum0, col0, name?}
--- @param result any
--- @return table[] list
local function flatten_locations(result)
  local out = {}
  if not result then
    return out
  end

  local function push_loc(uri, range, name)
    local s = range and range.start
    if s then
      table.insert(out, { uri = uri, lnum = (s.line or 0), col = (s.character or 0), name = name })
    end
  end

  local function handle_item(item)
    if item == nil then
      return
    end
    -- LocationLink has targetUri and targetRange / targetSelectionRange
    if item.targetUri and item.targetRange then
      push_loc(
        item.targetUri,
        item.targetRange,
        (item.targetSelectionRange and item.targetSelectionRange) or nil
      )
    elseif item.uri and item.range then
      push_loc(item.uri, item.range, nil)
    elseif type(item) == "string" then
      -- if server returned string (rare), just add as name-only
      table.insert(out, { uri = nil, lnum = 0, col = 0, name = item })
    end
  end

  if vim.islist(result) then
    for _, item in ipairs(result) do
      handle_item(item)
    end
  else
    handle_item(result)
  end

  return out
end

-- Formats one location entry into a displayable main line and a display_path footer.
-- Returns: main_line (string), display_path (string)
--- @param entry table
--- @param from integer # The buffer the server was asked for.
--- @return string|nil, string|nil, string|nil, number|nil, number|nil, string|nil host
local function format_location_line_for_preview(entry, from)
  if not entry then
    return nil, nil, nil, nil, nil
  end

  local uri = entry.uri or ""
  local fname = uri ~= "" and uri_to_fname(uri) or "[unknown]"
  local display_path = helper.shorten_display_path(fname)

  local lnum = (entry.lnum or 0) + 1
  local col = (entry.col or 0) + 1
  local snippet, host = get_line_preview(uri or fname, entry.lnum or 0, from)
  local name = entry.name and tostring(entry.name) or ""

  -- Prefer to show the actual snippet (code/signature) as the main line.
  -- Fallback to symbol name or a compact "line X, col Y" notation when snippet missing.
  local main
  if snippet and snippet ~= "" then
    main = snippet
  elseif name ~= "" then
    main = name
  else
    main = string.format("line %d, col %d", lnum, col)
  end

  -- append a small suffix (symbol name) if available and not redundant
  if name ~= "" and (not main:find(name, 1, true)) then
    main = main .. "  –  " .. name
  end

  if host then
    main = ("%s  –  on another computer%s, not read"):format(
      main,
      host ~= "" and " (" .. require("lsp.core.foreign").text(host) .. ")" or ""
    )
  end

  return main, display_path, fname, lnum, col, host
end

--- Try providers for a single client sequentially. On first non-empty result,
--- open floating preview and invoke callback(buf,win).
--- @param client table
--- @param params table
--- @param providers string[] list of LSP method names
--- @param opts table|nil
local function try_client_providers(client, params, providers, opts)
  opts = opts or {}
  local mode = opts.mode
  local callback = opts.callback
  local from = opts.bufnr or api.nvim_get_current_buf()

  local i = 1
  local function next_provider()
    local method = providers[i]
    if not method then
      -- exhausted providers for this client
      return
    end
    i = i + 1

    local handler = function(_, result)
      local locs = flatten_locations(result)
      if locs and #locs > 0 then
        local lines = {}
        local footer = nil
        local first_fname, first_lnum, first_col = nil, nil, nil
        local far, first_far = false, false

        for _, entry in ipairs(locs) do
          local main, dp, full_fname, lnum, col, host =
            format_location_line_for_preview(entry, from)
          far = far or host ~= nil
          if main then
            table.insert(lines, main)
            if not footer and dp then
              footer = dp
            end
            if not first_fname and full_fname then
              first_fname = full_fname
              first_lnum = lnum
              first_col = col
              first_far = host ~= nil
            end
          end
        end

        if far then
          lines[#lines + 1] = ("%s in the code goes there."):format(
            require("lsp.core.foreign").key_for(JUMP[method] or "definition", from)
          )
        end

        schedule(function()
          -- Another client was faster: its popup is the one on screen.
          if opts.settled and opts.settled() then
            return
          end
          -- The popup opens at the cursor and may take the focus: not over the
          -- window gone to while the server was asked.
          if opts.left and opts.left(true) then
            return
          end

          -- build title as "path:line:col" (compact display_path plus numeric position)
          local title = footer or ""
          if first_fname and first_lnum and first_col then
            title = string.format(
              "%s:%d:%d",
              footer or helper.shorten_display_path(first_fname),
              first_lnum,
              first_col
            )
          end

          -- One popup at a time: `state` tracks a single window, and a second
          -- one opened over it can never be closed again by the toggle.
          state.close()

          local buf, win = open_floating_preview(lines, {
            title = title,
            focus = (mode == "n"),
          })
          if buf and first_fname and not first_far then
            -- simple extension->filetype hints for common languages (improves highlight chance)
            local ext = first_fname:match("%.([^.]+)$")
            if ext then
              local map = {
                ts = "typescript",
                tsx = "typescriptreact",
                js = "javascript",
                jsx = "javascriptreact",
                lua = "lua",
                py = "python",
                rs = "rust",
                go = "go",
                java = "java",
                cpp = "cpp",
                c = "c",
                h = "c",
                hpp = "cpp",
                sh = "sh",
                zsh = "sh",
                fish = "fish",
                php = "php",
              }
              local ft = map[ext]
              if ft then
                -- Setting the option fires FileType for the popup's buffer.
                -- `:doautocmd` would fire it for the current one: the user's.
                pcall(function()
                  api.nvim_set_option_value("filetype", ft, { buf = buf })
                end)
              end
            end
          end

          state.set(buf, win)
          if mode == "n" and win and api.nvim_win_is_valid(win) then
            api.nvim_set_current_win(win)
          end
          if callback and buf and win then
            callback(buf, win)
          end
        end)
        return
      end
      -- nothing found for this provider — try next one
      next_provider()
    end

    -- protect request call
    pcall(function()
      if method == "textDocument/references" then
        local rparams = vim.deepcopy(params)
        rparams.context = rparams.context or {}
        rparams.context.includeDeclaration = true
        pcall(client.request, client, method, rparams, handler, from)
      else
        pcall(client.request, client, method, params, handler, from)
      end
    end)
  end

  next_provider()
end

--- Public API: try a set of providers across clients.
--- Tries each client in order; for each client it tries providers sequentially until a result.
--- @param clients table[] list of LSP client objects
--- @param params table request params (position params)
--- @param opts table|nil
function M.try_providers(clients, params, opts)
  opts = opts or {}
  local providers = opts.providers or DEFAULT_PROVIDERS
  local callback = opts.callback
  local mode = opts.mode

  if not clients or vim.tbl_isempty(clients) then
    schedule(function()
      notify.info("[signature_help] fallback: no clients available")
    end)
    return
  end

  local bufnr = api.nvim_get_current_buf()
  local asked_win = api.nvim_get_current_win()

  local told = false
  --- Is the cursor in another window or buffer than the one it was asked in?
  --- `found` says so once, for a popup asked for by key: the one that follows
  --- typing goes without a word, as the signature itself does.
  ---@param found? boolean
  ---@return boolean
  local function left(found)
    if api.nvim_get_current_win() == asked_win and api.nvim_get_current_buf() == bufnr then
      return false
    end
    if found and mode == "n" and not told then
      told = true
      notify.info("[signature_help] fallback: found, not shown since you moved on")
    end
    return true
  end

  -- iterate clients one by one; try providers on each until one produces output
  local ci = 1

  --- One answer reaches the caller, however many clients are still in flight.
  ---@type boolean
  local answered = false

  local function next_client()
    -- A client given up on has answered after all: no one else is needed.
    if answered or left() then
      return
    end
    local client = clients[ci]
    ci = ci + 1
    if not client then
      schedule(function()
        notify.info("[signature_help] fallback: no provider returned results")
      end)
      return
    end

    -- timeout guard per client
    local timer = vim.uv.new_timer()
    if not timer then
      notify.warn("timer is nil")
      return
    end
    local timeout_ms = 800

    --- Give the handle back. A one-shot uv timer that has *fired* is still an
    --- open handle, and only the answer path used to close one -- so every
    --- client that timed out leaked its guard for the rest of the session.
    --- Measured: three runs over three silent clients left nine timers behind.
    --- This path is reached from insert-mode cursor movement, so it
    --- accumulates at typing speed against a server without these providers.
    local function release()
      if timer and not timer:is_closing() then
        pcall(function()
          timer:stop()
          timer:close()
        end)
      end
    end

    timer:start(
      timeout_ms,
      0,
      vim.schedule_wrap(function()
        release()
        next_client()
      end)
    )

    -- wrapped callback to cancel timer when preview shown
    local wrapped_cb = function(buf, win)
      release()
      -- At most one answer reaches the caller. The guard above advances to the
      -- next client after 800ms, and the one it gave up on can still answer
      -- afterwards -- measured, that called the caller back a second time and
      -- put a second floating preview on top of the first.
      if answered then
        return
      end
      answered = true
      if callback then
        callback(buf, win)
      end
    end

    try_client_providers(client, params, providers, {
      bufnr = bufnr,
      mode = mode,
      callback = wrapped_cb,
      settled = function()
        return answered
      end,
      left = left,
    })
  end

  next_client()
end

return M
