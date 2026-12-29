-- What `:LintAndFormat` leaves in the file and in the buffer (task lsp.nvim/abnahme-prozess-features-mit-den-echten-
-- programmen-eslint-d, first point), on every machine: eslint_d and prettier are Lua functions of the sheet, put in the
-- place of lib.nvim's `spawn_capture`, that rewrite the file as the tools do. No program starts, so there is no `.cmd`
-- stand-in on Windows either. lsp.lint-and-format checks the command lines, lsp.lint-and-format-real the real tools.
-- No `feature` (`lsp.lint-and-format` has it).
-- DRAFT (2026-12-25): never run yet.
return {
  id = "lsp.lint-and-format-effect",
  title = "lsp.nvim: :LintAndFormat brings the changes of both tools into the file and the buffer",
  task = "lsp.nvim/abnahme-prozess-features-mit-den-echten-programmen-eslint-d",
  engine = "rpc",
  sizes = { { rows = 24, cols = 100 } },
  -- the first step loads the whole plugin: under full load that took longer than the default 10 s
  limits = { lua = 60000, wait = 10000 },
  steps = {
    {
      lua = [[vim.opt.shortmess:append("I"); vim.o.laststatus = 0; vim.o.swapfile = false
      _G.NOTES = {}
      vim.notify = function(msg) _G.NOTES[#_G.NOTES + 1] = tostring(msg) end
      _G.said = function(text) return table.concat(_G.NOTES, "\n"):find(text, 1, true) ~= nil end

      -- the two tools: each rewrites the file it is given and answers with an exit code and its stdout
      local function rewrite(path, change)
        vim.fn.writefile(vim.tbl_map(change, vim.fn.readfile(path)), path)
      end
      _G.LEFT = 0 -- 1: eslint has fixed what it can and reports a problem that is left
      local tools = {
        ["sheet-eslint_d"] = function(path)
          rewrite(path, function(line) return (line:gsub("^var ", "const ")) end)
          return _G.LEFT, _G.LEFT == 1 and "1 problem left" or ""
        end,
        ["sheet-prettier"] = function(path)
          rewrite(path, function(line)
            line = line:gsub("%[ ", "["):gsub(" %]", "]"):gsub(",(%S)", ", %1"):gsub('"', "'")
            return line .. ";"
          end)
          return 0, ""
        end,
      }
      local name = "lib.nvim.cross.uv.spawn_capture"
      for _, user in ipairs({ "eslint.fix", "prettier.format" }) do
        assert(package.loaded["lsp.tools.eslint_prettier." .. user] == nil, user .. " has spawn_capture already")
      end
      local real = require(name)
      _G.CALLS = {}
      package.loaded[name] = function(argv, opts, on_done)
        local program = argv[1]
        local tool = tools[program]
        if not tool then return real(argv, opts, on_done) end
        _G.CALLS[#_G.CALLS + 1] = { program, argv[2], vim.fs.normalize(argv[3]), vim.fs.normalize(opts.cwd) }
        vim.defer_fn(function()
          local code, stdout = tool(argv[3])
          on_done({ ok = code == 0, code = code, signal = 0, stdout = stdout, stderr = "", timed_out = false })
        end, 50)
      end

      local root = vim.fs.normalize(vim.fn.tempname())
      vim.fn.mkdir(root .. "/src", "p")
      -- the physical path: on macOS the temp folder is a symlink, and getcwd() reports the real one
      _G.root = vim.fs.normalize(vim.uv.fs_realpath(root))
      vim.fn.writefile({ "export default [];" }, _G.root .. "/eslint.config.mjs")
      vim.fn.writefile({ "{}" }, _G.root .. "/.prettierrc")
      for _, file in ipairs({ "app", "left" }) do
        vim.fn.writefile({ "var answer = 42", 'export const list = [ answer,"x" ]' }, _G.root .. "/src/" .. file .. ".ts")
      end
      _G.want = { "const answer = 42;", "export const list = [answer, 'x'];" }
      _G.on_disk = function(file) return vim.fn.readfile(_G.root .. "/src/" .. file .. ".ts") end
      _G.in_buffer = function() return vim.api.nvim_buf_get_lines(0, 0, -1, false) end

      require("lsp").setup({ servers = { "lua_ls" } })
      require("lsp.tools.eslint_prettier.eslint").set_eslint_bin("sheet-eslint_d")
      require("lsp.tools.eslint_prettier.prettier").set_prettier_bin("sheet-prettier")
      vim.cmd.cd(vim.fn.fnameescape(_G.root))]],
      note = "a project with an eslint and a prettier config, both tools are Lua functions; a user with lua_ls only",
    },

    { keys = ":edit src/app.ts<CR>", note = "open the source file" },
    { keys = ":LintAndFormat<CR>", note = "lint and format it" },
    { wait = [[_G.said("prettier: formatted")]], timeout = 8000, note = "both have run" },
    { expect = [[_G.said("eslint_d: fixed")]], note = "eslint_d says it fixed the file" },
    {
      expect = [[vim.deep_equal(_G.CALLS, {
        { "sheet-eslint_d", "--fix", _G.root .. "/src/app.ts", _G.root },
        { "sheet-prettier", "--write", _G.root .. "/src/app.ts", _G.root },
      }) or error(vim.inspect(_G.CALLS), 0)]],
      note = "eslint_d first, prettier after it, each once, from the project root",
    },
    {
      expect = [[vim.deep_equal(_G.on_disk("app"), _G.want) or error(vim.inspect(_G.on_disk("app")), 0)]],
      note = "on disk: the change of eslint_d and the format of prettier",
    },
    {
      wait = [[vim.deep_equal(_G.in_buffer(), _G.want) and not vim.bo.modified]],
      note = "and both are in the buffer, which is not modified",
    },

    { lua = "_G.LEFT, _G.NOTES, _G.CALLS = 1, {}, {}", note = "eslint_d will leave a problem" },
    { keys = ":edit src/left.ts<CR>", note = "another file" },
    { keys = ":LintAndFormat<CR>" },
    {
      wait = [[_G.said("prettier: formatted")]],
      timeout = 8000,
      note = "prettier runs all the same",
    },
    {
      expect = [[_G.said("1 problem left") and not _G.said("eslint_d: fixed")]],
      note = "what eslint_d reports is said, not that all is fixed",
    },
    {
      wait = [[vim.deep_equal(_G.on_disk("left"), _G.want) and vim.deep_equal(_G.in_buffer(), _G.want)]],
      note = "what it could fix is kept, on disk and in the buffer",
    },
  },
}
