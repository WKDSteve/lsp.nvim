-- The Go half of A8 and A10 of the lspsaga replacements (task lsp.nvim/live-check-lspsaga-replacements), and what
-- `:LspStopHere` leaves behind, with the REAL gopls, lua_ls and tsserver: `lsh`/`lsH` on a Go type list its super-
-- and subtypes in fzf-lua's window; on a text file of a git repository nothing is running and there is no winbar; on
-- a Lua file the counts are the real servers; after the stop none of the started server processes is left.
-- No `feature`: no runner has these programs, and a skipped feature sheet is red under CI.
local LAZY =
  '(vim.env.LOCALAPPDATA and (vim.env.LOCALAPPDATA .. "/nvim-data/lazy/") or ((vim.env.HOME or "") .. "/.local/share/nvim/lazy/"))'

return {
  id = "lsp.lspsaga-real-gopls-stop",
  title = "lsp.nvim with the real gopls, lua_ls and tsserver: lsh/lsH, restart and stop count them, no process stays",
  task = "lsp.nvim/live-check-lspsaga-replacements",
  engine = "rpc",
  sizes = { { rows = 40, cols = 180 } },
  requires = {
    {
      lua = [[vim.fn.executable("gopls") == 1 and vim.fn.executable("go") == 1]],
      reason = "gopls or go is not on PATH",
    },
    {
      lua = [[vim.fn.executable("lua-language-server") == 1 and vim.fn.executable("typescript-language-server") == 1
        and not vim.fn.exepath("typescript-language-server"):find("^/mnt/")]],
      reason = "lua-language-server or typescript-language-server is not on PATH",
    },
    {
      lua = [[vim.fn.executable("fzf") == 1 and vim.uv.fs_stat(]]
        .. LAZY
        .. [[ .. "fzf-lua") ~= nil]],
      reason = "fzf, or fzf-lua in the lazy directory of this user, is missing",
    },
  },
  -- the first step loads the whole plugin: under full load that took longer than the default 10 s
  limits = { lua = 60000, wait = 10000 },
  steps = {
    {
      lua = "vim.opt.rtp:append("
        .. LAZY
        .. [[ .. "fzf-lua")
      vim.opt.shortmess:append("I"); vim.o.laststatus = 0; vim.o.cmdheight = 2; vim.o.swapfile = false
      vim.cmd("runtime! plugin/fzf-lua.lua")
      local root = vim.fs.normalize(vim.fn.tempname()) .. "-go"
      vim.fn.mkdir(root, "p")
      assert(vim.system({ "git", "init", "-q", root }):wait().code == 0)
      root = vim.fs.normalize(vim.uv.fs_realpath(root))
      vim.fn.writefile({ "module shapes", "", "go 1.21" }, root .. "/go.mod")
      vim.fn.writefile({ "package shapes", "", "type Shape interface{ Area() float64 }", "",
        "type Square struct{ side float64 }", "", "func (s Square) Area() float64 { return s.side * s.side }", "",
        "type Sized interface{ Area() float64 }", "", "type Circle struct{ r float64 }", "",
        "func (c Circle) Area() float64 { return c.r }" },
        root .. "/shapes.go")
      vim.fn.writefile({ "plain" }, root .. "/note.txt")
      vim.fn.writefile({ "local M = {}", "function M.f() return 1 end", "return M" }, root .. "/mod.lua")
      vim.fn.writefile({ "{}" }, root .. "/.luarc.json")
      vim.fn.writefile({ "{}" }, root .. "/tsconfig.json")
      vim.fn.writefile({ "export const a = 1;" }, root .. "/a.ts")
      vim.cmd.cd(vim.fn.fnameescape(root))
      require("lsp").setup({ servers = { "gopls", "lua_ls", "ts_ls" } })
      _G.screen = function()
        local out = {}
        for r = 1, vim.o.lines do
          local row = {}
          for c = 1, vim.o.columns do row[c] = vim.fn.screenstring(r, c) end
          out[r] = table.concat(row)
        end
        return table.concat(out, "\n")
      end
      _G.on = function(text) return _G.screen():find(text, 1, true) ~= nil end
      _G.fzf = function() return vim.bo.filetype == "fzf" and vim.fn.mode() == "t" end
      _G.up = function(name)
        local c = vim.lsp.get_clients({ bufnr = 0, name = name })[1]
        return c ~= nil and c.initialized == true
      end
      -- every process below this editor but its own (the console host on Windows)
      local own = {}
      _G.procs = function()
        local out = {}
        local function walk(pid)
          for _, p in ipairs(vim.api.nvim_get_proc_children(pid)) do
            if not own[p] then out[#out + 1] = p end
            walk(p)
          end
        end
        walk(vim.uv.os_getpid())
        return out
      end
      for _, p in ipairs(_G.procs()) do own[p] = true end
      vim.cmd.edit("shapes.go")]],
      note = "a repository with a Go, a Lua, a TypeScript and a text file",
    },
    {
      wait = [[_G.up("gopls") and vim.fn.maparg("lsh", "n") ~= ""]],
      timeout = 25000,
      note = "gopls serves the file",
    },
    { input = "5G0w" },
    {
      lua = [[local params = vim.lsp.util.make_position_params(0, "utf-16")
      vim.lsp.get_clients({ bufnr = 0, name = "gopls" })[1]:request("textDocument/prepareTypeHierarchy", params,
        function(_, result) _G.loaded = result ~= nil end)]],
    },
    {
      wait = "_G.loaded == true",
      timeout = 60000,
      note = "gopls has loaded the package: it knows the type",
    },
    { input = "lsh", note = "A8: lsh on Square" },
    {
      wait = [[_G.fzf() and _G.on("shapes.go:3") and _G.on("shapes.go:9")]],
      timeout = 20000,
      note = "the window lists the two interfaces it implements (a single one would be opened at once)",
    },
    { input = "<Esc>" },
    { wait = [[vim.bo.filetype == "go" and vim.fn.mode() == "n"]], timeout = 5000 },
    { input = "3G0wlsH", note = "lsH on Shape" },
    {
      wait = [[_G.fzf() and _G.on("shapes.go:5") and _G.on("shapes.go:11")]],
      timeout = 20000,
      note = "the window lists the two types that implement it",
    },
    { input = "<Esc>" },
    { wait = [[vim.bo.filetype == "go" and vim.fn.mode() == "n"]], timeout = 5000 },

    { lua = [[vim.cmd("messages clear"); vim.cmd.edit("note.txt")]], note = "A10: the text file" },
    { input = ":LspRestartHere<CR>" },
    {
      wait = [[vim.fn.execute("messages"):find("No LSP clients to restart", 1, true) ~= nil]],
      timeout = 5000,
    },
    { input = ":LspStopHere<CR>" },
    {
      wait = [[vim.fn.execute("messages"):find("No LSP clients running", 1, true) ~= nil]],
      timeout = 5000,
    },
    { expect = [[vim.wo.winbar == ""]], note = "nothing to restart or stop, no winbar" },

    { lua = [[vim.cmd("messages clear"); vim.cmd.edit("mod.lua")]], note = "the Lua file" },
    {
      wait = [[_G.up("lua_ls") and vim.wo.winbar ~= ""]],
      timeout = 25000,
      note = "lua_ls and the winbar",
    },
    { input = ":LspRestartHere<CR>" },
    {
      wait = [[vim.fn.execute("messages"):find("Restarted 1/1", 1, true) ~= nil and _G.up("lua_ls")]],
      timeout = 25000,
      note = "one real server, one counted; it is back",
    },
    { expect = [[vim.wo.winbar ~= ""]], note = "the winbar stays" },

    { lua = [[vim.cmd.edit("a.ts")]], note = "and the TypeScript file" },
    { wait = [[_G.up("ts_ls")]], timeout = 25000 },
    { lua = "_G.running = _G.procs()" },
    { expect = "#_G.running >= 3", note = "the three servers run as processes of this editor" },
    { input = ":LspStopHere<CR>", note = "stop them, file by file" },
    { wait = [[#vim.lsp.get_clients({ name = "ts_ls" }) == 0]], timeout = 10000 },
    { lua = [[vim.cmd.buffer("mod.lua")]] },
    { input = ":LspStopHere<CR>" },
    { wait = [[#vim.lsp.get_clients({ name = "lua_ls" }) == 0]], timeout = 10000 },
    { lua = [[vim.cmd.buffer("shapes.go")]] },
    { input = ":LspStopHere<CR>" },
    { wait = [[#vim.lsp.get_clients({ name = "gopls" }) == 0]], timeout = 10000 },
    {
      wait = [[(function()
        for _, pid in ipairs(_G.running) do
          if vim.api.nvim_get_proc(pid) ~= nil then return false end
        end
        return true
      end)()]],
      timeout = 10000,
      note = "none of their processes is left, nor one they had started",
    },
  },
}
