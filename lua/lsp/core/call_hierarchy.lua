---@module 'lsp.core.call_hierarchy'
---@brief `lsc`/`lsC` (incoming/outgoing calls) for Lua, where lua_ls has none.
---@description
--- lua_ls answers neither `prepareCallHierarchy` nor `callHierarchy/*` --
--- LuaLS/lua-language-server#2832 is still open. `WKDSteve/docmap.nvim`
--- can, with `opts.callhierarchy = true`: a second, narrow in-process client
--- backed by its own module-map scan, attached alongside lua_ls rather than
--- instead of it.
---
--- **On demand, not at startup.** The first `lsc`/`lsC` in a Lua buffer no
--- attached client already answers `prepareCallHierarchy` for: `pcall(require,
--- "documentation")`, forced through `lazy.nvim` if it is a lazy plugin not yet
--- loaded; a clear sentence instead of "No results" if it is not there at all.
--- If it is, `install({ root = …, callhierarchy = true })` for the buffer's own
--- root, then the normal picker. That root is the nearest directory whose
--- `lua/` holds the file, at most up to lua_ls' own root
--- (`lsp.servers.lua_ls.rootresolver`): docmap.nvim scans `<root>/lua`, and
--- in a monorepo only the packages have one -- one scan per package there. The scan is real work -- ~2s measured on this repository --
--- and happens once per project, not once per keypress: a client already
--- attached to the buffer skips straight to the picker.
---
--- **A buffer already open when `install()` runs does not get the client for
--- free.** docmap.nvim attaches on `BufReadPost`/`BufNewFile`, which
--- already fired for a buffer that was open before this function called
--- `install()`. Re-firing those two events for just this buffer (`nvim_exec_
--- autocmds`) is the documented attach signal, not a private hook -- the same
--- thing a manual `:e` would have triggered. Only docmap.nvim's own groups
--- (`LibDocmapCallHierarchy:<root>`) are fired: every other `BufReadPost`
--- handler would run again too, and a "jump to the last position" one moved
--- the cursor to line 1 before the picker asked what was under it.
---
--- **No function under the cursor: a sentence, not a picker.** Before the
--- picker opens, `prepareCallHierarchy` is asked once. A server answers
--- `null` on a line without a function, and fzf-lua's picker raises on that;
--- when every server that answered had nothing, `lsc`/`lsC` say so instead.
---
--- **Switching projects needs no bookkeeping here.** docmap.nvim's own
--- registry keys a handle by root and is fine holding several at once; this
--- module never uninstalls one, it just asks "is a client already attached to
--- *this* buffer" before deciding whether to install anything.
---
---@see lsp.bindings.actions
---@see lsp.servers.lua_ls.rootresolver

local M = {}

--- How long the first `lsc`/`lsC` of a project waits for docmap.nvim's
--- client to attach and initialize, in milliseconds. A host may raise it on
--- a slow or loaded machine; the warning after a miss names it.
---@type integer
M.attach_timeout_ms = 2000

--- How long `lsc`/`lsC` waits for `prepareCallHierarchy` before opening
--- the picker anyway, in milliseconds.
---@type integer
M.prepare_timeout_ms = 1000

---@internal
---@return table
local function notify()
  return require("lib.nvim.notify").create("[lsp.nvim]")
end

---@internal
---@return table|nil
local function fzf_lua()
  local ok, mod = pcall(require, "fzf-lua")
  return ok and mod or nil
end

---@internal
--- `require("docmap")`, forcing a lazy `cmd`-triggered plugin spec to
--- load first if a bare `require` does not find it -- `lazy.nvim` only adds a
--- lazy plugin's `lua/` tree to the runtimepath once one of its declared
--- triggers has fired, and pressing `lsc` is not one of them.
---@return table|nil
local function documentation()
  local ok, doc = pcall(require, "docmap")
  if ok then
    return doc
  end
  local ok_lazy, lazy = pcall(require, "lazy")
  if ok_lazy and type(lazy.load) == "function" then
    pcall(lazy.load, { plugins = { "docmap.nvim" } })
  end
  ok, doc = pcall(require, "docmap")
  return ok and doc or nil
end

---@internal
---@param bufnr integer
---@return boolean answers
local function has_call_hierarchy_client(bufnr)
  return #vim.lsp.get_clients({ bufnr = bufnr, method = "textDocument/prepareCallHierarchy" }) > 0
end

---@internal
--- Fire `BufReadPost`/`BufNewFile` for `bufnr` so docmap.nvim attaches its
--- client: only in docmap.nvim's call-hierarchy groups where there are any,
--- otherwise for every handler, with the window's view put back afterwards.
---@param bufnr integer
---@return nil
local function reattach(bufnr)
  local events = { "BufReadPost", "BufNewFile" }
  local groups = {}
  for _, au in ipairs(vim.api.nvim_get_autocmds({ event = events })) do
    local name = au.group_name ---@type any -- Neovim's own type says integer, it is the group's name
    if type(name) == "string" and vim.startswith(name, "LibDocmapCallHierarchy:") then
      groups[name] = true
    end
  end
  if next(groups) then
    for group in pairs(groups) do
      vim.api.nvim_exec_autocmds(events, { group = group, buffer = bufnr })
    end
    return
  end
  local view = vim.fn.winsaveview()
  vim.api.nvim_exec_autocmds(events, { buffer = bufnr })
  if vim.api.nvim_get_current_buf() == bufnr then
    vim.fn.winrestview(view)
  end
