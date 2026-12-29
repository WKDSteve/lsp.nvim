-- The real lua_ls behind lsp.nvim's commands (plugin roadmap testplan QW3 Z.156, QW7 Z.168, M6 Z.229, QW8 Z.179/181,
-- M3 Z.206 and M4a Z.222; task ALL/blaetter-fuer-den-plugin-roadmap-testplan-7-bloecke). A throwaway monorepo with two Lua packages
-- under packages/ and a project file `.nvim-lsp.json`:
-- * QW3: `:Lsp hints on` shows the inlay hints lua_ls sends for the buffer, `:Lsp hints off` takes them away
-- * QW7: `:checkhealth lsp` goes from configured to set up to the clients serving the buffer, lua_ls among them
-- * M6: `:Lsp status` names the preset and the project file that overrides it
-- * QW8: `:Lsp root add` offers the other package; picked, it becomes a workspace folder of the same client (no
--   restart), and lua_ls answers for a function that only that package defines
-- * M3: the server ended from outside (its pipe closed, no stop declared) comes back as a new client, the second
--   time later than the first (backoff); `:LspDoctor startup` counts the attempts
-- * QW8 Z.179: bare `:Lsp root` is show, `list` leaves out what already is a folder, `remove` takes the folder away,
--   `<leader>lsw` adds it back, `<leader>lsp` and `:Lsp root pick` switch the root scope
-- * M4a Z.222: `lsc` on a function lists its caller, `lsC` what it calls (docmap.nvim beside this checkout answers,
--   lua_ls has no call hierarchy; without fzf-lua the result is the quickfix list), the project scanned once
--   ; in a package of the monorepo docmap.nvim scans the package (nearest directory with lua/), not the git root
-- `:TypeDefPick` and `<leader>wS` need fzf-lua: `lsp.typedefpick-fzf` on the installed config. A skip where
-- lua-language-server is not on PATH or docmap.nvim is not beside this checkout.
local CLIENT = "vim.lsp.get_clients({ bufnr = 0, name = 'lua_ls' })[1]"
-- docmap.nvim beside this checkout: `lsc`/`lsC` in a Lua buffer ask it for the call hierarchy lua_ls lacks
local DOCMAP = "(vim.fs.dirname(vim.fs.normalize(vim.fn.getcwd())) .. '/docmap.nvim')"

