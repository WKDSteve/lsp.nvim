---@module 'lsp.completion.usage'
---@brief Persistent per-label use counts, shared by the hand-written sources.
---@description
--- Both completion engines rank a better textual match above a worse one, and
--- both remember what was picked *this session*. Neither remembers across
--- restarts. This closes that gap: a small on-disk counter per label, turned
--- into a `sortText` rank.
---
--- `sortText` is the right lever precisely because it is weak. In nvim-cmp it
--- sits behind `compare.offset/exact/score/recently_used`, in blink behind
--- `score` (default `fuzzy.sorts = { "score", "sort_text" }`). So a frequently
--- picked label only ever wins a tie between equally good textual matches --
--- it never drags a bad match to the top. Boosting the score itself would.
---
--- Only the labels that carry a count get a rank; everything else is stamped
--- from its own label (see `sort_text_unranked`). That split is what keeps a
--- pick cheap: re-ranking after an accepted word touches the few dozen counted
--- labels rather than re-sorting and rebuilding all ~25000 dictionary items,
--- which measured 31 ms *per accepted word* when it did.
---
--- Namespaced because two sources share the file and their label spaces
--- overlap: a Markdown word and a plugin name can be spelled the same without
--- meaning the same, and merging their counts would let writing prose reorder
--- your plugin names.
---
---@see lsp.completion.register
---@see lsp.completion.personal_names
---@see lsp.languages.documentation.markdown_words

local json = require("lib.nvim.fs.json")

local M = {}

---@type string
local STATE_FILE = vim.fs.joinpath(vim.fn.stdpath("state"), "lsp_completion_usage.json")

--- The file `personal_names` wrote before the counter was shared. Read once and
--- folded in, so an existing history survives the move rather than silently
--- resetting to zero -- these counts are the user's, accumulated over months.
---@type string
local LEGACY_FILE = vim.fs.joinpath(vim.fn.stdpath("state"), "personal_names_usage.json")

---@type table<string, table<string, integer>>|nil # namespace -> label -> count
local counts = nil

---@internal
---@param raw string
---@return boolean
local function is_counts(raw)
  local decoded = require("lib.nvim.json").decode((raw:gsub("^\239\187\191", "")))
  return type(decoded) == "table"
end

