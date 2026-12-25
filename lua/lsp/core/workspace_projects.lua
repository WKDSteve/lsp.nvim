---@module 'lsp.core.workspace_projects'
---@brief Per-project overrides for workspace-wide diagnostics.
---@description
--- `lsp.core.workspace_diagnostics` has one global switch, but the question it
--- answers is not global: a 900-file Markdown vault and a 40-file plugin want
--- different answers in the same session, and the vault only grows. Raising
--- `max_files` is a postponement, not an answer. A project override says "for
--- anything under this folder, ignore the global switch".
---
--- An override does two things, because "workspace diagnostics" has two halves:
---
---   * **populate** -- what `lsp.core.workspace_diagnostics` does: `didOpen`
---     for every file of the workspace. Skipped for a project that is OFF,
---     *before* the walk starts, so the `max_files` warning cannot fire for it
---     either.
---   * **publish** -- what a server does on its own. marksman, measured on a
---     897-file vault, pushes diagnostics for every file it indexed whether or
---     not anyone sent it a `didOpen` -- ten warnings in ten files with one
---     buffer open, identical with and without the populate. Switching the
---     populate off alone therefore left the workspace-wide noise exactly where
---     it was. `hold_push` (called first thing by the `publishDiagnostics`
---     wrapper in `lsp.core.handlers`) holds back a push for a file nobody has
---     open, and `release` replays what was held when the project is switched
---     back on.
---
--- Files you have open are never held: this is about the ones you have not.
---
--- Overrides come from `attach.workspace_diagnostics_projects` at startup and
--- from `:Lsp workspace <action> <project>` at runtime. The runtime one wins
--- and is not persisted -- same contract as the global switch.
---
--- ## Two kinds of path, two kinds of normalization
---
--- A *project* string comes from a person or a config file and may say `~` or
--- `$REPOS_DIR/x`: it is expanded. A *file* path comes from a buffer name or a
--- URI and is taken literally: `vim.fs.normalize` expands `$VAR` in whatever it
--- is given, so a file that happens to live under a folder literally named
--- `$HOME` would otherwise be matched against the wrong project.
---
--- ## A project behind a link
---
--- A project may be named through a symlink or junction, while Neovim resolves
--- the folder of a buffer's name (and with it the workspace root). So a project
--- is resolved once, when it is set, seeded or typed (`learn`), and both
--- spellings are kept. Everything that takes a *file* -- `contains`,
--- `state_of`, `hold_push`, `release_buffer` -- only compares strings: it runs
--- per pushed diagnostic and must not touch the disk. The price: a link that is
--- pointed elsewhere counts once the project is set again.
---
---@see lsp.core.workspace_diagnostics
---@see lsp.core.handlers

local M = {}

local IS_WIN = vim.fn.has("win32") == 1

--- How many held pushes a replay delivers per event-loop tick. A vault of 900
--- files replayed in one go is one long stall; the first chunk is synchronous
--- (so a small project is fully replayed when the call returns), the rest
--- follows on `vim.schedule`.
---@type integer
M.REPLAY_CHUNK = 100

---@class LspNvim.WorkspaceProjects.Override
---@field path string # Normalized project folder as it was named, original casing.
---@field enabled boolean

---@class LspNvim.WorkspaceProjects.Held
---@field err any
---@field result table
---@field ctx table
---@field conf table|nil
---@field file string # The file as the server spelled it, normalized and folded.

--- Overrides keyed by the case-folded path (see `fold`). A project behind a
--- link is in here under both spellings, with one and the same override.
---@type table<string, LspNvim.WorkspaceProjects.Override>
local overrides = {}
--- The projects named through a link: spelling -> resolved folder, both folded.
---@type table<string, string>
local links = {}
--- What the folders of files lead to, looked up once each: Windows leaves the
--- link a file was opened through in its name, whether or not a project is named
--- by that link. Asked only while there are overrides, and forgotten when a
--- project is named.
---@type table<string, string>
local folders = {}
---@type boolean
local seeded = false

