---@module 'lsp.tools.ts_type_lookup.cmds'
--- Utilities and usercommands to lookup TypeScript type definitions by symbol string.
--- Commands accept an optional argument; when omitted the current word (`<cword>`) is used.
local notify = require("lib.nvim.notify").create("[lsp.tools.ts_type_lookup.cmds]")
local usercmd = require("lib.nvim.bindings.usercmd")
local viewer = require("ui.kit.viewer")

local api = vim.api
local lsp = vim.lsp
local fn = vim.fn
local M = {}

--- Helper: get workspace root via active LSP client or fallback to cwd
---@return string
local function get_root()
  local bufnr = api.nvim_get_current_buf()
  local clients = lsp.get_clients({ bufnr = bufnr })
  for _, c in ipairs(clients) do
    local cfg = c.config
    if cfg then
      if cfg.root_dir and type(cfg.root_dir) == "string" then
        return cfg.root_dir
      end
      if cfg.workspace_folders and cfg.workspace_folders[1] and cfg.workspace_folders[1].uri then
        return require("lsp.core.uri").to_fname(cfg.workspace_folders[1].uri)
      end
    end
  end
  return fn.getcwd()
end

--- Where a lookup was asked for: the window and buffer a result opens at, and the project it is about.
---@class LspTsTypeLookup.Place
---@field win integer
---@field buf integer
---@field mode string
---@field root string

---@return LspTsTypeLookup.Place
local function place()
  return {
    win = api.nvim_get_current_win(),
    buf = api.nvim_get_current_buf(),
    mode = api.nvim_get_mode().mode:sub(1, 1),
    root = get_root(),
  }
end

--- Is the user still where the lookup was asked for?
---@param from LspTsTypeLookup.Place
---@return boolean
local function still_here(from)
  local now = place()
  return now.win == from.win and now.buf == from.buf and (now.mode == from.mode or now.mode == "n")
end

--- Did the user go on to something else? Says where the result is if so: a
--- float must not pull the focus away from it.
---@param from LspTsTypeLookup.Place
---@param symbol string
---@param path string
---@param lnum number
---@return boolean
local function moved_on(from, symbol, path, lnum)
  if still_here(from) then
    return false
  end
  notify.info(("'%s' found, not opened since you moved on: %s:%d"):format(symbol, path, lnum))
  return true
end

