---@module 'lsp.core.literal_root'
---@brief The right root for a server Neovim starts by itself, below a folder that is really called `$NAME`.
---@description
--- For a config with `root_markers`, `vim.lsp.enable` finds the root with `vim.fs.root`, which puts the value of a
--- variable in the place of a `$NAME` in the path: the server ran in another folder, and `:Lsp start`, which
--- searches by the letter (`lsp.core.real_dir`), started a second one.
---
--- The one way to answer in Neovim's place is a `root_dir` function in the config. That is not free: Neovim starts
--- such a server a moment later, and the function would hide one that `nvim-lspconfig` brings. So a config gets it
--- only when a path with a `$` shows up, and only when it has no `root_dir`. Without such a path nothing changes.

local autocmd = require("lib.nvim.bindings.autocmd")
local real_dir = require("lsp.core.real_dir")

local api = vim.api

local M = {}

--- Gone as soon as the first path with a `$` was seen.
M.GROUP = "lsp_nvim_literal_root"

---@type string[] # The servers to answer for.
local names = {}
---@type table<function, true> # The `root_dir` functions made here.
local ours = {}
local watching, seen = false, false

--- Answer for the server `name`, unless its config finds the root itself.
---@param name string
local function take_over(name)
  local config = vim.lsp.config[name]
  if not config or config.root_dir ~= nil or type(config.root_markers) ~= "table" then
    return
  end
  local function root_dir(bufnr, on_dir)
    -- Read now: the person may have set other markers since.
    on_dir(real_dir.root(bufnr, vim.lsp.config[name].root_markers))
  end
  ours[root_dir] = true
  vim.lsp.config(name, { root_dir = root_dir })
end

---@param bufnr integer
---@return boolean seen # Whether a path with a `$` was seen, now or before.
local function look(bufnr)
  if not seen and real_dir.is_expanded(bufnr) then
    seen = true
    for _, name in ipairs(names) do
      take_over(name)
    end
  end
  return seen
end

--- Look after the root of the server `name`, whose config was just registered.
---@param name string
---@return nil
function M.watch(name)
  if not vim.list_contains(names, name) then
    names[#names + 1] = name
  end
  if seen then
    take_over(name)
    return
  end
  if watching then
    return
  end
  watching = true
  for _, bufnr in ipairs(api.nvim_list_bufs()) do
    if api.nvim_buf_is_loaded(bufnr) and look(bufnr) then
      return
    end
  end
  -- Before `FileType`, on which Neovim starts the servers; that one is for a buffer without a file.
  autocmd.create({ "BufReadPre", "BufNewFile", "BufFilePost", "FileType" }, function(args)
    if look(args.buf) then
      autocmd.forget_group(M.GROUP)
      pcall(api.nvim_del_augroup_by_name, M.GROUP)
    end
  end, {
    group = autocmd.group(M.GROUP, true),
    desc = "lsp.nvim: find the root of a server by the letter once a path has a `$`",
  })
end

--- Whether `root_dir` of a config was set here, in the place of its `root_markers`.
---@param root_dir any
---@return boolean
function M.is_ours(root_dir)
  return ours[root_dir] == true
end

return M