--- Pushes held back for a project that is OFF: `file key -> client id -> push`,
--- newest per (client, file). Keyed by file first so that a new push can drop
--- the entries of clients that are gone (a restarted server gets a new id and
--- would otherwise leave its old ones behind for the session).
---
--- The file key is the normalized, case-folded path (`M.key`) with a known link
--- resolved (`place`), not the URI the server sent: a server and Neovim spell one file differently -- measured on
--- Windows, `file:///E:/x` from a server against `file:///e:/x` from
--- Neovim -- and `release_buffer` has a buffer, not a URI, to
--- look the push up by.
---@type table<string, table<integer, LspNvim.WorkspaceProjects.Held>>
local held = {}

---@internal
--- Unify separators and drop a trailing slash. `expand` also expands `~` and
--- `$VAR` -- only ever for a string a person or a config file wrote. A root of
--- lib.nvim's named-roots registry (`$REPOS_DIR`, `${NVIM_CONFIG_DIR}`, a root
--- another plugin registered) is expanded by the registry first, so it needs no
--- real environment variable; any other variable is left to `vim.fs.normalize`.
---@param path string
---@param expand? boolean
---@return string
local function norm(path, expand)
  if expand == true then
    path = require("lib.nvim.fs.roots").expand(path)
  end
  local p = vim.fs.normalize(path, { expand_env = expand == true })
  if #p > 1 and p:sub(-1) == "/" and not p:match("^%a:/$") then
    p = p:sub(1, -2)
  end
  return p
end

---@internal
--- The `$REPOS_DIR` root of the named-roots registry (nil when it has no usable
--- value on this machine), the folder a bare project name is looked up under.
---@return string|nil
local function repos_dir()
  local _, root = require("lib.nvim.fs.roots").match("$REPOS_DIR")
  return root
end

---@internal
--- Windows paths compare case-insensitively.
---@param path string
---@return string
local function fold(path)
  return IS_WIN and path:lower() or path
end

