-- `gx` on an env link with the real `vim.ui.open`: the program the machine has for .md shows the target
-- (lsp.gx-env-link stops at the hand-over). Opens a real window and closes it: run it on STEVESPC or OHANA, never on
-- a work machine. Neovim 0.12 hands `gx` the server's target and the written one, both the same file: the sheet lets
-- one of them through, so that one window comes. A window left over after a red step is closed by hand.
-- what usually shows a .md on Windows: add the program of the machine when it is another one
-- Run: testing sheets run --sheet lsp.gx-env-link-real --real-desktop (without the switch it is only "n/a").
local VIEWERS =
  { "notepad", "Code", "Obsidian", "Typora", "ApplicationFrameHost", "chrome", "msedge", "firefox" }

return {
  id = "lsp.gx-env-link-real",
  title = "lsp.nvim: gx on an env link opens the target in the program of the machine",
  task = "lsp.nvim/live-check-lspsaga-replacements",
  engine = "rpc",
  requires = {
    {
      lua = [[vim.fn.has("win32") == 1 and vim.fn.has("nvim-0.12") == 1]],
      reason = "the programs of Windows, and gx on a document link (Neovim 0.12)",
    },
    {
      lua = [[(vim.env.COMPUTERNAME or ""):upper():sub(1, 4) ~= "TRI-"]],
      reason = "opens a real window: not on a work machine",
    },
    {
      lua = [[vim.trim(vim.fn.system({ "powershell", "-NoProfile", "-NonInteractive", "-Command",
        "@(Get-Process notepad,Code,Obsidian,Typora,chrome,msedge,firefox -ErrorAction SilentlyContinue | Where-Object MainWindowTitle).Count" })) == "0"]],
      reason = "a program that would show the file is running: close it, its window must not be touched",
    },
  },
  steps = {
    {
      lua = [[vim.opt.shortmess:append("I")
      vim.o.swapfile = false
      local root = vim.fn.tempname()
      vim.fn.mkdir(root, "p")
      vim.fn.writefile({ "target" }, root .. "/lsp-gx-sheet-target.md")
      vim.fn.writefile({ "[t]($LSPSHEET_ROOT/lsp-gx-sheet-target.md)" }, root .. "/note.md")
      vim.env.LSPSHEET_ROOT = root
      local open, done = vim.ui.open, {}
      vim.ui.open = function(target, ...)
        local key = vim.fs.normalize(target)
        if done[key] then
          return done[key][1], done[key][2]
        end
        done[key] = { open(target, ...) }
        return done[key][1], done[key][2]
      end
      require("lsp.core.env_links_server").setup({ env_links = true })
      vim.cmd.edit(vim.fn.fnameescape(root .. "/note.md"))]],
      note = "a note with an env link to a file of its own name",
    },
    {
      wait = [[#vim.lsp.get_clients({ bufnr = 0, name = require("lsp.core.env_links_server").NAME }) > 0]],
    },
    { lua = [[vim.api.nvim_win_set_cursor(0, { 1, 6 })]] },
    { keys = "gx" },
    {
      window = "lsp-gx-sheet-target",
      process = VIEWERS,
      timeout = 30000,
      note = "the program shows the file",
    },
    { close = "lsp-gx-sheet-target", timeout = 10000 },
  },
  manual = {},
}