--- Request LSP workspace/symbol for given query.
---
--- `cb` is called exactly once, with every answering client's results merged.
---
--- It used to go through `lsp.buf_request`, whose handler runs **once per
--- client** -- and both callers treat their callback as the single answer.
--- On a TypeScript buffer that is the normal case, not an edge one: `ts_ls`
--- and `eslint` both attach. Measured with two clients where the first
--- answered empty and the second had the symbol: the callback fired twice, so
--- `go_to_type_definition_for` ran its node_modules fallback *and* opened a
--- split, and `peek_type_definition_for` opened two floating previews. The
--- fallback is a blocking `rg` over the whole `node_modules` tree, so the
--- spurious one is not free.
---
--- The other half `buf_request` got wrong is silence: with no client
--- supporting the method it never calls the handler at all, so
--- `peek_type_definition_for` -- which has no client guard of its own --
--- simply did nothing, with no message and no fallback.
---@param bufnr number
---@param query string
---@param cb fun(results: table[]|nil, err: any)
local function workspace_symbol(bufnr, query, cb)
  local params = { query = query }

  ---@type vim.lsp.Client[]
  local clients = {}
  for _, client in ipairs(lsp.get_clients({ bufnr = bufnr })) do
    if client.supports_method and client:supports_method("workspace/symbol") then
      clients[#clients + 1] = client
    end
  end
  if #clients == 0 then
    cb(nil, "no attached client answers workspace/symbol")
    return
  end

  local pending = #clients
  ---@type table[]
  local merged = {}
  local first_err = nil
  local settled = false

  --- Answer once, when every client that was asked has replied.
  local function settle()
    if settled then
      return
    end
    settled = true
    if #merged > 0 then
      cb(merged, nil)
    else
      cb(nil, first_err or "no results")
    end
  end

  for _, client in ipairs(clients) do
    -- A client may answer synchronously; the flag keeps the refusal branch
    -- from counting it a second time and settling while a request is still
    -- out -- the same shape `core/lightbulb.lua` documents.
    local answered = false
    local ok, id = client:request("workspace/symbol", params, function(err, result)
      answered = true
      if err ~= nil and first_err == nil then
        first_err = err
      end
      for _, item in ipairs(result or {}) do
        merged[#merged + 1] = item
      end
      pending = pending - 1
      if pending <= 0 then
        settle()
      end
    end, bufnr)

    if not (ok and id) and not answered then
      -- Refused outright: nothing will ever call the handler for it.
      pending = pending - 1
      if pending <= 0 then
        settle()
      end
    end
  end
end

--- Normalize Location or LocationLink -> fname, srow, scol, erow, ecol
---@param item table
---@return string|nil, number, number, number, number
local function loc_to_path_range(item)
  local uri = item.uri
    or item.targetUri
    or (item.location and (item.location.uri or item.location.targetUri))
  local range = item.range
    or item.targetSelectionRange
    or item.targetRange
    or (item.location and item.location.range)
  local fname = uri and require("lsp.core.uri").to_fname(uri) or nil
  local srow = (range and range.start and range.start.line or 0) + 1
  local scol = (range and range.start and range.start.character or 0) + 1
  local erow = (range and range["end"] and range["end"].line or 0) + 1
  local ecol = (range and range["end"] and range["end"].character or 0) + 1
  return fname, srow, scol, erow, ecol
end

--- Open a file in vertical split at given line
---@param fname string
---@param line number
local function open_in_vsplit(fname, line)
  if not fname then
    return
  end
  -- As it is, without expansion: `fnameescape` does not keep Windows from expanding a `$NAME` in it.
  vim.cmd({ cmd = "vsplit", args = { fname }, magic = { file = false, bar = false } })
  if line and line > 0 then
    -- Move cursor to requested line after opening
    vim.cmd(tostring(line))
  end
end

--- Open a file at a line in a vertical split that leaves the focus where it is:
--- beside the window of `from` if that still shows its buffer, else at the edge of
--- the current tab page.
---@param fname string
---@param line number
---@param from LspTsTypeLookup.Place
---@return boolean ok
local function open_beside(fname, line, from)
  local side = vim.o.splitright and "right" or "left"
  local ok = pcall(function()
    local buf = fn.bufadd(fname)
    fn.bufload(buf)
    vim.bo[buf].buflisted = true
    local win
    if api.nvim_win_is_valid(from.win) and api.nvim_win_get_buf(from.win) == from.buf then
      -- raises when the window is too narrow to be split
      local fits, new = pcall(api.nvim_open_win, buf, false, { split = side, win = from.win })
      win = fits and new or nil
    end
    win = win or api.nvim_open_win(buf, false, { split = side, win = -1 })
    pcall(api.nvim_win_set_cursor, win, { math.max(1, line), 0 })
  end)
  return ok
end

--- Show what a lookup found in a vertical split. It takes the focus only from who
--- is still where the lookup was asked for.
---@param from LspTsTypeLookup.Place
---@param symbol string
---@param path string
---@param lnum number
local function show_result(from, symbol, path, lnum)
  if still_here(from) then
    open_in_vsplit(path, lnum)
    return
  end
  if open_beside(path, lnum, from) then
    notify.info(
      ("'%s' found, opened without the focus since you moved on: %s:%d"):format(symbol, path, lnum)
    )
  else
    notify.warn(("'%s' found, could not be opened: %s:%d"):format(symbol, path, lnum))
  end
end

--- Public: try to go to a type definition for `symbol` using workspace/symbol then open found location
---@param symbol string
function M.go_to_type_definition_for(symbol)
  symbol = symbol ~= nil and symbol ~= "" and symbol or fn.expand("<cword>")
  local from = place()
  local bufnr = from.buf
  local clients = lsp.get_clients({ bufnr = bufnr })
  if not clients or vim.tbl_isempty(clients) then
    notify.warn("No active LSP client")
    return
  end

  workspace_symbol(bufnr, symbol, function(results, _)
    if not results then
      -- fallback: search in node_modules
      require("lsp.tools.ts_type_lookup.cmds").find_in_node_modules(symbol, from)
      return
    end
    -- Prefer the first result with a location
    for _, r in ipairs(results) do
      local loc = r.location or r
      if loc then
        local fname, srow = loc_to_path_range(loc)
        if fname then
          show_result(from, symbol, fname, srow)
          return
        end
      end
    end
    -- fallback if nothing worked
    require("lsp.tools.ts_type_lookup.cmds").find_in_node_modules(symbol, from)
  end)
end

--- Public: peek type definition for symbol string (floating preview); default to <cword>
---@param symbol string|nil
function M.peek_type_definition_for(symbol)
  symbol = symbol ~= nil and symbol ~= "" and symbol or fn.expand("<cword>")
  local from = place()
  local bufnr = from.buf
  workspace_symbol(bufnr, symbol, function(results, _)
    if not results then
      notify.info("No workspace symbol found for: " .. symbol)
      require("lsp.tools.ts_type_lookup.cmds").find_in_node_modules(symbol, from)
      return
    end
    local r = results[1]
    local loc = r.location or r
    if not loc then
      notify.warn("No location in workspace symbol result")
      return
    end
    local fname, srow, _, erow = loc_to_path_range(loc)
    if not fname or moved_on(from, symbol, fname, srow) then
      return
    end
    local foreign = require("lsp.core.foreign")
    local host = foreign.refused(fname, bufnr)
    local lines = {}
    if host then
      lines = foreign.notice(fname, host, "o opens it in a split.")
    else
      local ok, content = pcall(fn.readfile, fname)
      if not ok or not content then
        notify.warn("Could not read " .. fname)
        return
      end
      local start_line = math.max(1, srow - 2)
      local end_line = math.min(#content, erow + 2)
      for i = start_line, end_line do
        table.insert(lines, content[i])
      end
    end
    local width = math.min(120, math.max(60, math.floor(vim.o.columns * 0.6)))
    local height = math.min(20, #lines)
    local surf = viewer.open({
      lines = lines,
      title = ("[peek] %s:%d — 'o' open in split, 'q' close"):format(
        host and foreign.text(fname) or fn.fnamemodify(fname, ":."),
        srow
      ),
      width = width,
      height = height,
    })
    if not surf then
      return
    end
    -- map 'o' in preview to open actual location in vsplit
    -- A function: in the text of a mapping, key notation in the path would be translated.
    vim.keymap.set("n", "o", function()
      M._open_loc_in_split(fname, srow)
    end, { buffer = surf.bufnr, nowait = true, silent = true })
  end)
end

--- Internal helper used by preview mapping
---@param fname string
---@param line number
function M._open_loc_in_split(fname, line)
  open_in_vsplit(fname, line)
end

--- How long `rg` may search `node_modules` before it is stopped.
local RG_TIMEOUT_MS = 30000

--- Number of the newest node_modules search: the answer of an older one is dropped.
local latest = 0
---@type vim.SystemObj|nil  The `rg` of that search while it runs.
local running = nil

--- The first match of `rg -n`, as file and line.
---@param first string
---@return string|nil path
---@return number|nil lnum
local function parse_match(first)
  -- `path:line:match`: the first `:<digits>:` ends the path. The match is a
  -- line of source and holds colons of its own (`export type A: B`), so
  -- counting the fields from the end takes the line number for a part of the
  -- path. A Windows drive (`C:`) is no field separator.
  local drive, tail = first:match("^(%a:)([/\\].*)$")
  local path, lnum = (tail or first):match("^(.-):(%d+):")
  if path and drive then
    path = drive .. path
  end
  return path, tonumber(lnum)
end

--- Report or open what a finished `rg` found.
---@param symbol string
---@param res vim.SystemCompleted
---@param from LspTsTypeLookup.Place  Where the lookup was asked for.
local function show_match(symbol, res, from)
  -- `timeout` of `vim.system` ends the run with 124
  if res.code == 124 then
    notify.error(
      ("ripgrep took longer than %d s searching for '%s' in node_modules and was stopped"):format(
        RG_TIMEOUT_MS / 1000,
        symbol
      )
    )
    return
  end
  local first = (res.stdout or ""):match("^[^\r\n]+")
  -- rg exits 1 for "no matches" and 2 for an actual failure (malformed
  -- args, unreadable path); collapsing both onto "No results" hides a real
  -- failure behind a message that reads like a successful, empty search.
  if res.code == 1 or (res.code == 0 and not first) then
    notify.info("No results for '" .. symbol .. "' in node_modules")
    return
  elseif res.code ~= 0 then
    notify.error(
      ("ripgrep failed (exit %d) searching for '%s' in node_modules: %s"):format(
        res.code,
        symbol,
        (vim.trim(res.stderr or ""):gsub("%s*[\r\n]+%s*", " "))
      )
    )
    return
  end

  local path, lnum = parse_match(first)
  if not path then
    notify.error("Could not parse rg result: " .. first)
    return
  end
  if not lnum then
    notify.error("Could not parse line number from rg result: " .. first)
    return
  end

  show_result(from, symbol, path, lnum)
end

--- Fallback: ripgrep in node_modules; opens first match in vsplit.
---
--- `rg` runs in the background. A newer search stops the running one and only
--- its own answer counts.
---@param symbol string|nil
---@param from? LspTsTypeLookup.Place  Where the lookup was asked for, when a server was asked before (default: here).
function M.find_in_node_modules(symbol, from)
  symbol = symbol or fn.expand("<cword>")
  from = from or place()
  local cwd = from.root
  local node_dir = cwd .. "/node_modules"
  if fn.isdirectory(node_dir) == 0 then
    notify.warn("No node_modules in project root: " .. cwd)
    return
  end
  -- On Windows its full path: the bare name would start an `rg` lying in the current folder.
  local rg = require("lsp.core.server_cmd").program("rg")
  if not rg then
    notify.warn("ripgrep (rg) not found; install rg or rely on LSP")
    return
  end

  latest = latest + 1
  local ticket = latest
  if running then
    pcall(running.kill, running, "sigterm")
    running = nil
  end

  -- `-F`: match `symbol` literally. Without it a symbol containing regex
  -- metacharacters (e.g. "Foo.Bar") is reinterpreted as a pattern rather
  -- than matched verbatim.
  local cmd = { rg, "--no-ignore", "-n", "--hidden", "-S", "-F", symbol, node_dir }
  local ok, job = pcall(vim.system, cmd, { text = true, timeout = RG_TIMEOUT_MS }, function(res)
    vim.schedule(function()
      if ticket ~= latest then
        return
      end
      running = nil
      show_match(symbol, res, from)
    end)
  end)
  if not ok then
    notify.error("ripgrep could not be started: " .. tostring(job))
    return
  end
  running = job
end

--- Setup convenience usercommands with optional argument (default: <cword>)
function M.attach()
  usercmd.create(
    "TypeDefGoTo",
    function(opts)
      local sym = opts.args ~= "" and opts.args or fn.expand("<cword>")
      M.go_to_type_definition_for(sym)
    end,
    { nargs = "?", desc = "Go to type definition for symbol string (vsplit). Defaults to <cword>." }
  )

  usercmd.create("TypeDefPeek", function(opts)
    local sym = opts.args ~= "" and opts.args or fn.expand("<cword>")
    M.peek_type_definition_for(sym)
  end, {
    nargs = "?",
    desc = "Peek type definition for symbol string (floating). Defaults to <cword>.",
  })

  usercmd.create("TypeDefFindInNodeModules", function(opts)
    local sym = opts.args ~= "" and opts.args or fn.expand("<cword>")
    M.find_in_node_modules(sym)
  end, { nargs = "?", desc = "Search symbol in node_modules (rg fallback). Defaults to <cword>." })
end

return M
