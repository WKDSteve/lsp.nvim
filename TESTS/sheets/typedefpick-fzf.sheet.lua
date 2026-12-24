-- `:TypeDefPick` and `<leader>wS` open the same fzf-lua window (plugin roadmap testplan M4a Z.220), and `lsc` in a Lua
-- file opens fzf-lua's incoming calls from docmap.nvim's client (lspsaga live check A11; the scan once per project is in
-- `lsp.lua-ls-live`; task lsp.nvim/blaetter-fuer-den-rest-von-lsp-im-plugin-roadmap-testplan). On the installed config
-- (`config = "user"`): fzf-lua, the fzf binary and docmap.nvim only come from there. The sheet records which fzf-lua
-- provider each key calls and the size and place of the window it opens, and closes every picker without picking.
-- A skip on CI and where there is no installed config with fzf-lua, no fzf or no lua-language-server.
local FZF = [[(function()
  for _, w in ipairs(vim.api.nvim_list_wins()) do
    local b = vim.api.nvim_win_get_buf(w)
    if vim.api.nvim_win_get_config(w).relative ~= '' and vim.bo[b].filetype == 'fzf' then
      return w
    end
  end
end)()]]

return {
  id = "lsp.typedefpick-fzf",
  title = "lsp.nvim on the installed config: :TypeDefPick and <leader>wS open the same fzf-lua window, lsc too",
  task = "lsp.nvim/blaetter-fuer-den-rest-von-lsp-im-plugin-roadmap-testplan",
  config = "user",
  sizes = { { rows = 40, cols = 140 } },
  requires = {
    {
      lua = [[vim.fn.isdirectory(vim.fn.stdpath("data") .. "/lazy/fzf-lua") == 1 and vim.fn.executable("fzf") == 1]],
      reason = "the installed config has no fzf-lua, or fzf is not on PATH",
    },
    {
      lua = "vim.fn.executable('lua-language-server') == 1",
      reason = "no lua-language-server on PATH",
    },
  },
  steps = {
    {
      wait = "package.loaded['lazy'] ~= nil",
      timeout = 60000,
      note = "the installed config started",
    },
    { steady = 2000, timeout = 60000, note = "VeryLazy and the deferred loads are over" },
    {
      lua = [[_G.fzf = function() return ]]
        .. FZF
        .. [[ end
      _G.calls = {}
      local fzf_lua = require("fzf-lua")
      for _, name in ipairs({ "lsp_workspace_symbols", "lsp_live_workspace_symbols", "lsp_incoming_calls" }) do
        local real = fzf_lua[name]
        fzf_lua[name] = function(...)
          _G.calls[#_G.calls + 1] = name
          return real(...)
        end
      end
      -- size and place of the picker window
      _G.shape = function()
        local c = vim.api.nvim_win_get_config(_G.fzf())
        return table.concat({ c.relative, c.width, c.height, tostring(c.row), tostring(c.col) }, " ")
      end
      vim.cmd.edit(vim.fn.fnameescape(vim.fn.stdpath("config") .. "/lua/machine.lua"))]],
      note = "the fzf-lua providers are recorded; lua/machine.lua of the config is open",
    },
    {
      wait = "(function() local c = vim.lsp.get_clients({ bufnr = 0, name = 'lua_ls' })[1]"
        .. " return c ~= nil and c.initialized == true end)() and vim.fn.maparg('<leader>wS', 'n') ~= ''",
      timeout = 120000,
      note = "lua_ls serves the file, lsp.nvim's keys are there",
    },
    { steady = 1000, timeout = 30000 },

    -- M4a Z.220
    { input = ":TypeDefPick role<CR>", note = ":TypeDefPick for role" },
    {
      wait = "_G.fzf() ~= nil",
      timeout = 30000,
      note = "M4a: :TypeDefPick opens an fzf-lua window",
    },
    { lua = "_G.typedef_shape = _G.shape()" },
    { steady = 1000, timeout = 10000 },
    { input = "<Esc><Esc>", note = "close it without picking" },
    { wait = "_G.fzf() == nil", timeout = 10000, note = "the picker is gone" },
    {
      lua = [[vim.api.nvim_feedkeys(vim.keycode("<Leader>wS"), "m", false)]],
      note = "<leader>wS",
    },
    {
      wait = "_G.fzf() ~= nil",
      timeout = 30000,
      note = "M4a: <leader>wS opens an fzf-lua window",
    },
    {
      expect = "_G.shape() == _G.typedef_shape",
      note = "M4a: the same window: same size and place as the one of :TypeDefPick",
    },
    {
      expect = "table.concat(_G.calls, ',') == 'lsp_workspace_symbols,lsp_live_workspace_symbols'",
      note = "M4a: both through fzf-lua's workspace symbols (:TypeDefPick for a query, the key live)",
    },
    { steady = 1000, timeout = 10000 },
    { input = "<Esc><Esc>", note = "close it without picking" },
    { wait = "_G.fzf() == nil", timeout = 10000, note = "the picker is gone" },

    -- A11
    {
      lua = [[local dir = vim.fs.normalize(vim.fn.tempname()) .. "-calls"
      vim.fn.mkdir(dir .. "/.git", "p")
      vim.fn.mkdir(dir .. "/lua/calls", "p")
      dir = vim.fs.normalize(vim.uv.fs_realpath(dir))
      vim.fn.writefile({ "---@module 'calls'", "--- Greets and waves.", "local util = require('calls.util')",
        "local M = {}", "", "---Greets.", "function M.greet()", "  return util.helper()", "end", "", "---Waves.",
        "function M.wave()", "  return util.helper()", "end", "", "return M" }, dir .. "/lua/calls/init.lua")
      vim.fn.writefile({ "---@module 'calls.util'", "--- Helpers.", "local M = {}", "", "---Helps.",
        "function M.helper()", "  return 1", "end", "", "return M" }, dir .. "/lua/calls/util.lua")
      vim.cmd.edit(vim.fn.fnameescape(dir .. "/lua/calls/util.lua"))]],
      note = "a throwaway project where M.helper has two callers (with one, fzf-lua jumps there without a window)",
    },
    {
      wait = "(function() local c = vim.lsp.get_clients({ bufnr = 0, name = 'lua_ls' })[1]"
        .. " return c ~= nil and c.initialized == true end)() and vim.fn.maparg('lsc', 'n') ~= ''",
      timeout = 120000,
      note = "lua_ls serves the file, lsc is there",
    },
    { steady = 1000, timeout = 30000 },
    { lua = "vim.api.nvim_win_set_cursor(0, { 6, 11 })", note = "on function M.helper()" },
    {
      -- the wait ends as soon as the client is attached; past its default of 2 s, which a loaded machine can miss,
      -- the key only warns and no window comes
      lua = [[require("lsp.core.call_hierarchy").attach_timeout_ms = 45000]],
      note = "lsc waits for docmap.nvim's client to attach, however long the machine takes",
    },
    { input = "lsc", note = "lsc: who calls M.helper" },
    {
      wait = "_G.fzf() ~= nil",
      timeout = 60000,
      note = "A11: lsc opens an fzf-lua window (docmap.nvim scans the project on demand, lua_ls has no call hierarchy)",
    },
    {
      expect = "_G.calls[#_G.calls] == 'lsp_incoming_calls'",
      note = "A11: fzf-lua's incoming calls",
    },
    {
      wait = "(function() local w = _G.fzf() if not w then return false end"
        .. " local t = table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(w), 0, -1, false), ' ')"
        .. " return t:find('M.greet', 1, true) ~= nil and t:find('M.wave', 1, true) ~= nil end)()",
      timeout = 30000,
      note = "A11: both callers are listed",
    },
    { steady = 1000, timeout = 10000 },
    { input = "<Esc><Esc>", note = "close it without picking" },
    { wait = "_G.fzf() == nil", timeout = 10000, note = "the picker is gone" },

    -- no function under the cursor: docmap.nvim answers null, which fzf-lua raised on
    {
      lua = [[vim.api.nvim_win_set_cursor(0, { 4, 0 })
      vim.v.errmsg = ""
      _G.calls = {}]],
      note = "on the blank line between the requires and the first function",
    },
    { input = "lsc", note = "lsc where there is no function" },
    { steady = 1500, timeout = 30000 },
    {
      expect = "_G.fzf() == nil and #_G.calls == 0 and vim.v.errmsg == ''",
      note = "no picker and no error: lsp.nvim asks first and says there is no function there",
    },
  },
}