---@internal
--- Whether `path` is `dir` or lies below it. Both must already be folded. A
--- `dir` that ends in a slash (`/`, `C:/`) is a root: everything is below it.
---@param path string
---@param dir string
---@return boolean
local function within(path, dir)
  if path == dir then
    return true
  end
  local prefix = dir:sub(-1) == "/" and dir or dir .. "/"
  return path:sub(1, #prefix) == prefix
end

---@internal
--- Resolve the project `p`, a name a person or a config file gave, and remember
--- where it leads. A project on another computer is not looked at.
---@param p string # Normalized, not folded.
---@return string key # `p` folded.
---@return string real # The resolved folder, folded; `key` when there is no link.
local function learn(p)
  local key = fold(p)
  local real = key
  if p:sub(1, 2) ~= "//" then
    real = fold(norm(require("lib.nvim.fs.normkey")(p)))
  end
  links[key] = real ~= key and real or nil
  folders = {}
  return key, real
end

---@internal
--- The file `folded` as it lies on disk: the link of a known project resolved,
--- then every other link in its folder. The disk is asked once per folder, for a
--- file on this computer only, and never for the file itself.
---@param folded string
---@return string
local function place(folded)
  local best ---@type string|nil
  for link in pairs(links) do
    if within(folded, link) and (best == nil or #link > #best) then
      best = link
    end
  end
  if best ~= nil then
    local rest = folded:sub(#best + 1)
    folded = rest == "" and links[best] or (links[best]:gsub("/$", "") .. rest)
  end
  return fold(require("lib.nvim.fs.entry_key")(folded, folders))
end

--- The folder `path` with every link resolved, itself included. For a folder
--- that is asked about like a file (`effective`, `contains`), where the last
--- part stays as it is. On another computer it is not looked at.
---@param path string
---@return string
function M.folder(path)
  local p = norm(path)
  return p:sub(1, 2) == "//" and p or norm(require("lib.nvim.fs.normkey")(p))
end

--- Whether `path` is `dir` or lies below it, ignoring separator style and, on
--- Windows, case. A project that is a link counts under both spellings, once it
--- went through `resolve`, `set` or `seed`, and so does a file that is named
--- through a link. Neither is expanded: `dir` is a project as `resolve` or `list`
--- returned it, `path` is a file (a folder: see `M.folder`).
---@param dir string
---@param path string
---@return boolean
function M.contains(dir, path)
  local file, project = fold(norm(path)), fold(norm(dir))
  return within(file, project) or within(place(file), links[project] or project)
end

--- A key two spellings of one file agree on: separators unified, `.`/`..`
--- resolved, no trailing slash, case-folded on Windows. `$VAR` is not expanded
--- (`path` is a file, not something a person typed); a leading `~` still is,
--- because `vim.fs.normalize` does that regardless, and an absolute buffer name
--- or URI never starts with one. For comparing a file to another file --
--- `M.contains` is the comparison against a project.
---
--- `lib.nvim.fs.normkey` was checked first and is not used, for two reasons.
--- By default it resolves through `uv.fs_realpath`: a syscall per call, and this
--- runs once per pushed diagnostic. Only the projects are resolved, once each
--- (`learn`), and in `place` the folders of files, once each; here a junction in
--- a file's path stays as it is.
--- With `realpath = false` it does no work of the
--- kind this needs: it does not fold the case of the path (Windows compares it
--- case-insensitively) and does not resolve `..`.
---@param path string
---@return string
function M.key(path)
  return fold(norm(path))
end

---@internal
--- Whether a normalized path is absolute *on this platform*. `/vault` is a place
--- on POSIX; on Windows it is relative to the current drive and never equals the
--- `E:/...` a buffer name carries, so an override for it would match no file.
---@param p string
---@return boolean
local function is_absolute(p)
  if IS_WIN then
    return p:match("^%a:/") ~= nil or p:match("^//") ~= nil
  end
  return p:sub(1, 1) == "/"
end

---@internal
---@return boolean
local function has_closed()
  for _, o in pairs(overrides) do
    if not o.enabled then
      return true
    end
  end
  return false
end

-- --------------------------------------------------------------------------
-- State
-- --------------------------------------------------------------------------

---@internal
---@param o LspNvim.WorkspaceProjects.Override
---@return nil
local function forget(o)
  for key, other in pairs(overrides) do
    if other == o then
      overrides[key] = nil
    end
  end
end

---@internal
--- Store the override of `p` under both spellings. One project has one override,
--- whichever way it is named; the last one counts.
---@param p string # Normalized, absolute.
---@param enabled boolean
---@param key string # Both from `learn`.
---@param real string
---@return nil
local function store(p, enabled, key, real)
  local before = overrides[key]
  if before ~= nil and overrides[real] ~= before then
    forget(before) -- the link leads to another folder than it did
  end
  local o = overrides[real] or {}
  o.path, o.enabled = p, enabled
  overrides[key], overrides[real] = o, o
end

--- Seed the overrides from config. Once, like `workspace_diagnostics.seed`: a
--- runtime change must not be clobbered by a later re-entry into setup.
---
--- Entries whose path is not absolute once expanded -- a `$VAR` that is not set
--- on this machine, or a relative path -- are skipped and handed back, sorted,
--- for the caller to report. They would sit in the store and match no file,
--- silently: the override meant to keep a project quiet, doing nothing. This
--- module does not notify itself; that is the caller's layer.
---@param map table<string, boolean>|nil
---@return string[] ignored # The keys as written; empty on every call after the first.
function M.seed(map)
  local ignored = {}
  if seeded then
    return ignored
  end
  seeded = true
  local entries = {} ---@type { path: string, enabled: boolean, key: string, real: string }[]
  for path, enabled in pairs(type(map) == "table" and map or {}) do
    if type(path) == "string" and path ~= "" and type(enabled) == "boolean" then
      local p = norm(path, true)
      if is_absolute(p) then
        local key, real = learn(p)
        entries[#entries + 1] = { path = p, enabled = enabled, key = key, real = real }
      else
        ignored[#ignored + 1] = path
      end
    end
  end
  -- A folder that is named twice, once through a link: its own name counts.
  table.sort(entries, function(a, b)
    local a_linked, b_linked = a.key ~= a.real, b.key ~= b.real
    if a_linked ~= b_linked then
      return a_linked
    end
    return a.path < b.path
  end)
  for _, entry in ipairs(entries) do
    store(entry.path, entry.enabled, entry.key, entry.real)
  end
  table.sort(ignored)
  return ignored
end

---@internal
--- The most specific override that covers `folded` as it is spelled.
---@param folded string
---@return LspNvim.WorkspaceProjects.Override|nil
local function governing(folded)
  local best ---@type string|nil
  for key in pairs(overrides) do
    if within(folded, key) and (best == nil or #key > #best) then
      best = key
    end
  end
  return best and overrides[best] or nil
end

---@internal
--- `state_of` for a path that is already normalized and folded.
---@param folded string
---@return boolean|nil enabled
---@return string|nil project
local function state_of_folded(folded)
  local o = governing(folded) or governing(place(folded))
  if o == nil then
    return nil, nil
  end
  return o.enabled, o.path
end

--- The override that governs the file or folder `path`: the most specific
--- project folder that contains it. A folder: see `M.folder`.
---@param path string
---@return boolean|nil enabled # nil when no override covers it.
---@return string|nil project # The governing project folder.
function M.state_of(path)
  if next(overrides) == nil or type(path) ~= "string" or path == "" then
    return nil, nil
  end
  return state_of_folded(fold(norm(path)))
end

--- Whether workspace diagnostics apply to `path`: the override if there is
--- one, the global switch otherwise.
---@param path string
---@param global boolean # The global switch.
---@return boolean enabled
---@return "project"|"global" source
function M.effective(path, global)
  local enabled = M.state_of(path)
  if enabled ~= nil then
    return enabled, "project"
  end
  return global, "global"
end

--- Whether any override turns a project ON. With the global switch off this is
--- the only way an attach could still populate something.
---@return boolean
function M.any_enabled()
  for _, o in pairs(overrides) do
    if o.enabled then
      return true
    end
  end
  return false
end

--- All overrides, sorted by path.
---@return LspNvim.WorkspaceProjects.Override[]
function M.list()
  local out, seen = {}, {}
  for _, o in pairs(overrides) do
    if not seen[o] then
      seen[o] = true
      out[#out + 1] = { path = o.path, enabled = o.enabled }
    end
  end
  table.sort(out, function(a, b)
    return a.path < b.path
  end)
  return out
end

--- Turn a user-typed project into an absolute folder.
---
--- Accepts `.` (the project root of the cwd: the nearest `.git` ancestor, else
--- the cwd itself), a bare name (a folder under `$REPOS_DIR`, else one under the
--- cwd), or any path with `~` and `$VAR` expanded. Refuses anything that is not
--- an existing directory, so a typo cannot silently create an override that
--- matches nothing. The result is always absolute: a relative key would never
--- equal a buffer's absolute name and the override would do nothing.
---@param arg string|nil
---@return string|nil path
---@return string|nil err
function M.resolve(arg)
  if type(arg) ~= "string" or arg == "" then
    return nil, "no project given"
  end

  local candidate ---@type string|nil
  if arg == "." then
    local cwd = vim.uv.cwd() or vim.fn.getcwd()
    candidate = require("lsp.core.real_dir").holder(cwd, { ".git" }) or cwd
  else
    local expanded = norm(arg, true)
    local repos = repos_dir()
    if not expanded:find("/", 1, true) and repos then
      local under = repos .. "/" .. expanded
      if vim.fn.isdirectory(under) == 1 then
        candidate = under
      end
    end
    candidate = candidate or expanded
  end

  if vim.fn.isdirectory(candidate) ~= 1 then
    return nil, ("not a directory: %s"):format(candidate)
  end
  local path = norm(vim.fn.fnamemodify(candidate, ":p"))
  learn(path)
  return path, nil
end

--- The folders `resolve` would accept by bare name: the directories directly
--- under `$REPOS_DIR` (a symlink or junction to one counts), dot-directories
--- excluded.
---@return string[]
function M.repo_names()
  local base = repos_dir()
  if not base then
    return {}
  end
  local names = {}
  for name, kind in require("lsp.core.real_dir").entries(base) do
    if name:sub(1, 1) ~= "." then
      if
        kind == "directory" or (kind == "link" and vim.fn.isdirectory(base .. "/" .. name) == 1)
      then
        names[#names + 1] = name
      end
    end
  end
  table.sort(names)
  return names
end

---@param project string
---@param value boolean
---@return nil
function M.set(project, value)
  local p = norm(project, true)
  store(p, value and true or false, learn(p))
  -- Every file under `p` is governed by this override or a more specific one,
  -- so the global switch cannot matter for what is released or purged here.
  if value then
    M.release(p, true)
  else
    M.purge(p, true)
  end
end

--- Drop a project's override, so the global switch governs it again.
---
--- Both directions run: what is now allowed is replayed, what is now gated (by
--- a broader override, or by the global switch being off) is cleared.
---@param project string
---@param global boolean # The global switch.
---@return boolean removed
function M.clear(project, global)
  local p = norm(project, true)
  local key = fold(p)
  local o = overrides[key] or overrides[links[key] or key]
  if o == nil then
    return false
  end
  forget(o)
  M.release(p, global)
  M.purge(p, global)
  return true
end

-- --------------------------------------------------------------------------
-- Publish gate
-- --------------------------------------------------------------------------

---@internal
--- Whether a loaded buffer holds the file `folded` (from `place`).
--- Compared by name rather than resolved through `lsp.core.uri.to_bufnr`, which
--- would *create* the buffer.
---@param folded string
---@return boolean
local function buffer_loaded(folded)
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(bufnr) then
      local name = vim.api.nvim_buf_get_name(bufnr)
      if name ~= "" and place(fold(norm(name))) == folded then
        return true
      end
    end
  end
  return false
end

--- Called by the `publishDiagnostics` wrapper before anything else. Holds a
--- push back when its file belongs to a project that is OFF and nobody has the
--- file open.
---
--- An empty push always passes: it only ever clears, and holding it would
--- leave stale diagnostics on a buffer that was unloaded since.
---@param err any
---@param result table|nil
---@param ctx table|nil
---@param conf table|nil
---@return boolean held # true: the caller must not forward this push.
function M.hold_push(err, result, ctx, conf)
  if not has_closed() then
    return false
  end
  if type(result) ~= "table" or type(result.uri) ~= "string" or type(ctx) ~= "table" then
    return false
  end
  -- The store is keyed by client id: a push without one cannot be held (and a
  -- nil key would raise), so it passes.
  if type(ctx.client_id) ~= "number" then
    return false
  end
  if type(result.diagnostics) ~= "table" or #result.diagnostics == 0 then
    return false
  end

  local ok, fname = pcall(require("lsp.core.uri").to_fname, result.uri)
  if not ok or type(fname) ~= "string" then
    return false
  end
  local folded = fold(norm(fname))
  if state_of_folded(folded) ~= false then
    return false
  end
  local key = place(folded)
  if buffer_loaded(key) then
    return false
  end

  local by_client = held[key]
  if by_client == nil then
    by_client = {}
    held[key] = by_client
  end
  -- A server that was restarted has a new id; its old push for this file can
  -- never be replayed (`replay` needs the client) and would sit here forever.
  for id in pairs(by_client) do
    if id ~= ctx.client_id and vim.lsp.get_client_by_id(id) == nil then
      by_client[id] = nil
    end
  end
  by_client[ctx.client_id] = { err = err, result = result, ctx = ctx, conf = conf, file = folded }
  return true
end

---@internal
---@param p LspNvim.WorkspaceProjects.Held
---@return nil
local function replay(p)
  if vim.lsp.get_client_by_id(p.ctx.client_id) == nil then
    return
  end
  local handler = vim.lsp.handlers["textDocument/publishDiagnostics"]
  if type(handler) == "function" then
    -- Through the wrapper on purpose: if the file has been gated again since,
    -- `hold_push` simply holds it again.
    pcall(handler, p.err, p.result, p.ctx, p.conf)
  end
end

---@internal
--- Deliver `batch` in chunks: `M.REPLAY_CHUNK` now, the rest a tick at a time.
---@param batch LspNvim.WorkspaceProjects.Held[]
---@param from integer
---@return nil
local function replay_chunked(batch, from)
  local last = math.min(from + M.REPLAY_CHUNK - 1, #batch)
  for i = from, last do
    replay(batch[i])
  end
  if last < #batch then
    vim.schedule(function()
      replay_chunked(batch, last + 1)
    end)
  end
end

--- Deliver what was held for `project`, for every file that is now allowed.
---@param project string
---@param global boolean # The global switch.
---@return integer count # Pushes handed over (the rest of a large batch follows).
function M.release(project, global)
  ---@type LspNvim.WorkspaceProjects.Held[]
  local batch = {}
  for key, by_client in pairs(held) do
    for id, p in pairs(by_client) do
      if M.contains(project, p.file) then
        local allowed = state_of_folded(p.file)
        if allowed == nil then
          allowed = global
        end
        if allowed then
          batch[#batch + 1] = p
          by_client[id] = nil
        end
      end
    end
    if next(by_client) == nil then
      held[key] = nil
    end
  end
  replay_chunked(batch, 1)
  return #batch
end

--- Deliver the held push for a buffer that has just been opened, so a file
--- opened inside a gated project shows its diagnostics without waiting for the
--- server's next push.
---@param client vim.lsp.Client
---@param bufnr integer
---@return nil
function M.release_buffer(client, bufnr)
  if next(held) == nil or not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  local name = vim.api.nvim_buf_get_name(bufnr)
  if name == "" then
    return
  end
  local folded = fold(norm(name))
  local key = place(folded)
  if held[key] == nil then
    key = folded -- held before the link was known
  end
  local by_client = held[key]
  local p = by_client and by_client[client.id]
  if p then
    by_client[client.id] = nil
    if next(by_client) == nil then
      held[key] = nil
    end
    replay(p)
  end
end

--- Clear the diagnostics already showing for `project`'s files that have no
--- loaded buffer and are now gated -- the leftovers of a workspace scan, which
--- is what switching a project OFF is meant to get rid of. Open files keep
--- theirs, and so does a more specific project that is still ON.
---@param project string
---@param global boolean # The global switch.
---@return integer count # Buffers cleared.
function M.purge(project, global)
  local count = 0
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if not vim.api.nvim_buf_is_loaded(bufnr) then
      local name = vim.api.nvim_buf_get_name(bufnr)
      if
        name ~= ""
        and M.contains(project, name)
        and not M.effective(name, global)
        and #vim.diagnostic.get(bufnr) > 0
      then
        vim.diagnostic.reset(nil, bufnr)
        count = count + 1
      end
    end
  end
  return count
end

--- Number of pushes currently held. For status and tests.
---@return integer
function M.held_count()
  local n = 0
  for _, by_client in pairs(held) do
    for _ in pairs(by_client) do
      n = n + 1
    end
  end
  return n
end

return M
