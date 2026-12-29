---@module 'lsp.core.foreign'
--- Files on another computer that a language server names.
---
--- On Windows a look at `//server/share/x` connects to that computer: the editor waits for it, and the account signs
--- in there. A preview, a signature popup or a list opens by itself what a server answered, so these leave such a file
--- alone and say so. A jump the user asks for goes there as before.
---
--- The computer the project is on is no other one: a workspace folder, the root of a client, or the current file.
---
--- The text of the path decides, nothing is looked at, and the same on every system (`lib.nvim.fs.foreign_host`).

local notify = require("lib.nvim.notify").create("[lsp.core.foreign]")

local api = vim.api

local M = {}

local MODULE = "lib.nvim.fs.foreign_host"

---@type (fun(path: string): string|nil)|nil
local lib_host

--- What a lib.nvim without the module leaves: a path that is plainly on this computer is, any other one is not looked
--- at.
---@param path string
---@return string|nil
local function careful(path)
  local scheme = path:match("^(%a[%w+.-]*):")
  if scheme then
    return scheme:lower() == "file" and "" or nil
  end
  local rooted = path:find("^[/\\]") and path ~= "/"
  return rooted and not path:find("^/[^/\\?]") and "" or nil
end

--- The other computer a path or a `file:` URI is on, in lower case; nil for a file on this one. An empty string is
--- another computer the text does not name clearly, and never the one the project is on.
---
--- The rule is `lib.nvim.fs.foreign_host`. `localhost` and `wsl.localhost` count as another computer.
---@param path string
---@return string|nil
function M.host(path)
  if not lib_host then
    local ok, found = pcall(require, MODULE)
    lib_host = ok and type(found) == "function" and found or nil
    if not lib_host then
      lib_host = careful
      vim.schedule(function()
        notify.warn(
          ("lib.nvim is too old, it has no %s: until it is updated, a preview opens no file that may be on another computer"):format(
            MODULE
          )
        )
      end)
    end
  end
  return lib_host(path)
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
