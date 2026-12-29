-- Feature sheet for the Markdown formatting (catalog `lsp.formatter`): `:MdFormat`, `:MdFormatPrettier` and the
-- buffer key `<leader>fm` take conform.nvim when it is there and the server of the buffer otherwise. Both are
-- stand-ins: the sheet proves who is asked for what, not what mdformat or Prettier do to a note.
return {
  id = "lsp.md-format",
  feature = "lsp.formatter",
  title = "lsp.nvim: :MdFormat, :MdFormatPrettier and <leader>fm format a note, with conform.nvim or through the server",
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
_G.write("note.md", { "*  one" })
      require("lsp").setup({ servers = { "lua_ls" } })
      vim.cmd.edit(vim.fn.fnameescape(root .. "/note.md"))
      vim.bo.filetype = "markdown"
      _G.S.start({
        name = "stub", bufnr = 0, root = root,
        capabilities = { documentFormattingProvider = true },
        handlers = { ["textDocument/formatting"] = function() return { { range = _G.S.range(0, 0, 3), newText = "- " } } end },
      })
      _G.ugly = function() vim.api.nvim_buf_set_lines(0, 0, -1, false, { "*  one" }) end]],
      note = "a note with an odd list marker, a stand-in server that formats it, no conform.nvim",
    },
    {
      wait = [[#vim.lsp.get_clients({ bufnr = 0, name = "stub" }) == 1]],
      timeout = 8000,
      note = "the server is attached",
    },
    { lua = [[_G.ugly()]], note = "the odd marker" },
    { keys = [[:MdFormat<CR>]], note = ":MdFormat" },
    {
      wait = [[_G.text() == "- one"]],
      timeout = 8000,
      note = "without conform.nvim the server formats it",
    },
    { lua = [[_G.ugly()]], note = "the odd marker" },
    { keys = [[:MdFormatPrettier<CR>]], note = ":MdFormatPrettier" },
    {
      wait = [[_G.text() == "- one"]],
      timeout = 8000,
      note = "without conform.nvim the server formats it",
    },
    { lua = [[_G.ugly()]], note = "the odd marker" },
    { keys = [[\fm]], note = "<leader>fm" },
    {
      wait = [[_G.text() == "- one"]],
      timeout = 8000,
      note = "without conform.nvim the server formats it",
    },
    {
      lua = [[package.loaded.conform = { format = function(o) _G.runs[#_G.runs + 1] = o.formatters or "configured" return true end }
      _G.runs = {}
      _G.ugly()]],
      note = "conform.nvim is there (a stand-in that notes what it is asked)",
    },
    { keys = [[:MdFormat<CR>]], note = ":MdFormat" },
    { keys = [[:MdFormatPrettier<CR>]], note = ":MdFormatPrettier" },
    { keys = [[\fm]], note = "<leader>fm" },
    {
      expect = [[_G.eq(_G.runs, { { "mdformat", "prettierd", "prettier" }, { "prettierd", "prettier" }, "configured" })]],
      note = "mdformat first, only Prettier, and what the user configured",
    },
    { expect = [[_G.eq(_G.text(), "*  one")]], note = "the server stays out of it" },
  },
  judge = {},
}
