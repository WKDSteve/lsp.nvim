-- The live checks A1, A2, A4, A6 and the TypeScript half of A8 of the lspsaga replacements (task
-- lsp.nvim/live-check-lspsaga-replacements) with the REAL tsserver, fzf-lua, fzf and gitsigns, on the example of the
-- report: `lsa` lists the server's actions beside a diff preview, `gra` on a selection offers "Extract function",
-- both apply what is picked; "Stage hunk" from the same window stages; the implementation marker follows its
-- interface while a line is typed above it, and after a change; `lsh`/`lsH` say which servers can.
-- No `feature`: no runner has these programs, and a skipped feature sheet is red under CI.
-- the lazy directory of the real user (the child's own stdpath is a sandbox): Windows or XDG
local LAZY =
  '(vim.env.LOCALAPPDATA and (vim.env.LOCALAPPDATA .. "/nvim-data/lazy/") or ((vim.env.HOME or "") .. "/.local/share/nvim/lazy/"))'

return {
  id = "lsp.lspsaga-real-tsserver",
  title = "lsp.nvim with the real tsserver and fzf-lua: lsa, gra, Stage hunk, the implementation marker",
  task = "lsp.nvim/live-check-lspsaga-replacements",
  engine = "rpc",
  sizes = { { rows = 40, cols = 180 } },
  requires = {
    {
      -- in WSL the one of Windows is on PATH too (/mnt/c): it cannot read the files of Linux
      lua = [[vim.fn.executable("typescript-language-server") == 1
        and not vim.fn.exepath("typescript-language-server"):find("^/mnt/")]],
      reason = "no typescript-language-server of this system on PATH",
    },
    { lua = [[vim.fn.executable("fzf") == 1]], reason = "the program fzf is not installed" },
    {
      lua = "vim.uv.fs_stat("
        .. LAZY
        .. [[ .. "fzf-lua") ~= nil and vim.uv.fs_stat(]]
        .. LAZY
        .. [[ .. "gitsigns.nvim") ~= nil]],
      reason = "fzf-lua or gitsigns.nvim is not in the lazy directory of this user",
    },
  },
  -- the first step loads the whole plugin: under full load that took longer than the default 10 s
  limits = { lua = 60000, wait = 10000 },
  steps = {
    {
      lua = "local lazy = "
        .. LAZY
        .. [[
      vim.opt.shortmess:append("I"); vim.o.laststatus = 0; vim.o.cmdheight = 2; vim.o.swapfile = false
      for _, n in ipairs({ "fzf-lua", "gitsigns.nvim" }) do vim.opt.rtp:append(lazy .. n) end
      vim.cmd("runtime! plugin/fzf-lua.lua")
      local root = vim.fs.normalize(vim.fn.tempname()) .. "-ts"
      vim.fn.mkdir(root, "p")
      root = vim.fs.normalize(vim.uv.fs_realpath(root))
      _G.root = root
      vim.fn.writefile({ '{ "compilerOptions": { "strict": true, "noUnusedLocals": true }, "files": ["total.ts", "repo.ts"] }' },
        root .. "/tsconfig.json")
      vim.fn.writefile({
        'import { join } from "./repo";', "",
        "export function total(a: number, b: number): number {",
        "  const x = a + 1;", "  const y = b * 2;", "  const sum = x + y;", "  return sum;", "}",
      }, root .. "/total.ts")
      vim.fn.writefile({
        "export interface Repo {", "  find(): void;", "}", "",
        "export class SqlRepo implements Repo {", "  find(): void {}", "}", "",
        "export function join(): void {}",
      }, root .. "/repo.ts")
      _G.git = function(...)
        local r = vim.system({ "git", "-C", root, "-c", "user.email=t@t", "-c", "user.name=t",
          "-c", "commit.gpgsign=false", "-c", "core.hooksPath=" .. root .. "/none", ... }, { text = true }):wait()
        assert(r.code == 0, r.stderr)
        return r.stdout
      end
      _G.git("init", "-q"); _G.git("add", "."); _G.git("commit", "-q", "-m", "init")
      vim.cmd.cd(vim.fn.fnameescape(root))
      require("lsp").setup({
        servers = { "ts_ls" },
        code_actions = { gitsigns = true },
        implement = { enable = true },
      })
      require("gitsigns").setup({})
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
      _G.closed = function() return vim.bo.filetype ~= "fzf" and vim.fn.mode() == "n" end
      _G.buf = function() return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n") end
      _G.markers = function()
        local ns = vim.api.nvim_get_namespaces()["lsp_nvim_implement"]
        local out = {}
        for _, m in ipairs(ns and vim.api.nvim_buf_get_extmarks(0, ns, 0, -1, { details = true }) or {}) do
          out[#out + 1] = (m[4].virt_text and m[4].virt_text[1][1] or "") .. "|"
            .. vim.api.nvim_buf_get_lines(0, m[2], m[2] + 1, false)[1]
        end
        return table.concat(out, "\n")
      end
      vim.cmd.edit("total.ts")]],
      note = "the example of the report in a git repository, the user's fzf-lua and gitsigns, ts_ls",
    },
    {
      wait = [[(function()
        local c = vim.lsp.get_clients({ bufnr = 0, name = "ts_ls" })[1]
        return c ~= nil and c.initialized and vim.fn.maparg("lsa", "n") ~= "" and #vim.diagnostic.get(0) > 0
      end)()]],
      timeout = 25000,
      note = "tsserver has read the project: it reports the unused import",
    },

    -- A1
    { input = "gglsa", note = "A1: lsa on line 1" },
    {
      wait = [[_G.fzf() and _G.on("Code actions>") and _G.on("Remove import from './repo'")]],
      timeout = 15000,
      note = "the fzf window lists the server's own actions",
    },
    { input = "Remove import" },
    {
      wait = [[_G.on("-import { join }")]],
      timeout = 10000,
      note = "beside them the diff of the action",
    },
    { input = "<CR>" },
    {
      wait = [[_G.closed() and _G.buf():find("import", 1, true) == nil]],
      timeout = 10000,
      note = "the chosen action is applied: the import is gone",
    },
    {
      expect = [[not vim.fn.execute("messages"):find("register_ui_select", 1, true)]],
      note = "no warning of fzf-lua about register_ui_select",
    },

    -- A2
    { lua = [[vim.fn.search("const x"); _G.first = vim.fn.line(".")]] },
    { input = "V2jgra", note = "A2: gra on the three const lines" },
    {
      wait = [[_G.fzf() and _G.on("Extract to function in module scope")]],
      timeout = 15000,
      note = "the list fits the selection: it offers the extraction",
    },
    { input = "Extract to function in module" },
    { input = "<CR>" },
    {
      wait = [[_G.closed() and _G.buf():find("function newFunction", 1, true) ~= nil]],
      timeout = 10000,
      note = "and applies it",
    },
    { lua = "vim.cmd('silent write')" },

    -- A4 in the fzf window
    {
      wait = [[(function() local h = require("gitsigns").get_hunks(0) return h ~= nil and #h > 0 end)()]],
      timeout = 10000,
      note = "gitsigns knows the hunks",
    },
    {
      lua = [[local h = require("gitsigns").get_hunks(0)[1]
      vim.api.nvim_win_set_cursor(0, { math.max(1, h.added.start), 0 })]],
    },
    { input = "lsa", note = "A4: lsa on a changed line" },
    {
      wait = [[_G.fzf() and _G.on("gitsigns: Stage hunk")]],
      timeout = 15000,
      note = "the same window offers the hunk action",
    },
    { input = "Stage hunk" },
    { input = "<CR>" },
    {
      wait = [[_G.closed() and _G.git("diff", "--cached", "--stat"):find("total.ts", 1, true) ~= nil]],
      timeout = 10000,
      note = "and stages the hunk",
    },

    -- A8, TypeScript
    { lua = [[vim.cmd("messages clear"); vim.fn.search("total")]] },
    { input = "lsh", note = "A8: lsh in a TypeScript file" },
    {
      wait = [[(function()
        local m = vim.fn.execute("messages")
        return m:find("gopls", 1, true) ~= nil and m:find("clangd", 1, true) ~= nil and m:find("jdtls", 1, true) ~= nil
      end)()]],
      timeout = 5000,
      note = "one sentence names the servers that have a type hierarchy",
    },

    -- A6
    {
      lua = [[vim.cmd("silent! only"); vim.cmd("edit! repo.ts")]],
      note = "A6: an interface with one class",
    },
    {
      wait = [[_G.markers() == " 1 impl|export interface Repo {"]],
      timeout = 15000,
      note = "the marker is on the interface",
    },
    {
      lua = [[_G.wrong = {}
      -- every redraw: a marker on any other line than an interface is a wrong one
      vim.api.nvim_set_decoration_provider(vim.api.nvim_create_namespace("sheet"), { on_start = function()
        for line in _G.markers():gmatch("[^\n]+") do
          if not line:find("|export interface ", 1, true) then _G.wrong[#_G.wrong + 1] = line end
        end
      end })]],
    },
    {
      input = "ggOconst a = 1;<CR>const b = 2;<CR>const c = 3;",
      note = "type lines above it, in Insert mode",
    },
    {
      wait = [[vim.fn.mode() == "i" and vim.api.nvim_get_current_line() == "const c = 3;"]],
      timeout = 5000,
    },
    {
      expect = [[_G.markers() == " 1 impl|export interface Repo {"]],
      note = "the marker went down with its line and was not taken away",
    },
    {
      input = "<Esc>Goexport class MemRepo implements Repo { find(): void {} }<Esc>",
      note = "a second class",
    },
    {
      wait = [[_G.markers() == " 2 impl|export interface Repo {"]],
      timeout = 15000,
      note = "the marker counts two",
    },
    {
      expect = [[#_G.wrong == 0 or error(table.concat(_G.wrong, ", "), 0)]],
      note = "and in no redraw was it on another line",
    },
  },
}
