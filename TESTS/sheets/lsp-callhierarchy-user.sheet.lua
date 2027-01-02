-- `lsc` on a function of a Lua file, on the installed config: docmap.nvim is installed as the call hierarchy once
-- ("scanning" said once), then the fzf-lua window lists the caller. Only where the config is installed: STEVESPC or
-- OHANA. No `feature`: a feature sheet's skip is red on CI.
return {
  id = "lsp.callhierarchy-user",
  title = "lsp.nvim: lsc in a Lua file says scanning once and lists the caller in fzf-lua (installed config)",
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
      lua = [[vim.fn.isdirectory((vim.env.REPOS_DIR or "") .. "/docmap.nvim/lua") == 1
        or vim.fn.isdirectory(vim.fn.stdpath("data") .. "/lazy/docmap.nvim") == 1]],
      reason = "docmap.nvim is not there",
    },
  },
  steps = {
    {
      wait = "package.loaded['lazy'] ~= nil",
      timeout = 30000,
      note = "the installed config is up",
    },
    {
      lua = [[_G.notes = {}
      local notify = vim.notify
      vim.notify = function(msg, ...)
        _G.notes[#_G.notes + 1] = tostring(msg)
        return notify(msg, ...)
      end
      _G.scans = function()
        local n = 0
        for _, line in ipairs(vim.split(table.concat(_G.notes, "\n") .. "\n" .. vim.fn.execute("messages"), "\n")) do
          if line:find("for call hierarchy (docmap.nvim", 1, true) then
            n = n + 1
          end
        end
        return n
      end
      _G.listed = function()
        return vim.bo.filetype == "fzf"
          and table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n"):find("call_hierarchy", 1, true) ~= nil
      end]],
    },
    { keys = ":edit lua/lsp/core/call_hierarchy.lua<CR>", note = "a Lua file of this repository" },
    { wait = [[#vim.lsp.get_clients({ bufnr = 0, name = "lua_ls" }) > 0]], timeout = 60000 },
    {
      lua = [[vim.api.nvim_win_set_cursor(0, { vim.fn.search("^function M.docmap_root", "n"), 11 })]],
      note = "a function this file calls itself",
    },
    { keys = "lsc", timeout = 60000 },
    { wait = [[_G.listed()]], timeout = 60000, note = "the fzf-lua window with the caller" },
    { expect = [[_G.scans() > 0]], note = "it said that it scans" },
    { lua = [[_G.first = _G.scans()]] },
    { input = "<Esc>" },
    { wait = [[vim.bo.filetype ~= "fzf"]] },
    { keys = "lsc", timeout = 60000, note = "again" },
    { wait = [[_G.listed()]], timeout = 60000 },
    { expect = [[_G.scans() == _G.first]], note = "the scan was said once only" },
    { input = "<Esc>" },
  },
  manual = {},
}
