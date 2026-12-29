-- Feature sheet for the formatter (catalog `lsp.formatter`): `<leader>ft`, `<leader>fl` and `:Lsp format` format the
-- buffer once and write nothing; `<leader>tft` and `:Lsp format on|off` switch format-on-save, which decides what
-- `:write` puts into the file. No conform.nvim here, so the way through the server is the one that is taken; the
-- server is an in-process stand-in (TESTS/support/stub_server.lua).
return {
  id = "lsp.format-keys",
  feature = "lsp.formatter",
  title = "lsp.nvim: the format keys and :Lsp format change the buffer, format-on-save the file, and only while it is on",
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
_G.write("main.stubft", { "a=1", "b=2" })
      _G.write("plain.txt", { "a=1" })
      require("lsp").setup({ servers = { "lua_ls" }, formatter = { on_save = false } })
      vim.o.hidden = true
      vim.cmd.edit(vim.fn.fnameescape(root .. "/main.stubft"))
      vim.bo.filetype = "stubft"
      _G.runs = 0
      _G.formatting = function(p)
        _G.runs = _G.runs + 1
        local edits = {}
        for i, line in ipairs(vim.api.nvim_buf_get_lines(require("lsp.core.uri").to_bufnr(p.textDocument.uri), 0, -1, false)) do
          local at = line:find("%w=%w")
          if at then edits[#edits + 1] = { range = _G.S.range(i - 1, at, at + 1), newText = " = " } end
        end
        return edits
      end
      _G.S.start({
        name = "stub", bufnr = 0, root = root,
        capabilities = { documentFormattingProvider = true },
        handlers = { ["textDocument/formatting"] = _G.formatting },
      })
      _G.ugly = function() vim.api.nvim_buf_set_lines(0, 0, -1, false, { "a=1", "b=2" }) _G.runs = 0 end]],
      note = "a file without blanks around its =, a stand-in server that puts them there, format-on-save off",
    },
    {
      wait = [[#vim.lsp.get_clients({ bufnr = 0, name = "stub" }) == 1]],
      timeout = 8000,
      note = "the server is attached",
    },
    { lua = [[_G.ugly()]], note = "without blanks" },
    { keys = [[\ft]], note = "<leader>ft" },
    { wait = [[_G.text() == "a = 1|b = 2"]], timeout = 8000, note = "the buffer is formatted" },
    {
      expect = [[_G.eq({ _G.runs, _G.disk("main.stubft") }, { 1, "a=1|b=2" })]],
      note = "the server was asked once, the file is not written",
    },
    { lua = [[_G.ugly()]], note = "without blanks" },
    { keys = [[\fl]], note = "<leader>fl" },
    { wait = [[_G.text() == "a = 1|b = 2"]], timeout = 8000, note = "the buffer is formatted" },
    {
      expect = [[_G.eq({ _G.runs, _G.disk("main.stubft") }, { 1, "a=1|b=2" })]],
      note = "the server was asked once, the file is not written",
    },
    { lua = [[_G.ugly()]], note = "without blanks" },
    { keys = [[:Lsp format<CR>]], note = ":Lsp format" },
    { wait = [[_G.text() == "a = 1|b = 2"]], timeout = 8000, note = "the buffer is formatted" },
    {
      expect = [[_G.eq({ _G.runs, _G.disk("main.stubft") }, { 1, "a=1|b=2" })]],
      note = "the server was asked once, the file is not written",
    },
    { lua = [[_G.ugly()]], note = "without blanks" },
    { keys = [[:write<CR>]], note = ":write" },
    {
      expect = [[_G.eq({ _G.disk("main.stubft"), _G.runs }, { "a=1|b=2", 0 })]],
      note = "format-on-save is off: written as it is",
    },
    { keys = [[\tft]], note = "<leader>tft: on" },
    { keys = [[:Lsp format status<CR>]], note = ":Lsp format status" },
    { expect = [[_G.said("format-on-save: on")]], note = "it says on" },
    { keys = [[:write<CR>]], note = ":write" },
    {
      expect = [[_G.eq({ _G.disk("main.stubft"), _G.text(), _G.runs }, { "a = 1|b = 2", "a = 1|b = 2", 1 })]],
      note = "formatted before it was written",
    },
    { lua = [[vim.cmd("messages clear") _G.ugly()]], note = "without blanks" },
    { keys = [[\tft]], note = "<leader>tft: off" },
    { keys = [[:write<CR>]], note = ":write" },
    {
      expect = [[_G.eq({ _G.disk("main.stubft"), _G.runs }, { "a=1|b=2", 0 })]],
      note = "written as it is",
    },
    { keys = [[:Lsp format on<CR>]], note = ":Lsp format on" },
    { keys = [[:write<CR>]], note = ":write" },
    { expect = [[_G.eq(_G.disk("main.stubft"), "a = 1|b = 2")]], note = "formatted" },
    { keys = [[:Lsp format off<CR>]], note = ":Lsp format off" },
    { lua = [[_G.ugly()]], note = "without blanks" },
    { keys = [[:write<CR>]], note = ":write" },
    { keys = [[:Lsp format status<CR>]], note = ":Lsp format status" },
    {
      expect = [[_G.said("format-on-save: off") and _G.eq(_G.disk("main.stubft"), "a=1|b=2")]],
      note = "written as it is, and it says off",
    },
    {
      lua = [[vim.cmd.edit(vim.fn.fnameescape(_G.root .. "/plain.txt"))]],
      note = "a file without a server",
    },
    { keys = [[\ft]], note = "<leader>ft" },
    { expect = [[_G.eq({ _G.text(), _G.runs }, { "a=1", 0 })]], note = "nothing is changed" },
  },
  judge = {},
}
