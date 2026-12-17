-- TESTS/sheets/completion-punctuation.sheet.lua -- blink.cmp's personal_names source on punctuation, on the user's
-- installed config (`config = "user"`; blink.cmp only comes from there): UX live checklist 2026-09-29 T3-1 and T3-2
-- (task ALL/blaetter-fuer-die-ux-live-checkliste-8-bloecke), the fix lsp.nvim@e047cf3 (`min_keyword_length = 1`).
-- * T3-2: `do` in a Markdown buffer still opens the menu with a plugin name of personal_names (the checklist saw
--   documentation.nvim, which is no longer in the list; docmap.nvim starts with `do` too)
-- * T3-1: `---` (a thematic break, an empty keyword for blink) opens no menu. Two layers keep it shut: markdown.nvim's
--   hr_completion_guard (`vim.b.completion = false` on a break line) and this fix. The sheet then takes the guard
--   off and asks blink for the menu: personal_names alone must still offer nothing on the empty keyword
-- The `do` part comes first: it shows that blink's trigger works in this child, so the quiet `---` is not a dropped
-- trigger. A skip on CI and where there is no installed config.
local ITEMS = [[(function()
  local n = 0
  for _, it in ipairs(require('blink.cmp').get_items() or {}) do
    if it.source_id == 'personal_names' then n = n + 1 end
  end
  return n
end)()]]

return {
  id = "lsp.completion-punctuation",
  title = "lsp.nvim: personal_names completes `do` but stays quiet on `---` (blink.cmp, installed config)",
  task = "ALL/blaetter-fuer-die-ux-live-checkliste-8-bloecke",
  config = "user",
  sizes = { { rows = 30, cols = 100 } },
  steps = {
    {
      wait = "package.loaded['lazy'] ~= nil",
      timeout = 60000,
      note = "the installed config started",
    },
    {
      lua = "vim.cmd.edit(vim.fn.tempname() .. '.md')",
      note = "a new Markdown file (a file, not a scratch buffer: blink is off where buftype is nofile)",
    },
    { input = "i", note = "Insert mode (loads blink.cmp)" },
    {
      wait = "vim.api.nvim_get_mode().mode == 'i' and package.loaded['blink.cmp'] ~= nil",
      -- generous: the installed config loads blink.cmp on Insert mode, far slower on a busy machine
      timeout = 90000,
      note = "blink.cmp is loaded",
    },
    { steady = 1000, timeout = 10000, note = "blink's sources are set up" },
    { input = "do", note = "type `do`" },
    {
      wait = "require('blink.cmp').is_menu_visible()",
      timeout = 20000,
      note = "T3-2: blink's menu opens on `do`",
    },
    {
      wait = ITEMS .. " > 0",
      timeout = 10000,
      note = "T3-2: a plugin name of personal_names is offered (docmap.nvim in 2026-11)",
    },
    { input = "<Esc>", note = "leave Insert mode, the menu closes" },
    { wait = "not require('blink.cmp').is_menu_visible()", timeout = 5000 },
    { input = "o---", note = "a new line with a thematic break" },
    {
      wait = "vim.api.nvim_get_current_line() == '---'",
      timeout = 5000,
      note = "the dashes are typed",
    },
    { steady = 1500, timeout = 10000, note = "time for a menu to open" },
    {
      expect = "not require('blink.cmp').is_menu_visible()",
      note = "T3-1: no menu after `---` (markdown.nvim's hr_completion_guard and this fix together)",
    },
    {
      lua = "local ok, g = pcall(require, 'markdown.core.hr_completion_guard')"
        .. " if ok then g.detach(0) end vim.b.completion = nil",
      note = "markdown.nvim's guard off: from here on only this repository's fix stands",
    },
    {
      lua = "vim.schedule(function() require('blink.cmp').show() end)",
      note = "ask blink for the menu anyway",
    },
    {
      wait = "#(require('blink.cmp').get_items() or {}) > 0",
      timeout = 10000,
      note = "blink answered: the other sources list their words (so the check below is not an empty menu)",
    },
    { steady = 1000, timeout = 10000, note = "every source answered" },
    {
      expect = ITEMS .. " == 0",
      note = "T3-1: even then personal_names offers nothing on the empty keyword",
    },
  },
}
