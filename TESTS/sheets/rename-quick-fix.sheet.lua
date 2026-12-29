-- Feature sheet for the keys that change code through the server (catalog `lsp.code-actions`): `grn` and `<leader>rn`
-- ask for a name and rename the symbol in every file that uses it, `<leader>xa` offers the quick fixes for the
-- diagnostic of the cursor line. A cancelled question changes nothing. The server is an in-process stand-in
-- (TESTS/support/stub_server.lua); the questions are the editor's own.
return {
  id = "lsp.rename-quick-fix",
  feature = "lsp.code-actions",
  title = "lsp.nvim: grn and <leader>rn rename in every file, <leader>xa fixes the diagnostic of the line",
  engine = "rpc",
  sizes = { { rows = 24, cols = 100 } },
  prompts = "real",
  -- the first step loads the whole plugin: under full load that took longer than the default 10 s
  limits = { lua = 60000, wait = 10000 },
  steps = {
    {
      lua = [[vim.opt.shortmess:append("I"); vim.o.laststatus = 0
      vim.o.cmdheight = 3
      local root = vim.fs.normalize(vim.fn.tempname())
      vim.fn.mkdir(root .. "/lua", "p")
      -- the physical path: on macOS the temp folder is a symlink, and getcwd() reports the real one
      root = vim.fs.normalize(vim.uv.fs_realpath(root))
      _G.root = root
      _G.S = dofile(vim.fn.getcwd() .. "/TESTS/support/stub_server.lua")
      _G.write = function(name, lines) vim.fn.writefile(lines, root .. "/" .. name) end
      _G.disk = function(name) return table.concat(vim.fn.readfile(root .. "/" .. name), "|") end
      _G.text = function(name)
        local buf = name and vim.fn.bufnr(root .. "/" .. name) or 0
        return buf >= 0 and table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "|") or nil
      end
      _G.eq = function(got, want)
        if vim.deep_equal(got, want) then return true end
        error(("got %s, wanted %s"):format(vim.inspect(got), vim.inspect(want)), 0)
      end
      _G.said = function(text) return vim.fn.execute("messages"):find(text, 1, true) ~= nil end
      _G.on_screen = function(text)
        for row = 1, vim.o.lines do
          local cells = {}
          for col = 1, vim.o.columns do cells[col] = vim.fn.screenstring(row, col) end
          if table.concat(cells):find(text, 1, true) then return true end
        end
        return false
      end
_G.write("main.stubft", { "count = 1", "print(count)", "", "bad" })
      _G.write("other.stubft", { "use(count)" })
      require("lsp").setup({ servers = { "lua_ls" }, code_actions = { picker = "native" }, rename = { provider = "native" }, lightbulb = { enable = false } })
      vim.o.hidden = true
      vim.cmd.edit(vim.fn.fnameescape(root .. "/main.stubft"))
      vim.bo.filetype = "stubft"
      _G.uri = require("lsp.core.uri").from_bufnr(0)
      _G.asked = {}
      _G.client = _G.S.start({
        name = "stub", bufnr = 0, root = root,
        capabilities = { renameProvider = true, codeActionProvider = true },
        handlers = {
          ["textDocument/rename"] = function(p)
            _G.asked[#_G.asked + 1] = p.newName
            local function edit(line, from) return { range = _G.S.range(line, from, from + 5), newText = p.newName } end
            return { changes = {
              [_G.uri] = { edit(0, 0), edit(1, 6) },
              [require("lsp.core.uri").from_fname(root .. "/other.stubft")] = { edit(0, 4) },
            } }
          end,
          ["textDocument/codeAction"] = function(p)
            _G.context = p.context
            return { { title = "Spell it good", kind = "quickfix", edit = { changes = { [_G.uri] = { { range = _G.S.range(3, 0, 3), newText = "good" } } } } } }
          end,
        },
      })]],
      note = "two files that use count, a line with a mistake, a stand-in server that can rename and fix",
    },
    {
      wait = [[vim.lsp.get_clients({ bufnr = 0, name = "stub" })[1] ~= nil and vim.lsp.get_clients({ bufnr = 0, name = "stub" })[1].initialized]],
      timeout = 8000,
      note = "the server is attached",
    },
    { input = [[grn]], note = "grn on count" },
    {
      wait = [[vim.fn.mode() == "c" and vim.fn.getcmdline() == "count"]],
      timeout = 8000,
      note = "it asks for the new name, the old one is filled in",
    },
    { input = [[<C-u>total<CR>]], note = "another name" },
    {
      wait = [[_G.text() == "total = 1|print(total)||bad"]],
      timeout = 8000,
      note = "both places in this file have it",
    },
    {
      wait = [[_G.text("other.stubft") == "use(total)"]],
      timeout = 8000,
      note = "and the one in the other file",
    },
    { expect = [[_G.eq(_G.asked, { "total" })]], note = "the server was asked once" },
    {
      expect = [[_G.eq({ _G.disk("main.stubft"), _G.disk("other.stubft") }, { "count = 1|print(count)||bad", "use(count)" })]],
      note = "nothing is written yet",
    },
    { keys = [[:wall<CR>]], note = ":wall" },
    {
      expect = [[_G.eq({ _G.disk("main.stubft"), _G.disk("other.stubft") }, { "total = 1|print(total)||bad", "use(total)" })]],
      note = "both files have the new name",
    },
    { input = [[\rn]], note = "<leader>rn" },
    {
      wait = [[vim.fn.mode() == "c" and vim.fn.getcmdline() == "total"]],
      timeout = 8000,
      note = "the same question",
    },
    { input = [[<Esc>]], note = "<Esc>" },
    { steady = 400, note = "nothing more happens" },
    {
      expect = [[_G.eq({ _G.text(), #_G.asked, vim.fn.mode() }, { "total = 1|print(total)||bad", 1, "n" })]],
      note = "nothing is renamed, the server was not asked",
    },
    { keys = [[3Ggrn]], note = "grn on an empty line" },
    {
      expect = [[_G.said("no symbol under the cursor") and vim.fn.mode() == "n"]],
      note = "it says that there is no name",
    },
    { keys = [[4G\xa]], note = "<leader>xa on a line without a diagnostic" },
    {
      expect = [[_G.said("no LSP diagnostic on this line") and _G.context == nil]],
      note = "it says so, the server is not asked",
    },
    {
      lua = [[vim.lsp.handlers["textDocument/publishDiagnostics"](nil, {
        uri = _G.uri, diagnostics = { { range = _G.S.range(3, 0, 3), message = "spelled bad", severity = 1, code = "E7" } },
      }, { client_id = _G.client, method = "textDocument/publishDiagnostics" })]],
      note = "the server reports a mistake there",
    },
    {
      wait = [[#vim.diagnostic.get(0, { lnum = 3 }) == 1]],
      timeout = 8000,
      note = "the line has the diagnostic",
    },
    { input = [[\xa]], note = "<leader>xa" },
    { wait = [[_G.on_screen("Spell it good")]], timeout = 8000, note = "the fix is offered" },
    {
      expect = [[_G.eq({ _G.context.only, _G.context.diagnostics[1].code }, { { "quickfix" }, "E7" })]],
      note = "asked for were fixes for this diagnostic only",
    },
    {
      expect = [[_G.text():find("bad", 1, true) ~= nil]],
      note = "nothing is changed before the choice",
    },
    { input = [[<Esc>]], note = "<Esc>" },
    { steady = 400, note = "nothing more happens" },
    { expect = [[_G.text() == "total = 1|print(total)||bad"]], note = "the line is as it was" },
    { input = [[\xa]], note = "<leader>xa again" },
    { wait = [[_G.on_screen("Spell it good")]], timeout = 8000, note = "the fix is offered" },
    { input = [[1<CR>]], note = "the first one" },
    {
      wait = [[_G.text() == "total = 1|print(total)||good"]],
      timeout = 8000,
      note = "the mistake is fixed",
    },
    { keys = [[u]], note = "u" },
    { expect = [[_G.text() == "total = 1|print(total)||bad"]], note = "one undo takes it back" },
  },
  judge = {},
}
