---@module 'lsp.core.foreign'
--- Files on another computer that a language server names.
---
--- On Windows a look at `//server/share/x` connects to that computer: the editor waits for it, and the account signs
--- in there. A preview, a signature popup or a list opens by itself what a server answered, so these leave such a file
--- alone and say so. A jump the user asks for goes there as before.
---
--- The computer the project is on is no other one: a workspace folder, the root of a client, or the current file.
---
--- The text of the path decides, nothing is looked at. The same on every system, so one rule can be tested everywhere.

local api = vim.api

local M = {}

--- Whether `..` in the components of a share leads above it, to another computer (`//server/share/../../other`).
---@param rest string
---@return boolean
local function climbs(rest)
  local depth = 0
  for part in rest:gmatch("[^/]+") do
    if part == ".." then
      depth = depth - 1
      if depth < 1 then
        return true
      end
    elseif part ~= "." then
      depth = depth + 1
    end
  end
  return false
end

--- The computer in a path with forward slashes only.
---@param path string
---@return string|nil
local function host_of(path)
  path = path:gsub("^/%?%?/", "//?/")
  local device = path:match("^//[?.]/+(.*)$")
  if device then
    if device:find("/%.%.%f[/%z]") or device:find("^%.%.%f[/%z]") then
      return ""
    end
    if device:find("^%a:") or device:find("^[Vv]olume{") then
      return nil
    end
    local unc = device:match("^[Uu][Nn][Cc]/+(.*)$")
    return unc and unc:match("^[^/]+") or ""
  end
  local host, rest = path:match("^//+([^/]+)(.*)$")
  if not host then
    return nil
  end
  return climbs(rest) and "" or host
end

--- The other computer a path or a `file:` URI is on, in lower case; nil for a file on this one. An empty string is
--- another computer without a name: a device path that can lead anywhere.
---
--- `localhost` and `wsl.localhost` count as another computer, as in gopath.nvim.
---@param path string
---@return string|nil
function M.host(path)
  local p = path:gsub("\\", "/")
  local uri = p:match("^[Ff][Ii][Ll][Ee]:(.*)$")
  if uri then
    local decode = require("lib.nvim.uri").decode
    local authority, rest = uri:match("^//([^/]*)(.*)$")
    if authority and authority ~= "" then
      local name = decode(authority):gsub("\\", "/")
      if name:find("^%a:") then
        return nil
      end
      return (name:match("[^/]+") or ""):lower()
    end
    p = decode(rest or uri):gsub("\\", "/")
  end
  local host = host_of(p)
  return host and host:lower()
end

--- The computers the project of a buffer is on: its file, and the roots and workspace folders of its clients.
---@param bufnr integer
---@return table<string, true>
local function project_hosts(bufnr)
  local hosts = {}
  ---@param path any
  local function add(path)
    local host = type(path) == "string" and M.host(path)
    if host and host ~= "" then
      hosts[host] = true
    end
  end
  if not api.nvim_buf_is_valid(bufnr) then
    return hosts
  end
  add(api.nvim_buf_get_name(bufnr))
  for _, client in ipairs(vim.lsp.get_clients({ bufnr = bufnr })) do
    add(client.root_dir)
    add((client.config or {}).root_dir)
    for _, folders in ipairs({
      client.workspace_folders or {},
      (client.config or {}).workspace_folders or {},
    }) do
      for _, folder in ipairs(type(folders) == "table" and folders or {}) do
        add(folder.uri)
      end
    end
  end
  return hosts
end

--- The other computer a file is on that must not be read without being asked for; nil when it may be read.
---@param path string # As it would be opened, not the URI: before Neovim 0.13 `file://server/x` is a local file.
---@param bufnr? integer # The buffer the server was asked for (default: the current one).
---@return string|nil host
function M.refused(path, bufnr)
  local host = M.host(path)
  if not host or project_hosts(bufnr or api.nvim_get_current_buf())[host] then
    return nil
  end
  return host
end

--- A path for a title or a message: one line, and not shortened, as `fnamemodify()` looks at the folder for `:~` and
--- `:.`.
---@param path string
---@return string
function M.text(path)
  return (path:gsub("%c", "?"))
end

--- What a window shows instead of the file.
---@param path string
---@param host string # From `refused`.
---@param how string|nil # Which key goes there.
---@return string[] lines
function M.notice(path, host, how)
  local lines = {
    M.text(path),
    "",
    host ~= "" and ("This file is on another computer (%s)."):format(M.text(host))
      or "This file is on another computer.",
    "It was not opened for this preview.",
  }
  if how then
    vim.list_extend(lines, { "", how })
  end
  return lines
end

--- How to call `vim.lsp.buf.<name>()`: the Normal-mode key that is mapped to it now, or the command.
---@param name string
---@param bufnr? integer
---@return string
function M.key_for(name, bufnr)
  local call = ("vim.lsp.buf.%s("):format(name)
  bufnr = bufnr or 0
  local maps = api.nvim_buf_is_valid(bufnr) and api.nvim_buf_get_keymap(bufnr, "n") or {}
  for _, map in ipairs(vim.list_extend(maps, api.nvim_get_keymap("n"))) do
    if
      (map.callback ~= nil and map.callback == vim.lsp.buf[name])
      or (map.rhs or ""):find(call, 1, true)
      or (map.desc or ""):find(call, 1, true) == 1
    then
      return vim.fn.keytrans(map.lhsraw or vim.keycode(map.lhs))
    end
  end
  return (":lua %s)"):format(call)
end

return M
