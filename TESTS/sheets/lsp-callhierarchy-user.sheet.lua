-- "scanning ..." of the call hierarchy is said once per project, on the installed config: `lsc` twice in a throw-away
-- project whose function has two callers (lsp.typedefpick-fzf checks the list itself; with one caller fzf-lua jumps
-- there without a window). The config shows messages as popups of lib.nvim, so they are counted in its history. Only
-- where the config is installed: STEVESPC or OHANA. No `feature`: a feature sheet's skip is red on CI.
return {
  id = "lsp.callhierarchy-user",
  title = "lsp.nvim: lsc says scanning once and lists both callers in fzf-lua (installed config)",
  task = "lsp.nvim/live-check-lspsaga-replacements",
  engine = "rpc",
  config = "user",
  sizes = { { rows = 40, cols = 160 } },
  requires = {
    {
      lua = [[(vim.env.COMPUTERNAME or ""):upper():sub(1, 4) ~= "TRI-"]],
      reason = "not on a work machine",
    },
    {
      lua = [[vim.fn.isdirectory(vim.fn.stdpath("data") .. "/lazy/fzf-lua") == 1 and vim.fn.executable("fzf") == 1]],
      reason = "the installed config has no fzf-lua, or fzf is not on PATH",
    },
    {
      lua = [[vim.fn.executable("lua-language-server") == 1]],
      reason = "no lua-language-server on PATH",
    },
    {
      lua = [[vim.fn.isdirectory((vim.env.REPOS_DIR or "") .. "/docmap.nvim/lua") == 1
        or vim.fn.isdirectory(vim.fn.stdpath("data") .. "/lazy/docmap.nvim") == 1]],
      reason = "docmap.nvim is not there",
    },
  },
  steps = {
    {
      wait = "package.loaded['lazy'] ~= nil",
      timeout = 60000,
      note = "the installed config is up",
    },
    { steady = 2000, timeout = 60000, note = "VeryLazy and the deferred loads are over" },
    {
      lua = [[_G.scans = function()
        local n = 0
        for _, entry in ipairs(require("lib.nvim.notify.popup").history()) do
          if entry.message:find("for call hierarchy (docmap.nvim", 1, true) then
            n = n + 1
          end
        end
        return n
      end
      _G.listed = function()
        if vim.bo.filetype ~= "fzf" then
          return false
        end
        local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), " ")
        return text:find("M.greet", 1, true) ~= nil and text:find("M.wave", 1, true) ~= nil
      end
      local dir = vim.fs.normalize(vim.fn.tempname()) .. "-calls"
      vim.fn.mkdir(dir .. "/.git", "p")
      vim.fn.mkdir(dir .. "/lua/calls", "p")
      dir = vim.fs.normalize(vim.uv.fs_realpath(dir))
      vim.fn.writefile({ "---@module 'calls'", "--- Greets and waves.", "local util = require('calls.util')",
        "local M = {}", "", "---Greets.", "function M.greet()", "  return util.helper()", "end", "", "---Waves.",
        "function M.wave()", "  return util.helper()", "end", "", "return M" }, dir .. "/lua/calls/init.lua")
      vim.fn.writefile({ "---@module 'calls.util'", "--- Helpers.", "local M = {}", "", "---Helps.",
        "function M.helper()", "  return 1", "end", "", "return M" }, dir .. "/lua/calls/util.lua")
      vim.cmd.edit(vim.fn.fnameescape(dir .. "/lua/calls/util.lua"))]],
      note = "a throw-away project where M.helper has two callers",
    },
    {
      wait = "(function() local c = vim.lsp.get_clients({ bufnr = 0, name = 'lua_ls' })[1]"
        .. " return c ~= nil and c.initialized == true end)() and vim.fn.maparg('lsc', 'n') ~= ''",
      timeout = 120000,
      note = "lua_ls serves the file, lsc is there",
    },
    { steady = 1000, timeout = 30000 },
    { lua = "vim.api.nvim_win_set_cursor(0, { 6, 11 })", note = "on function M.helper()" },
    { lua = [[require("lsp.core.call_hierarchy").attach_timeout_ms = 45000]] },
    { input = "lsc" },
    { wait = [[_G.listed()]], timeout = 60000, note = "the fzf-lua window with both callers" },
    { expect = [[_G.scans() == 1]], note = "it said that it scans" },
    { steady = 1000, timeout = 10000 },
    { input = "<Esc><Esc>" },
    { wait = [[vim.bo.filetype ~= "fzf"]] },
    { input = "lsc", note = "again" },
    { wait = [[_G.listed()]], timeout = 60000 },
    { expect = [[_G.scans() == 1]], note = "the scan was said once only" },
    { input = "<Esc><Esc>" },
  },
  manual = {},
}
