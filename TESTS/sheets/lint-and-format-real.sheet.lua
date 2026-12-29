-- `:LintAndFormat` with the REAL eslint_d and prettier (task lsp.nvim/abnahme-prozess-features-mit-den-echten-
-- programmen-eslint-d, first point). lsp.lint-and-format checks what is run against stand-ins, lsp.lint-and-format-
-- effect what reaches the buffer (tools in Lua); here both tools rewrite a TypeScript file: `eslint_d --fix` turns
-- `var` into `const`, `prettier --write` formats what eslint left, and both changes are in the buffer and on disk. On
-- Windows both are npm shims (`eslint_d.cmd`): "failed to spawn" would show here. The rules need no plugin and no TypeScript parser (the file is plain JavaScript in a .ts), so eslint_d takes
-- the eslint it brings along; nothing is installed or fetched.
-- eslint_d leaves a server running, whose working directory is the temp folder (Windows cannot remove it then): the
-- last step stops it, and after a red step ESLINT_D_PPID ends it with this child editor. From 15.1 on a server belongs
-- to one folder; an older one is shared, and stopping it would stop the user's, so eslint_d has to be 15.1 or newer.
-- It also belongs to one environment (15.1 hashes all of it): the sheet starts and stops it through `spawn_capture`, as
-- the command does. `vim.system` adds $NVIM, which would be another server.
-- The server is started before the command: eslint_d gives up after 2 s, which a cold start can exceed.
-- Without the two programs the sheet ends n/a with the reason. No `feature`: no runner has them, and a skipped feature
-- sheet is red under CI.
-- DRAFT (2026-12-25): never run yet.
return {
  id = "lsp.lint-and-format-real",
  title = "lsp.nvim: :LintAndFormat with the real eslint_d and prettier fixes and formats a TypeScript file",
  task = "lsp.nvim/abnahme-prozess-features-mit-den-echten-programmen-eslint-d",
  engine = "rpc",
  sizes = { { rows = 24, cols = 100 } },
  requires = {
    -- asked the way the command does (absolute PATH entries, then Mason), so a tool it would not find is a skip, not a
    -- red sheet; in WSL the one of Windows is on PATH too (/mnt/c): it cannot read the files of Linux
    {
      lua = [[(function()
        local bin = require("lsp.tools.eslint_prettier.eslint").get_eslint_bin()
        if not bin or bin:find("^/mnt/") then return false end
        -- the version from the package the script belongs to: nothing is started for it
        local argv = require("lsp.core.safe_cmd").argv(bin, {}) or { bin }
        local script = vim.uv.fs_realpath(argv[#argv])
        local file = script
          and vim.fs.find("package.json", { path = vim.fs.dirname(script), upward = true })[1]
        if not file then return false end
        local ok, package = pcall(vim.json.decode, table.concat(vim.fn.readfile(file), "\n"))
        return ok and package.name == "eslint_d" and vim.version.ge(package.version, "15.1.0")
      end)()]],
      reason = "no eslint_d 15.1 or newer of this system (PATH or Mason)",
    },
    {
      lua = [[not (require("lsp.tools.eslint_prettier.prettier").get_prettier_bin() or "/mnt/"):find("^/mnt/")]],
      reason = "no prettier of this system (PATH or Mason)",
    },
  },
  -- the first step loads the whole plugin: under full load that took longer than the default 10 s
  limits = { lua = 60000, wait = 10000 },
  steps = {
    {
      lua = [[vim.opt.shortmess:append("I"); vim.o.laststatus = 0; vim.o.swapfile = false
      -- room for the two reports, so that they need no hit-enter prompt
      vim.o.cmdheight = 5
      vim.env.ESLINT_D_PPID = tostring(vim.fn.getpid())
      local root = vim.fs.normalize(vim.fn.tempname())
      vim.fn.mkdir(root .. "/src", "p")
      -- the physical path: on macOS the temp folder is a symlink, and getcwd() and the tools report the real one
      root = vim.fs.normalize(vim.uv.fs_realpath(root))
      _G.file = root .. "/src/app.ts"
      vim.fn.writefile({
        "export default [",
        '  { files: ["**/*.ts"], rules: { "no-var": "error", "prefer-const": "error" } },',
        "];",
      }, root .. "/eslint.config.mjs")
      vim.fn.writefile({ '{ "singleQuote": true }' }, root .. "/.prettierrc")
      vim.fn.writefile({ "var answer = 42", 'export const list = [ answer,"x" ]' }, _G.file)
      _G.want = { "const answer = 42;", "export const list = [answer, 'x'];" }
      _G.said = function(text) return vim.fn.execute("messages"):find(text, 1, true) ~= nil end
      require("lsp").setup({ servers = { "lua_ls" } })
      vim.cmd.cd(vim.fn.fnameescape(root))
      -- `eslint_d start|status|stop` for this project, in the environment the command gives it
      _G.eslint_d = function(command)
        local bin = require("lsp.tools.eslint_prettier.eslint").get_eslint_bin()
        local argv = assert(require("lsp.core.safe_cmd").argv(bin, { command }))
        local out
        local opts = { cwd = root, timeout_ms = 7000 }
        require("lib.nvim.cross.uv.spawn_capture")(argv, opts, function(result) out = result end)
        vim.wait(8000, function() return out ~= nil end, 20)
        if not out then return false, "no answer" end
        return out.ok, vim.trim(out.stdout .. out.stderr)
      end]],
      note = "a project with an eslint and a prettier config; a user with lua_ls only (no ts_ls of the machine starts)",
    },
    {
      lua = [[local ok, said
      for _ = 1, 3 do
        ok, said = _G.eslint_d("start")
        if ok then return end
      end
      error("eslint_d start: " .. said, 0)]],
      timeout = 25000,
      note = "the server of eslint_d is up (a slow one is there at the next try)",
    },
    { keys = ":edit src/app.ts<CR>", note = "open the source file" },
    { keys = ":LintAndFormat<CR>", note = "lint and format it" },
    {
      wait = [[_G.said("prettier: formatted") or _G.said("failed") or _G.said("not found") or _G.said("not started")]],
      timeout = 20000,
      note = "both have run, or one says why not",
    },
    { expect = [[_G.said("eslint_d: fixed")]], note = "eslint_d fixed the file" },
    { expect = [[_G.said("prettier: formatted")]], note = "prettier formatted it" },
    { expect = [[not _G.said("failed to spawn")]], note = "neither failed to start" },
    {
      expect = [[vim.deep_equal(vim.fn.readfile(_G.file), _G.want)
        or error("on disk: " .. table.concat(vim.fn.readfile(_G.file), " | "), 0)]],
      note = "on disk: var became const (eslint), spaces, quotes and semicolons are prettier's",
    },
    {
      wait = [[vim.deep_equal(vim.api.nvim_buf_get_lines(0, 0, -1, false), _G.want) and not vim.bo.modified]],
      timeout = 5000,
      note = "and both changes are in the buffer, which is not modified",
    },
    {
      -- `stop` answers 0 without a server too, so its state is asked before and after
      lua = [[local _, before = _G.eslint_d("status")
      if not before:find("Running (", 1, true) then error("no server to stop: " .. before, 0) end
      local ok, said = _G.eslint_d("stop")
      if not ok then error("eslint_d stop: " .. said, 0) end
      local _, after = _G.eslint_d("status")
      if not after:find("Not running", 1, true) then error("after the stop: " .. after, 0) end]],
      timeout = 25000,
      note = "the server is there and stops, so that the folder of the project can be removed",
    },
  },
  manual = {
    "With a real Astro project: :AstroBuild returns at once, the editor stays usable, the output comes at the end, a second one is refused; :AstroBuildCancel and :qa during a build leave no node process",
    "With a Flutter project and a device: <leader>fr starts the app in a terminal split, r reloads, a second <leader>fr focuses the same terminal",
    "Breadcrumb clicks on Windows and in WSL: a left click opens the copy menu, a right click one context menu, on a shortened winbar the clicked segment is meant",
  },
}
