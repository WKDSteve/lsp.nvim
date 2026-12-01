-- The real lua_ls behind lsp.nvim's commands (plugin roadmap testplan QW3 Z.156, QW7 Z.168, M6 Z.229, QW8 Z.181 and
-- M3 Z.206; task ALL/blaetter-fuer-den-plugin-roadmap-testplan-7-bloecke). A throwaway monorepo with two Lua packages
-- under packages/ and a project file `.nvim-lsp.json`:
-- * QW3: `:Lsp hints on` shows the inlay hints lua_ls sends for the buffer, `:Lsp hints off` takes them away
-- * QW7: `:checkhealth lsp` goes from configured to set up to the clients serving the buffer, lua_ls among them
-- * M6: `:Lsp status` names the preset and the project file that overrides it
-- * QW8: `:Lsp root add` offers the other package; picked, it becomes a workspace folder of the same client (no
--   restart), and lua_ls answers for a function that only that package defines
-- * M3: the server ended from outside (its pipe closed, no stop declared) comes back as a new client, the second
--   time later than the first (backoff); `:LspDoctor startup` counts the attempts
-- `:TypeDefPick` and `<leader>wos` need fzf-lua, which is not on the runtimepath here: they stay with the spec and a
-- person. A skip where lua-language-server is not on PATH.
local CLIENT = "vim.lsp.get_clients({ bufnr = 0, name = 'lua_ls' })[1]"

return {
  id = "lsp.lua-ls-live",
  feature = "lsp.servers",
  title = "lsp.nvim with the real lua_ls: hints, health, status, a second package as workspace folder, restart",
  task = "ALL/blaetter-fuer-den-plugin-roadmap-testplan-7-bloecke",
  engine = "rpc",
  sizes = { { rows = 30, cols = 120 } },
  requires = {
    {
      lua = "vim.fn.executable('lua-language-server') == 1",
      reason = "no lua-language-server on PATH",
    },
  },
  steps = {
    {
      lua = [[vim.opt.shortmess:append("I"); vim.o.laststatus = 0; vim.o.cmdheight = 6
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
      vim.fn.writefile({ "local M = {}", "", "function M.beta_only_marker()", "  return 1", "end", "", "return M" },
        root .. "/packages/beta/lua/beta/init.lua")
      vim.fn.writefile({ '{ "lightbulb": { "enable": false } }' }, root .. "/.nvim-lsp.json")
      vim.cmd.cd(vim.fn.fnameescape(root))
      require("lsp").setup({ servers = { "lua_ls" } })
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
        .. " if vim.fs.normalize(vim.uri_to_fname(f.uri)) == _G.root .. '/packages/beta' then return true end end"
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
  },
  manual = {
    ":TypeDefPick and <leader>wos open the same fzf-lua workspace symbols (fzf-lua installed)",
  },
}
