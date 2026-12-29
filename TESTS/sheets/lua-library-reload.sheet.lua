-- Feature sheet for the library of lua_ls (catalog `lsp.servers`): a folder of types made while the editor is open
-- reaches the server with `:LuaLsReloadLibrary`; `:LuaLsSetProfile` changes how much is looked for. The server is an
-- in-process stand-in that notes the settings it is sent: what lua_ls does with them is for lua-ls-live.
return {
  id = "lsp.lua-library-reload",
  feature = "lsp.servers",
  title = "lsp.nvim: :LuaLsReloadLibrary sends lua_ls the types the project has now, :LuaLsSetProfile another choice",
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
_G.write("lua/mod.lua", { "return {}" })
      _G.write(".luarc.json", { "{}" })
      vim.env.LUA_LS_PROFILE = nil
      require("lsp").setup({ servers = { "lua_ls" } })
      -- the real one, where it is installed, must not start: the stand-in below has its name
      vim.lsp.enable("lua_ls", false)
      vim.cmd.edit(vim.fn.fnameescape(root .. "/lua/mod.lua"))
      vim.bo.filetype = "lua"
      _G.told = {}
      -- whether the library of the last settings the server was sent has `path`
      _G.has = function(path)
        for known in pairs(_G.told[#_G.told].settings.Lua.workspace.library) do
          if vim.fs.normalize(known) == _G.root .. "/" .. path then return true end
        end
        return false
      end]],
      note = "a Lua project, no server yet",
    },
    { keys = [[:LuaLsReloadLibrary<CR>]], note = ":LuaLsReloadLibrary" },
    {
      expect = [[_G.said("lua_ls not attached to current buffer")]],
      note = "it says that there is no server",
    },
    {
      lua = [[local cmd = _G.S.cmd({ name = "lua_ls" })
      vim.lsp.start({
        name = "lua_ls", root_dir = _G.root, settings = { Lua = { workspace = { library = {} } } },
        cmd = function(dispatchers)
          local srv = cmd(dispatchers)
          local notify = srv.notify
          srv.notify = function(method, params)
            if method == "workspace/didChangeConfiguration" then _G.told[#_G.told + 1] = vim.deepcopy(params) end
            return notify(method, params)
          end
          return srv
        end,
      }, { bufnr = 0 })]],
      note = "a stand-in for lua_ls that notes the settings it is sent",
    },
    {
      wait = [[(vim.lsp.get_clients({ bufnr = 0, name = "lua_ls" })[1] or {}).initialized == true]],
      timeout = 8000,
      note = "it is attached",
    },
    { lua = [[vim.cmd("messages clear") _G.told = {}]], note = "the messages are cleared" },
    { keys = [[:LuaLsReloadLibrary<CR>]], note = ":LuaLsReloadLibrary" },
    {
      wait = [[_G.said("Reloaded lua_ls workspace library")]],
      timeout = 8000,
      note = "it says how many paths there are",
    },
    {
      expect = [[_G.eq({ #_G.told, _G.has("lua/@types") }, { 1, false })]],
      note = "the server was sent a library, without types of the project",
    },
    {
      lua = [[vim.fn.mkdir(_G.root .. "/lua/@types", "p") _G.write("lua/@types/init.lua", { "---@class Late" })]],
      note = "the project gets a folder of types",
    },
    { keys = [[:LuaLsReloadLibrary<CR>]], note = ":LuaLsReloadLibrary" },
    { wait = [[#_G.told == 2]], timeout = 8000, note = "the server is told again" },
    { expect = [[_G.has("lua/@types")]], note = "now the folder is in the library" },
    {
      keys = [[:LuaLsSetProfile nonsense<CR>]],
      note = ":LuaLsSetProfile with a name that does not exist",
    },
    { wait = [[#_G.told == 3]], timeout = 8000, note = "the server is told" },
    {
      expect = [[_G.said("Unknown profile 'nonsense'") and _G.eq(vim.env.LUA_LS_PROFILE, "normal")]],
      note = "it says so and takes normal",
    },
    { keys = [[:LuaLsSetProfile minimal<CR>]], note = ":LuaLsSetProfile minimal" },
    {
      wait = [[_G.said("Switched to profile: minimal")]],
      timeout = 8000,
      note = "it has switched",
    },
    { expect = [[_G.eq(#_G.told, 4)]], note = "and told the server" },
  },
  judge = {},
}