return {
  id = "lsp.lua-ls-live",
  title = "lsp.nvim with the real lua_ls: hints, health, status, a second package as workspace folder, restart",
  task = "ALL/blaetter-fuer-den-plugin-roadmap-testplan-7-bloecke",
  engine = "rpc",
  sizes = { { rows = 30, cols = 120 } },
  requires = {
    {
      lua = "vim.fn.executable('lua-language-server') == 1",
      reason = "no lua-language-server on PATH",
    },
    {
      lua = "vim.uv.fs_stat(" .. DOCMAP .. " .. '/lua/docmap/editor/callhierarchy.lua') ~= nil",
      reason = "no docmap.nvim checkout beside this one",
    },
  },
  -- the first step loads the whole plugin: under full load that took longer than the default 10 s
  limits = { lua = 60000, wait = 10000 },
  steps = {
    {
      lua = "_G.docmap_dir = "
        .. DOCMAP
        .. [[
      vim.opt.shortmess:append("I"); vim.o.laststatus = 0; vim.o.cmdheight = 6
      local root = vim.fs.normalize(vim.fn.tempname()) .. "-mono"
      for _, d in ipairs({ "/.git", "/packages/alpha/lua/alpha", "/packages/beta/lua/beta" }) do
        vim.fn.mkdir(root .. d, "p")
      end
      root = vim.fs.normalize(vim.uv.fs_realpath(root))
      _G.root = root
      vim.fn.writefile({ "{}" }, root .. "/packages/alpha/.luarc.json")
      vim.fn.writefile({ "{}" }, root .. "/packages/beta/.luarc.json")
      vim.fn.writefile({ "local M = {}", "", "function M.greet(name, times)", "  return name, times", "end", "",
        "M.greet('x', 2)", "", "return M" }, root .. "/packages/alpha/lua/alpha/init.lua")
      -- a single-package project for lsc/lsC (the monorepo case follows further down)
      local calls = vim.fs.normalize(vim.fn.tempname()) .. "-calls"
      vim.fn.mkdir(calls .. "/.git", "p")
      vim.fn.mkdir(calls .. "/lua/calls", "p")
      _G.calls = vim.fs.normalize(vim.uv.fs_realpath(calls))
      vim.fn.writefile({ "---@module 'calls'", "--- Greets.", "local util = require('calls.util')", "local M = {}",
        "", "---Greets.", "function M.greet()", "  return util.helper()", "end", "", "return M" },
        _G.calls .. "/lua/calls/init.lua")
      vim.fn.writefile({ "---@module 'calls.util'", "--- Helpers.", "local M = {}", "", "---Helps.",
        "function M.helper()", "  return 1", "end", "", "return M" }, _G.calls .. "/lua/calls/util.lua")
      vim.fn.writefile({ "local M = {}", "", "function M.beta_only_marker()", "  return 1", "end", "", "return M" },
        root .. "/packages/beta/lua/beta/init.lua")
      -- lsc in a package of the monorepo: docmap.nvim scans packages/alpha, the nearest directory with lua/
      vim.fn.writefile({ "---@module 'alpha.util'", "--- Helpers.", "local M = {}", "", "---Helps.",
        "function M.helper()", "  return 1", "end", "", "return M" }, root .. "/packages/alpha/lua/alpha/util.lua")
      vim.fn.writefile({ "---@module 'alpha.use'", "--- Uses.", "local util = require('alpha.util')", "local M = {}",
        "", "---Uses.", "function M.use()", "  return util.helper()", "end", "", "return M" },
        root .. "/packages/alpha/lua/alpha/use.lua")
      vim.fn.writefile({ '{ "lightbulb": { "enable": false } }' }, root .. "/.nvim-lsp.json")
      vim.opt.rtp:append(_G.docmap_dir)
      vim.cmd.cd(vim.fn.fnameescape(root))
      require("lsp").setup({ servers = { "lua_ls" } })
      _G.notes = {}
      local notify = vim.notify
      vim.notify = function(msg, ...)
        _G.notes[#_G.notes + 1] = tostring(msg)
        return notify(msg, ...)
      end
      _G.noted = function(text)
        local n = 0
        for _, m in ipairs(_G.notes) do
          if m:find(text, 1, true) then n = n + 1 end
        end
        return n
      end
      _G.titles = function()
        local out = {}
        for _, w in ipairs(vim.api.nvim_list_wins()) do
          local t = vim.api.nvim_win_get_config(w).title
          if type(t) == "table" then
            local parts = {}
            for _, chunk in ipairs(t) do parts[#parts + 1] = chunk[1] end
            t = table.concat(parts)
          end
          if type(t) == "string" then out[#out + 1] = t end
        end
        return table.concat(out, " | ")
      end
      _G.folders = function()
        local c = ]]
        .. CLIENT
        .. [[
        local out = {}
        for _, f in ipairs(c and c.workspace_folders or {}) do
          out[vim.fs.normalize(require("lib.nvim.uri").to_fname(f.uri))] = true
        end
        return out
      end
      _G.qf = function()
        local out = {}
        for _, it in ipairs(vim.fn.getqflist()) do out[#out + 1] = it.text end
        return table.concat(out, " | ")
      end
      _G.text = function()
        local parts = {}
        for _, w in ipairs(vim.api.nvim_list_wins()) do
          parts[#parts + 1] = table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(w), 0, -1, false), "\n")
        end
        return table.concat(parts, "\n")
      end]],
      note = "a monorepo (git, packages/alpha and packages/beta) with a project file; lsp.nvim with lua_ls",
    },
    { keys = ":edit packages/alpha/lua/alpha/init.lua<CR>" },
    {
      wait = "(function() local c = "
        .. CLIENT
        .. " return c ~= nil and c.initialized == true end)()",
      timeout = 60000,
      note = "lua_ls started for the file",
    },
    { lua = "_G.first_id = " .. CLIENT .. ".id; _G.alpha_buf = vim.api.nvim_get_current_buf()" },

    -- QW3
    { keys = ":Lsp hints on<CR>" },
    {
      wait = "vim.lsp.inlay_hint.is_enabled({ bufnr = 0 }) and #vim.lsp.inlay_hint.get({ bufnr = 0 }) > 0",
      timeout = 30000,
      note = "QW3: hints on, and lua_ls sent some for the call M.greet('x', 2)",
    },
    { keys = ":Lsp hints off<CR>" },
    {
      wait = "not vim.lsp.inlay_hint.is_enabled({ bufnr = 0 })",
      timeout = 5000,
      note = "QW3: hints off",
    },

    -- QW7
    { keys = ":checkhealth lsp<CR>" },
    {
      wait = "vim.bo.filetype == 'checkhealth' and _G.text():find('configured:', 1, true) ~= nil",
      timeout = 30000,
      note = "the health report of lsp.nvim",
    },
    {
      expect = "(function() local t = _G.text(); local a = t:find('installed (mason)', 1, true);"
        .. " local b = t:find('configured:', 1, true); local c = t:find('set up', b or 1, true);"
        .. " return a ~= nil and b ~= nil and c ~= nil and a < b and b < c and t:find('lua_ls', c, true) ~= nil end)()",
      note = "QW7: installed, then configured, then set up, and lua_ls named after that",
    },
    {
      lua = "vim.cmd('silent! tabonly | silent! only'); vim.api.nvim_set_current_buf(_G.alpha_buf)",
    },

    -- M6
    { keys = ":Lsp status<CR>" },
    {
      wait = "_G.text():find('preset              = \"default\"', 1, true) ~= nil"
        .. " and _G.text():find('project override    = ' .. _G.root .. '/.nvim-lsp.json', 1, true) ~= nil",
      timeout = 5000,
      note = "M6: :Lsp status names the preset and the project file that overrides it",
    },
    { lua = "vim.cmd('silent! only'); vim.api.nvim_set_current_buf(_G.alpha_buf)" },

    -- QW8
    { keys = ":Lsp root add<CR>" },
    {
      wait = "_G.text():find('packages/beta', 1, true) ~= nil",
      timeout = 5000,
      note = "QW8: the other package is offered",
    },
    { steady = 500, timeout = 5000 },
    { keys = "/packages.beta$<CR><CR>", note = "pick it" },
    {
      wait = "(function() local c = "
        .. CLIENT
        .. " if not c then return false end"
        .. " for _, f in ipairs(c.workspace_folders or {}) do"
        .. " if vim.fs.normalize(require('lib.nvim.uri').to_fname(f.uri)) == _G.root .. '/packages/beta' then return true end end"
        .. " return false end)()",
      timeout = 10000,
      note = "QW8: packages/beta is a workspace folder of lua_ls",
    },
    { expect = CLIENT .. ".id == _G.first_id", note = "QW8: the same client, no restart" },
    {
      wait = "(function() local r = vim.lsp.buf_request_sync(0, 'workspace/symbol', { query = 'beta_only_marker' }, 5000)"
        .. " for _, res in pairs(r or {}) do for _, s in ipairs(res.result or {}) do"
        .. " if s.name:find('beta_only_marker', 1, true) then return true end end end return false end)()",
      timeout = 30000,
      note = "QW8: lua_ls answers for a function only packages/beta defines",
    },
    { keys = ":Lsp root<CR>" },
    {
      wait = "_G.text():find('lsp.nvim - roots and workspace folders', 1, true) ~= nil"
        .. " and _G.text():find(_G.root .. '/packages/beta', 1, true) ~= nil",
      timeout = 5000,
      note = "QW8: bare :Lsp root is show, and it names packages/beta",
    },
    { lua = "vim.cmd('silent! only'); vim.api.nvim_set_current_buf(_G.alpha_buf)" },
    { keys = ":Lsp root list<CR>" },
    {
      wait = "_G.text():find('lsp.nvim - workspace folder candidates', 1, true) ~= nil",
      timeout = 5000,
      note = "QW8: :Lsp root list shows the candidates",
    },
    {
      expect = "_G.text():find(_G.root .. '/packages/beta', 1, true) == nil",
      note = "QW8: packages/beta is not offered again: it already is a workspace folder",
    },
    { lua = "vim.cmd('silent! only'); vim.api.nvim_set_current_buf(_G.alpha_buf)" },
    { keys = ":Lsp root remove<CR>" },
    {
      wait = "_G.titles():find('Remove workspace folder', 1, true) ~= nil"
        .. " and _G.text():find('packages/beta', 1, true) ~= nil",
      timeout = 5000,
      note = "QW8: :Lsp root remove offers the workspace folders",
    },
    { steady = 500, timeout = 5000 },
    { keys = "/packages.beta<CR><CR>", note = "remove packages/beta" },
    {
      wait = "not _G.folders()[_G.root .. '/packages/beta']",
      timeout = 10000,
      note = "QW8: packages/beta is no workspace folder any more",
    },
    { expect = CLIENT .. ".id == _G.first_id", note = "QW8: still the same client" },
    { keys = "\\lsw", note = "<leader>lsw" },
    {
      wait = "_G.text():find('packages/beta', 1, true) ~= nil",
      timeout = 5000,
      note = "QW8: <leader>lsw offers packages/beta again",
    },
    { steady = 500, timeout = 5000 },
    { keys = "/packages.beta$<CR><CR>", note = "pick it" },
    {
      wait = "_G.folders()[_G.root .. '/packages/beta'] == true",
      timeout = 10000,
      note = "QW8: <leader>lsw added packages/beta back as a workspace folder",
    },

    -- M3
    {
      lua = "_G.t0 = vim.uv.now(); " .. CLIENT .. ".rpc.terminate()",
      note = "the server ends from outside: its pipe closes, nobody declared a stop",
    },
    {
      wait = "(function() local c = "
        .. CLIENT
        .. " return c ~= nil and c.id ~= _G.first_id and c.initialized end)()",
      timeout = 60000,
      note = "M3: a new lua_ls client",
    },
    {
      lua = "_G.d1 = vim.uv.now() - _G.t0; _G.second_id = "
        .. CLIENT
        .. ".id; _G.t0 = vim.uv.now(); "
        .. CLIENT
        .. ".rpc.terminate()",
      note = "and once more",
    },
    {
      wait = "(function() local c = "
        .. CLIENT
        .. " return c ~= nil and c.id ~= _G.second_id and c.initialized end)()",
      timeout = 60000,
      note = "M3: again a new client",
    },
    {
      expect = "_G.d1 >= 1000 and vim.uv.now() - _G.t0 >= 2000",
      note = "M3: the first came back after the initial delay (1 s), the second only after the doubled one (2 s)",
    },
    { keys = ":LspDoctor startup<CR>" },
    {
      wait = "_G.text():find('**lua_ls**', 1, true) ~= nil and _G.text():find('Attempts: 2', 1, true) ~= nil",
      timeout = 10000,
      note = "M3: :LspDoctor startup counts the two attempts",
    },

    -- M4a lsc/lsC
    {
      lua = "vim.cmd('silent! tabonly | botright new | silent! only')",
      note = "close the report, a fresh window",
    },
    {
      lua = "vim.cmd.edit(vim.fn.fnameescape(_G.calls .. '/lua/calls/util.lua'))",
      note = "the single-package project",
    },
    {
      expect = "vim.fs.normalize(vim.api.nvim_buf_get_name(0)):find('/lua/calls/util.lua', 1, true) ~= nil",
      note = "util.lua of the single-package project is open",
    },
    {
      wait = "vim.fn.maparg('lsc', 'n') ~= ''",
      timeout = 60000,
      note = "lua_ls attached, lsp.nvim's keys are there",
    },
    { keys = "6G", note = "on function M.helper()" },
    { keys = "lsc", note = "lsc: who calls this" },
    {
      wait = "_G.qf():find('greet', 1, true) ~= nil",
      timeout = 30000,
      note = "M4a: lsc lists M.greet as the caller of M.helper (docmap.nvim's client, lua_ls has no call hierarchy)",
    },
    { lua = "vim.cmd('silent! cclose | silent! only'); vim.fn.setqflist({}, 'r')" },
    { lua = "vim.cmd.edit(vim.fn.fnameescape(_G.calls .. '/lua/calls/init.lua'))" },
    {
      wait = "vim.fn.maparg('lsC', 'n') ~= ''",
      timeout = 60000,
      note = "the keys are there",
    },
    { keys = "7G", note = "on function M.greet()" },
    { keys = "lsC", note = "lsC: what this calls" },
    {
      wait = "_G.qf():find('helper', 1, true) ~= nil",
      timeout = 30000,
      note = "M4a: lsC lists M.helper as what M.greet calls",
    },
    {
      expect = "_G.noted('scanning ') == 1",
      note = "the project was scanned once, for both keys",
    },

    -- lsc in a package of the monorepo (its git root has no lua/)
    { lua = "vim.cmd('silent! cclose | silent! only'); vim.fn.setqflist({}, 'r')" },
    { lua = "vim.cmd.edit(vim.fn.fnameescape(_G.root .. '/packages/alpha/lua/alpha/util.lua'))" },
    {
      wait = "vim.fn.maparg('lsc', 'n') ~= ''",
      timeout = 60000,
      note = "the keys are there",
    },
    { keys = "6G", note = "on function M.helper() of packages/alpha" },
    { keys = "lsc", note = "lsc: who calls this" },
    {
      wait = "_G.qf():find('use', 1, true) ~= nil",
      timeout = 30000,
      note = "lsc in a monorepo package lists M.use as the caller",
    },
    {
      expect = "_G.noted('scanning ' .. _G.root .. '/packages/alpha ') == 1 and _G.noted('could not install') == 0",
      note = "docmap.nvim scanned packages/alpha, the nearest directory with lua/, not the git root",
    },
    { lua = "vim.cmd('silent! cclose | silent! only')" },

    -- QW8 root scope
    { keys = "\\lsp", note = "<leader>lsp" },
    {
      wait = "_G.titles():find('LSP root scope (current: git)', 1, true) ~= nil",
      timeout = 5000,
      note = "QW8: <leader>lsp opens the root scope picker, git is the current scope",
    },
    { steady = 500, timeout = 5000 },
    { keys = "/path<CR><CR>", note = "pick path" },
    {
      wait = "require('lsp.core.root_scope').get() == 'path'",
      timeout = 5000,
      note = "QW8: the root scope is path",
    },
    { keys = ":Lsp root pick<CR>" },
    {
      wait = "_G.titles():find('LSP root scope (current: path)', 1, true) ~= nil",
      timeout = 5000,
      note = "QW8: :Lsp root pick opens the same picker, with the new scope",
    },
    { steady = 500, timeout = 5000 },
    { keys = "/git<CR><CR>", note = "pick git" },
    {
      wait = "require('lsp.core.root_scope').get() == 'git'",
      timeout = 5000,
      note = "QW8: back to git",
    },
  },
}
