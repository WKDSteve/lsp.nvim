-- `:LintAndFormat` with the REAL eslint_d and prettier (task lsp.nvim/abnahme-prozess-features-mit-den-echten-
-- programmen-eslint-d, first point). lsp.lint-and-format checks what is run against stand-ins; here both tools rewrite
-- a TypeScript file: `eslint_d --fix` turns `var` into `const`, `prettier --write` formats what eslint left, and both
-- changes are in the buffer and on disk. On Windows both are npm shims (`eslint_d.cmd`): "failed to spawn" would show
-- here. The rules need no plugin and no TypeScript parser (the file is plain JavaScript in a .ts), so eslint_d takes
-- the eslint it brings along; nothing is installed or fetched.
-- eslint_d leaves a server running: ESLINT_D_PPID ties it to this child editor, it ends with it.
-- No `feature`: no runner has these programs, and a skipped feature sheet is red under CI.
-- DRAFT (2026-12-25): never run yet.
return {
  id = "lsp.lint-and-format-real",
  title = "lsp.nvim: :LintAndFormat with the real eslint_d and prettier fixes and formats a TypeScript file",
  task = "lsp.nvim/abnahme-prozess-features-mit-den-echten-programmen-eslint-d",
  engine = "rpc",
  sizes = { { rows = 24, cols = 100 } },
  requires = {
    {
      -- in WSL the one of Windows is on PATH too (/mnt/c): it cannot read the files of Linux
      lua = [[vim.fn.executable("eslint_d") == 1 and not vim.fn.exepath("eslint_d"):find("^/mnt/")]],
      reason = "no eslint_d of this system on PATH",
    },
    {
      lua = [[vim.fn.executable("prettier") == 1 and not vim.fn.exepath("prettier"):find("^/mnt/")]],
      reason = "no prettier of this system on PATH",
    },
  },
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
      vim.cmd.cd(vim.fn.fnameescape(root))]],
      note = "a project with an eslint and a prettier config; a user with lua_ls only (no ts_ls of the machine starts)",
    },
    { keys = ":edit src/app.ts<CR>", note = "open the source file" },
    { keys = ":LintAndFormat<CR>", note = "lint and format it" },
    {
      wait = [[_G.said("prettier: formatted") or _G.said("failed") or _G.said("not found") or _G.said("not started")]],
      timeout = 60000,
      note = "both have run, or one says why not (the first start of eslint_d is slow)",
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
  },
  manual = {
    "With a real Astro project: :AstroBuild returns at once, the editor stays usable, the output comes at the end, a second one is refused; :AstroBuildCancel and :qa during a build leave no node process",
    "With a Flutter project and a device: <leader>fr starts the app in a terminal split, r reloads, a second <leader>fr focuses the same terminal",
    "Breadcrumb clicks on Windows and in WSL: a left click opens the copy menu, a right click one context menu, on a shortened winbar the clicked segment is meant",
  },
}