---@internal
--- Whether `path` may be written again: `lib.nvim.fs.may_replace`, which first copies a file that does not decode
--- beside itself and says no whenever there is doubt. A lib.nvim without it copies nothing, so only a missing, empty
--- or decodable file may be written then; anything else stays as it is.
---@param path string
---@param decodes fun(raw: string): boolean  whether these bytes are a file of this kind
---@return boolean safe
---@return string|nil backup  # set when the file was broken: the file that now holds its bytes
---@return string|nil err  # set when it may not be written
local function may_replace(path, decodes)
  local found, may_replace_lib = pcall(require, "lib.nvim.fs.may_replace")
  if found then
    return may_replace_lib(path, decodes)
  end
  local uv = vim.uv or vim.loop
  local stat, stat_err, code = uv.fs_stat(path)
  if not stat then
    -- a link that leads nowhere answers ENOENT too
    local link, _, link_code = uv.fs_lstat(path)
    if code == "ENOENT" and not link and link_code == "ENOENT" then
      return true
    end
    return false, nil, tostring(stat_err)
  end
  if stat.type ~= "file" then
    return false, nil, "not a file: " .. path
  end
  local fh, open_err = io.open(path, "rb")
  if not fh then
    return false, nil, tostring(open_err)
  end
  local raw, read_err = fh:read("*a")
  fh:close()
  if not raw then
    return false, nil, tostring(read_err)
  end
  if #raw < stat.size then
    return false, nil, ("short read: %d of %d bytes of %s"):format(#raw, stat.size, path)
  end
  if raw == "" then
    return true
  end
  local ran, decoded = pcall(decodes, raw)
  if not ran then
    return false, nil, "decodes failed: " .. tostring(decoded)
  end
  if decoded == true then
    return true
  end
  return false, nil, "lib.nvim.fs.may_replace is missing, update lib.nvim"
end

---@type table<string, true> # copies of broken state files the user was told about
local told = {}

---@internal
--- `may_replace` for `STATE_FILE`, saying once where the bytes of a broken one went.
---@return boolean safe
---@return string|nil err
local function keep_state()
  local safe, backup, err = may_replace(STATE_FILE, is_counts)
  local message
  if backup then
    message = "usage counts are corrupt, original kept at " .. backup
  elseif not safe then
    message = "usage counts are not saved, " .. STATE_FILE .. " stays as it is: " .. tostring(err)
  end
  if message and not told[message] then
    told[message] = true
    require("lib.nvim.notify").create("[lsp.completion]").warn(message)
  end
  return safe, err
end

---@internal
--- Whether `json.read` failed on a file that is there (locked, no permission): neither missing nor damaged.
---@param read_err string|nil
---@return boolean
local function unread(read_err)
  if not tostring(read_err):find("^read failed") then
    return false
  end
  local stat, _, code = (vim.uv or vim.loop).fs_stat(STATE_FILE)
  return stat ~= nil or code ~= "ENOENT"
end

---@internal
--- Load the counters once and hand them back. Returning them rather than
--- only filling the upvalue is what lets callers work with a plain table:
--- `counts` is `|nil` until this has run, and no caller can see that it has.
---@return table<string, table<string, integer>>
local function load()
  if counts ~= nil then
    return counts
  end

  local decoded, read_err = json.read(STATE_FILE)
  if decoded == nil and unread(read_err) then
    return {} -- not cached: the next call reads again
  end
  local safe = true
  if type(decoded) ~= "table" then
    safe = keep_state()
  end
  local fresh = type(decoded) == "table" and decoded or {}

  -- One-time migration. Guarded on the namespace being absent rather than on
  -- the legacy file being present: re-running it after the user has picked
  -- something new would overwrite fresh counts with stale ones.
  if fresh.personal_names == nil then
    local legacy = json.read(LEGACY_FILE)
    if type(legacy) == "table" and next(legacy) ~= nil then
      fresh.personal_names = legacy
      if safe then
        json.write(STATE_FILE, fresh)
      end
    end
  end

  counts = fresh
  return fresh
end

--- Record one use of `label` in `ns` and persist immediately.
---
--- Picking a completion is a human-paced event, so a write per pick is free --
--- and it means a crash never costs the history.
---
--- Re-reads the file fresh rather than merging into the cached `counts`,
--- because two Neovim instances sharing one profile is the ordinary case, not
--- the edge one -- anyone with more than one terminal tab open has this. Each
--- instance caches its own `counts` once, in `load()`, and this module never
--- refreshes it afterward; merging a new pick into that stale snapshot and
--- writing the *whole file* back would silently discard every pick the other,
--- already-open instance had persisted since. Measured: three real picks in
--- one session landed on disk one at a time exactly as promised above, and
--- were reduced to one the moment a second, already-open session bumped
--- anything at all -- a fresh read right before the merge is what closes that.
---@param ns string # Namespace, e.g. "personal_names".
---@param label string
---@return boolean ok
---@return string? err
function M.bump(ns, label)
  if type(ns) ~= "string" or type(label) ~= "string" or label == "" then
    return false, "ns and label must be non-empty strings"
  end
  local cached = load() -- ensures the one-time legacy migration has run

  local decoded, read_err = json.read(STATE_FILE)
  if decoded == nil and unread(read_err) then
    return false, "not overwriting " .. STATE_FILE .. ": " .. tostring(read_err)
  end
  ---@type table<string, table<string, integer>>
  local current = (type(decoded) == "table" and decoded) or cached
  current[ns] = current[ns] or {}
  current[ns][label] = (current[ns][label] or 0) + 1
  counts = current
  -- a file that does not decode (or cannot be read) is only replaced once its bytes are kept
  local safe, keep_err = keep_state()
  if not safe then
    return false, "not overwriting " .. STATE_FILE .. ": " .. tostring(keep_err)
  end
  return json.write(STATE_FILE, current)
end

--- How often `label` has been picked in `ns`.
---@param ns string
---@param label string
---@return integer
function M.count(ns, label)
  local bucket = load()[ns]
  return (bucket and bucket[label]) or 0
end

--- Every label in `ns` that carries a count, most-used first, alphabetical
--- among ties.
---
--- Deliberately driven by the counter rather than by the caller's label list:
--- the Markdown dictionary holds ~25000 words of which a few dozen have ever
--- been picked, so ordering the *counted* ones is a sort over dozens instead of
--- over the whole dictionary. Labels that are no longer offered simply find no
--- item to stamp.
---@param ns string
---@return string[]
function M.ranked(ns)
  local bucket = load()[ns] or {}

  ---@type string[]
  local labels = {}
  for label in pairs(bucket) do
    labels[#labels + 1] = label
  end

  table.sort(labels, function(a, b)
    if bucket[a] ~= bucket[b] then
      return bucket[a] > bucket[b]
    end
    return a < b
  end)

  return labels
end

--- The `sortText` for rank `i`, where 1 is the most-used.
---
--- Zero-padded because `sortText` compares as a *string* in both engines: eight
--- digits keeps the ordering correct for dictionaries far larger than any real
--- word list, where `"10"` would otherwise sort before `"9"`.
---@param i integer
---@return string
function M.sort_text(i)
  return ("%08d"):format(i)
end

--- The `sortText` for a label that has never been picked.
---
--- Not `nil`: both engines read a missing `sortText` as *no opinion* and hand
--- the pair to the next comparator (`fuzzy/sort.lua`, `compare.sort_text`),
--- which would drop the one thing this module exists for -- a used label
--- beating an unused one on an otherwise equal match.
---
--- The label itself, so the unpicked bulk stays alphabetical in both engines.
--- The obvious alternative -- build the item list in alphabetical order and let
--- that stand -- only works under nvim-cmp: blink sorts with `table.sort`,
--- which is unstable, so array order survives nothing there.
---
--- `"~"` (0x7E) is the last printable ASCII character, so an unpicked
--- dictionary word also loses a `sortText` tie against a real LSP item, whose
--- servers overwhelmingly emit digits or letters. That matches the standing
--- these sources already have (`score_offset = -3` under blink, `priority` 100
--- under cmp) instead of quietly contradicting it.
---@param label string
---@return string
function M.sort_text_unranked(label)
  return "~" .. label
end

--- Where the counts live. For `:checkhealth` and tests.
---@return string
function M.state_file()
  return STATE_FILE
end

return M
