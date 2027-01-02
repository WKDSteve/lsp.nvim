-- `:AstroBuild` with the real astro: the editor stays usable, a second build is refused, `:AstroBuildCancel` and
-- `:qa` leave no node of the build behind (lsp.astro-build-stop only sees stand-ins). Needs astro on PATH and an Astro
-- project whose `astro build` runs, named by $LSP_SHEET_ASTRO_PROJECT (it writes its `dist/`): STEVESPC or OHANA.
return {
  id = "lsp.astro-build-real",
  title = "lsp.nvim: :AstroBuild with the real astro stays in the background and can be cancelled",
  task = "lsp.nvim/abnahme-prozess-features-mit-den-echten-programmen-eslint-d",
  engine = "rpc",
  sizes = { { rows = 24, cols = 100 } },
  limits = { lua = 60000, wait = 30000 },
  requires = {
    {
      lua = [[(vim.env.COMPUTERNAME or ""):upper():sub(1, 4) ~= "TRI-"]],
      reason = "not on a work machine",
    },
    { lua = [[vim.fn.executable("astro") == 1]], reason = "astro is not on PATH" },
    {
      lua = [[vim.fn.isdirectory((vim.env.LSP_SHEET_ASTRO_PROJECT or "") .. "/node_modules/astro") == 1]],
      reason = "$LSP_SHEET_ASTRO_PROJECT does not name an installed Astro project",
    },
  },
  steps = {
    {
      lua = [[vim.opt.shortmess:append("I")
      vim.o.swapfile = false
      vim.o.cmdheight = 2
      require("lsp").setup({ servers = {} })
      vim.cmd.cd(vim.fn.fnameescape(vim.env.LSP_SHEET_ASTRO_PROJECT))
      vim.cmd.edit(vim.fn.fnameescape(vim.fn.getcwd() .. "/astro.config.mjs"))
      vim.cmd.enew()
      _G.said = function(text)
        return vim.fn.execute("messages"):find(text, 1, true) ~= nil
      end
      -- the node processes below this editor
      _G.nodes = function()
        local found = {}
        local function walk(parent)
          for _, pid in ipairs(vim.api.nvim_get_proc_children(parent)) do
            local proc = vim.api.nvim_get_proc(pid)
            if type(proc) == "table" and tostring(proc.name):lower():find("^node") then
              found[#found + 1] = pid
            end
            walk(pid)
          end
        end
        walk(vim.fn.getpid())
        return found
      end
      _G.gone = function(pids)
        for _, pid in ipairs(pids) do
          if vim.uv.kill(pid, 0) == 0 then
            return false
          end
        end
        return true
      end]],
      note = "the project, the usercommands of the Astro pack",
    },
    { lua = [[require("lsp.languages.webdev.astro.usercmds").setup()]] },
    { keys = ":AstroBuild<CR>" },
    { keys = "ityped while it builds<Esc>", note = "the editor takes input at once" },
    {
      expect = [[require("lsp.languages.webdev.astro.build").building()
        and vim.api.nvim_get_current_line() == "typed while it builds"]],
      note = "the line is there while the build runs",
    },
    { keys = ":AstroBuild<CR>", note = "a second one" },
    { wait = [[_G.said("already running")]], note = "is refused" },
    { wait = [[#_G.nodes() > 0]], note = "node of the build is up" },
    { lua = [[_G.first = _G.nodes()]] },
    { keys = ":AstroBuildCancel<CR>" },
    { wait = [[_G.said("astro build cancelled")]] },
    { wait = [[_G.gone(_G.first)]], note = "no node of the build is left" },
    { keys = ":AstroBuild<CR>", note = "build again, to quit during it" },
    { wait = [[#_G.nodes() > 0]] },
    {
      lua = [[vim.fn.writefile({ vim.json.encode(_G.nodes()) }, vim.fn.stdpath("state") .. "/astro-pids")]],
    },
    { restart = true, note = "quit as a person does, during the build" },
    {
      wait = [[(function()
        local pids = vim.json.decode(vim.fn.readfile(vim.fn.stdpath("state") .. "/astro-pids")[1])
        for _, pid in ipairs(pids) do
          if vim.uv.kill(pid, 0) == 0 then
            return false
          end
        end
        return #pids > 0
      end)()]],
      note = "no node of that build is left either",
    },
  },
  manual = {
    "A progress shows during the build and its output at the end",
  },
}