end

---@internal
--- The root docmap.nvim scans for `bufnr`: the nearest directory, from the
--- file's own up to lua_ls' root, whose `lua/` holds the file. docmap.nvim
--- reads `<root>/lua`, which a monorepo's root does not have (each package
--- does). Without such a directory: lua_ls' root.
---@param bufnr integer
---@param root string lua_ls' root for the buffer
---@return string
function M.docmap_root(bufnr, root)
  local name = vim.api.nvim_buf_get_name(bufnr)
  if name == "" then
    return root
  end
  local file = vim.fs.normalize(name)
  local top = vim.fs.normalize(root)
  local dir = vim.fs.dirname(file)
  while dir do
    local lua_dir = dir .. "/lua/"
    if file:sub(1, #lua_dir) == lua_dir and vim.fn.isdirectory(dir .. "/lua") == 1 then
      return dir
    end
    if dir == top then
      break
    end
    local parent = vim.fs.dirname(dir)
    if parent == dir or #parent < #top then
      break
    end
    dir = parent
  end
  return root
end

---@internal
--- Install (or reuse) docmap.nvim's call-hierarchy client for this
--- buffer's own root, and attach it to this buffer specifically.
---@param bufnr integer
---@return boolean attached
local function ensure_lua_call_hierarchy(bufnr)
  local doc = documentation()
  if doc == nil then
    notify().info("call hierarchy for Lua needs docmap.nvim, with opts.callhierarchy = true")
    return false
  end

  local root = M.docmap_root(bufnr, require("lsp.servers.lua_ls.rootresolver")(bufnr))
  notify().info(("scanning %s for call hierarchy (docmap.nvim, once per project)"):format(root))
  local ok, err = pcall(doc.install, { root = root, callhierarchy = true })
  if not ok then
    notify().warn(
      ("docmap.nvim could not install a call-hierarchy handle for %s: %s"):format(
        root,
        tostring(err)
      )
    )
    return false
  end

  reattach(bufnr)
  -- The client docmap.nvim starts for the buffer answers only once it is
  -- initialized, a few event-loop turns later: asked right away, the very
  -- first `lsc` in a project found no client and did nothing at all.
  local attached = vim.wait(M.attach_timeout_ms, function()
    return has_call_hierarchy_client(bufnr)
  end, 10)
  if not attached then
    notify().warn(
      (
        "docmap.nvim's call-hierarchy client did not attach to this buffer within %d ms; press the key again, or allow"
        .. ' more time: require("lsp.core.call_hierarchy").attach_timeout_ms = %d'
      ):format(M.attach_timeout_ms, math.max(2 * M.attach_timeout_ms, 5000))
    )
  end
  return attached
end

---@internal
--- Whether the servers know a call-hierarchy item under the cursor. False
--- only when at least one answered and none had an item: a server answers
--- `null` on a line without a function, and fzf-lua's picker raises on that
--- (it indexes `result[1]` of `vim.NIL`). No answer at all (timeout, no
--- client) leaves the decision to the picker.
---@param bufnr integer
---@return boolean known
local function has_item_under_cursor(bufnr)
  local win = vim.api.nvim_get_current_win()
  local results = vim.lsp.buf_request_sync(
    bufnr,
    "textDocument/prepareCallHierarchy",
    function(client)
      return vim.lsp.util.make_position_params(win, client.offset_encoding)
    end,
    M.prepare_timeout_ms
  )
  if type(results) ~= "table" or next(results) == nil then
    return true
  end
  for _, response in pairs(results) do
    if type(response.result) == "table" and response.result[1] ~= nil then
      return true
    end
  end
  return false
end

---@internal
---@param direction "in"|"out"
---@return nil
local function open_picker(direction)
  local fzf = fzf_lua()
  if fzf then
    local name = direction == "in" and "incoming_calls" or "outgoing_calls"
    fzf["lsp_" .. name](require("lsp.core.guarded_preview").options(name))
    return
  end
  if direction == "in" then
    vim.lsp.buf.incoming_calls()
  else
    vim.lsp.buf.outgoing_calls()
  end
end

---@internal
---@param direction "in"|"out"
---@return nil
local function call_hierarchy(direction)
  local bufnr = vim.api.nvim_get_current_buf()
  if not has_call_hierarchy_client(bufnr) then
    if vim.bo[bufnr].filetype ~= "lua" then
      notify().info("no attached server offers a call hierarchy")
      return
    end
    if not ensure_lua_call_hierarchy(bufnr) then
      return
    end
  end
  if not has_item_under_cursor(bufnr) then
    notify().info("no function under the cursor to show calls for")
    return
  end
  open_picker(direction)
end

--- Who calls the function under the cursor.
---@return nil
function M.incoming()
  call_hierarchy("in")
end

--- What the function under the cursor calls.
---@return nil
function M.outgoing()
  call_hierarchy("out")
end

return M
