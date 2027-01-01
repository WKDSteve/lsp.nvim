---@module 'lsp.core.server_cmd'
---@brief Start a language server from `$PATH`, never from the current folder.
---@description
--- Neovim looks a bare program name up with `exepath()` before it starts it, and on Windows that
--- (and Windows itself) looks into the current folder first. A `gopls.cmd` in a cloned project was
--- therefore started by opening one of its files, in the place of the gopls that is installed.
---
--- So a server config of this plugin does not hand Neovim a bare name on Windows. `node`, which
--- the Node servers run on, is looked up once while the config is set up. Any other name is
--- looked up when the server starts: a name that is not installed costs a walk over the whole
--- `$PATH`, and a server may be installed while Neovim runs. `cmd` is a function then, and
--- `executable_probe` tells `:LspDoctor` and `:Lsp start` what it would start.
---
--- A server that is not installed is skipped without a word when a file is opened, as Neovim does
--- with a list whose program is missing: only the LSP log names it. Whoever asks for the server
--- (`:Lsp start`, `:LspDoctor`, `:checkhealth lsp`) is told through `executable_probe`.
---
--- Everywhere else a config stays as it is.

local safe_cmd = require("lsp.core.safe_cmd")

local M = {}

---@return boolean
local function on_windows()
  return vim.fn.has("win32") == 1
end

--- Where the program `name` lies: on Windows by the absolute folders of `$PATH` only, elsewhere
--- `exepath()`.
---@param name string # a bare name
---@return string|nil path
function M.path(name)
  if on_windows() then
    return safe_cmd.find(name)
  end
  local found = vim.fn.exepath(name)
  return found ~= "" and found or nil
end

--- What to start for the program `name`, nil when there is none: on Windows `path()`, elsewhere the
--- bare name.
---@param name string # a bare name
---@return string|nil program
function M.program(name)
  if on_windows() then
    return M.path(name)
  end
  return vim.fn.executable(name) == 1 and name or nil
end

--- `vim.lsp.rpc.start` for `argv`, with a bare program name looked up by `path` on Windows.
--- Raises, naming the program, when there is none.
---@param argv string[]
---@param dispatchers vim.lsp.rpc.Dispatchers
---@param config vim.lsp.ClientConfig
---@return vim.lsp.rpc.PublicClient
function M.start(argv, dispatchers, config)
  local name = argv[1]
  if on_windows() and not name:find("[/\\]") then
    local found = M.path(name)
    if not found then
      error(("%s not found: install it (:Mason) or put it on $PATH"):format(name), 0)
    end
    argv = vim.list_extend({ found }, argv, 2)
  end
  return vim.lsp.rpc.start(argv, dispatchers, {
    cwd = config.cmd_cwd,
    env = config.cmd_env,
    detached = config.detached,
  })
end

---@internal
--- Replace a bare program name in `config.cmd`: see the module description.
---@param config table
---@return table config # the same table
local function guard(config)
  local argv = config.cmd
  if not on_windows() or type(argv) ~= "table" or type(argv[1]) ~= "string" then
    return config
  end
  local name = argv[1]
  if name:find("[/\\]") then
    return config
  end

  local node = name == "node" and M.path(name)
  if node then
    config.cmd = vim.list_extend({ node }, argv, 2)
    return config
  end

  config.cmd = function(dispatchers, client_config)
    if not M.path(name) then
      require("vim.lsp.log").error(("%s not found: the server is not started"):format(name))
      -- `vim.lsp.enable` checks a list before it starts it, a function it just calls, and
      -- `vim.lsp.start` shows the user what that raises. An error without a value is no message:
      -- nothing starts and nothing is shown. (Returning nil does the same from Neovim 0.13 on;
      -- 0.12 goes on with a client that has no server.)
      error(nil, 0)
    end
    return M.start(argv, dispatchers, client_config)
  end
  config.executable_probe = function()
    return M.path(name), name
  end
  return config
end

--- `vim.lsp.config(name, config)` for a server of this plugin.
---@param name string
---@param config vim.lsp.Config
---@return nil
function M.config(name, config)
  vim.lsp.config(name, guard(config))
  require("lsp.core.literal_root").watch(name)
end

return M
