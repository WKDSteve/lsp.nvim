-- Feature sheet for starting servers by hand (catalog `lsp.restart`): `:Lsp start <server>` starts one, `:Lsp recover`
-- the ones that should run on the buffer and do not, `:Lsp force-restart <server>` ends one and brings it back on
-- every file it was on. The servers are in-process stand-ins (TESTS/support/stub_server.lua).
return {
  id = "lsp.start-recover",
  feature = "lsp.restart",
  title = "lsp.nvim: :Lsp start, :Lsp recover and :Lsp force-restart start what is missing and leave the rest alone",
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
_G.write("one.stubft", { "1" })
      _G.write("two.stubft", { "2" })
      require("lsp").setup({ servers = { "lua_ls" } })
      vim.o.hidden = true
      for _, name in ipairs({ "stub_one", "stub_two" }) do
        vim.lsp.config(name, { cmd = _G.S.cmd({ name = name }), filetypes = { "stubft" }, root_markers = { "one.stubft" } })
      end
      vim.filetype.add({ extension = { stubft = "stubft" } })
      vim.cmd.edit(vim.fn.fnameescape(root .. "/two.stubft"))
      vim.cmd.edit(vim.fn.fnameescape(root .. "/one.stubft"))
      vim.lsp.enable({ "stub_one", "stub_two" })
      -- every running server has the project as its root, as from Neovim itself
      _G.rooted = function()
        for _, c in ipairs(vim.lsp.get_clients()) do
          if c.name:find("^stub_") then _G.eq({ c.name, vim.fs.normalize(c.root_dir or "no root") }, { c.name, root }) end
        end
        return true
      end
      _G.ids = function(name, file)
        return vim.tbl_map(function(c) return c.id end, vim.lsp.get_clients({ name = name, bufnr = vim.fn.bufnr(root .. "/" .. (file or "one.stubft")) }))
      end]],
      note = "two files, two servers for them (stand-ins)",
    },
    {
      wait = [[#_G.ids("stub_one") == 1 and #_G.ids("stub_two") == 1 and #_G.ids("stub_one", "two.stubft") == 1]],
      timeout = 8000,
      note = "both run on both files",
    },
    { keys = [[:Lsp stop<CR>]], note = ":Lsp stop" },
    {
      wait = [[#_G.ids("stub_one") == 0 and #_G.ids("stub_two") == 0]],
      timeout = 8000,
      note = "none runs",
    },
    { keys = [[:Lsp start stub_one<CR>]], note = ":Lsp start stub_one" },
    { wait = [[#_G.ids("stub_one") == 1]], timeout = 8000, note = "it runs on this buffer" },
    {
      expect = [[_G.eq(#_G.ids("stub_two"), 0) and _G.rooted()]],
      note = "and no other, on the project",
    },
    { keys = [[:Lsp start stub_one<CR>]], note = ":Lsp start stub_one again" },
    {
      wait = [[_G.said("'stub_one' already running")]],
      timeout = 8000,
      note = "it says that it is running",
    },
    { expect = [[_G.eq(#_G.ids("stub_one"), 1)]], note = "there is one of it" },
    {
      lua = [[pcall(vim.cmd, "Lsp start stub_none")]],
      note = ":Lsp start with a name nobody registered",
    },
    { wait = [[_G.said("stub_none")]], timeout = 8000, note = "it says so" },
    {
      lua = [[vim.cmd("messages clear") _G.first = _G.ids("stub_one")[1] ]],
      note = "the messages are cleared",
    },
    { keys = [[:Lsp recover<CR>]], note = ":Lsp recover" },
    { wait = [[#_G.ids("stub_two") == 1]], timeout = 8000, note = "the missing one is started" },
    {
      expect = [[_G.said("starting 1 server(s)") and _G.eq(_G.ids("stub_one"), { _G.first })]],
      note = "only this one: the other is the same as before",
    },
    {
      wait = [[_G.said("'stub_two' started successfully")]],
      timeout = 8000,
      note = "it says that it runs",
    },
    { expect = [[_G.rooted()]], note = "on the project" },
    { keys = [[:Lsp recover<CR>]], note = ":Lsp recover again" },
    {
      wait = [[_G.said("All expected LSP servers are running")]],
      timeout = 8000,
      note = "nothing is missing",
    },
    {
      lua = [[vim.cmd("messages clear")
      vim.lsp.buf_attach_client(vim.fn.bufnr(_G.root .. "/two.stubft"), _G.first)
      _G.second = _G.ids("stub_two")[1] ]],
      note = "the first server is on the other file, too",
    },
    { keys = [[:Lsp force-restart stub_one<CR>]], note = ":Lsp force-restart stub_one" },
    {
      wait = [[#_G.ids("stub_one") == 1 and _G.ids("stub_one")[1] ~= _G.first]],
      timeout = 8000,
      note = "another one runs here",
    },
    {
      wait = [[vim.deep_equal(_G.ids("stub_one", "two.stubft"), _G.ids("stub_one"))]],
      timeout = 8000,
      note = "it is on the other file again",
    },
    {
      wait = [[_G.said("'stub_one' started successfully")]],
      timeout = 8000,
      note = "it says that it runs",
    },
    {
      expect = [[_G.eq({ vim.lsp.get_client_by_id(_G.first) == nil, _G.ids("stub_two") }, { true, { _G.second } }) and _G.rooted()]],
      note = "the old one is gone, the second server was left alone, both are on the project",
    },
    { keys = [[:Lsp restart stub_two<CR>]], note = ":Lsp restart stub_two" },
    {
      wait = [[#_G.ids("stub_two") == 1 and _G.ids("stub_two")[1] ~= _G.second]],
      timeout = 8000,
      note = "another one runs",
    },
    { expect = [[_G.rooted()]], note = "on the project, too" },
    {
      lua = [[vim.cmd("messages clear")
      vim.lsp.config("stub_gone", {
        cmd = function() error("not installed", 0) end,
        executable_probe = function() return nil, "stub-gone-server" end,
        filetypes = { "stubft" }, root_markers = { "one.stubft" } })
      pcall(vim.lsp.enable, "stub_gone")
      vim.cmd("messages clear")]],
      note = "a third server whose program is not installed, on for this filetype",
    },
    { keys = [[:Lsp recover<CR>]], note = ":Lsp recover" },
    {
      wait = [[_G.said("Cannot start 'stub_gone': executable 'stub-gone-server' not found")]],
      timeout = 8000,
      note = "it names the server that cannot start",
    },
    {
      expect = [[_G.eq({ #_G.ids("stub_one"), #_G.ids("stub_two"), #_G.ids("stub_gone") }, { 1, 1, 0 })]],
      note = "the others go on",
    },
  },
  judge = {},
}
