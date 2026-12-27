--- The prompts of the astro keymaps stay open while another window is entered:
--- the answer changes the buffer the key was pressed in, and only while its
--- lines are the ones that were read.

describe("lsp.languages.webdev.astro.keymaps: answer from another window", function()
  local api = vim.api
  local saved, submit, said, asked, other, home, shown, cwd

  local function text(buf)
    return api.nvim_buf_get_lines(buf, 0, -1, false)
  end

  local function window(lines)
    local buf = api.nvim_create_buf(true, true)
    api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    api.nvim_win_set_buf(0, buf)
    return { win = api.nvim_get_current_win(), buf = buf, lines = lines }
  end

  local function press(keys)
    api.nvim_feedkeys(api.nvim_replace_termcodes(keys, true, false, true), "x", false)
  end

  before_each(function()
    saved = {
      kit = package.loaded["ui.kit"],
      notify = vim.notify,
      hidden = vim.o.hidden,
      leader = vim.g.mapleader,
    }
    vim.o.hidden = true
    vim.g.mapleader = " "
    said, submit = {}, nil
    package.loaded["ui.kit"] = {
      input = function(o)
        submit = o.on_submit
      end,
    }
    vim.notify = function(msg)
      said[#said + 1] = tostring(msg)
    end
    cwd = vim.fn.getcwd()
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    vim.cmd.cd(vim.fn.fnameescape(dir))
    home, shown = api.nvim_get_current_win(), api.nvim_get_current_buf()
    other = window({ "---", "import B from 'b';", "---", "<p>other</p>" })
    vim.cmd("split")
    asked = window({ "---", "import A from 'a';", "---", "<p>one</p>", "<p>two</p>" })
    require("lsp.languages.webdev.astro.keymaps").attach()
  end)

  after_each(function()
    api.nvim_set_current_win(home)
    vim.cmd("silent! only!")
    api.nvim_win_set_buf(home, shown)
    for _, t in ipairs({ asked, other }) do
      pcall(api.nvim_buf_delete, t.buf, { force = true })
    end
    vim.cmd.cd(vim.fn.fnameescape(cwd))
    package.loaded["ui.kit"], vim.notify = saved.kit, saved.notify
    vim.o.hidden, vim.g.mapleader = saved.hidden, saved.leader
  end)

  local function untouched()
    assert.are.same(other.lines, text(other.buf))
    assert.are.equal(other.win, api.nvim_get_current_win())
  end

  local IMPORTED = {
    "---",
    "import A from 'a';",
    'import Card from "@/components/Card.astro";',
    "---",
    "<p>one</p>",
    "<p>two</p>",
  }

  it("adds the import to the buffer it was asked in", function()
    press("<leader>aI")
    api.nvim_set_current_win(other.win)
    submit("Card")
    assert.are.same(IMPORTED, text(asked.buf))
    untouched()
  end)

  it("adds it without a window as well", function()
    press("<leader>aI")
    api.nvim_set_current_win(other.win)
    api.nvim_win_close(asked.win, true)
    submit("Card")
    assert.are.same(IMPORTED, text(asked.buf))
    untouched()
  end)

  it("names the import when the buffer is gone", function()
    press("<leader>aI")
    api.nvim_set_current_win(other.win)
    api.nvim_buf_delete(asked.buf, { force = true })
    submit("Card")
    assert.is_truthy(table.concat(said):find("import Card from", 1, true))
    untouched()
  end)

  it("extracts the selected lines", function()
    api.nvim_win_set_cursor(asked.win, { 4, 0 })
    press("V<leader>ax")
    api.nvim_set_current_win(other.win)
    submit("Card")
    assert.are.same(
      { "---", "import A from 'a';", "---", "<Card />", "<p>two</p>" },
      text(asked.buf)
    )
    assert.are.equal(1, vim.fn.filereadable("src/components/Card.astro"))
    untouched()
  end)

  it("creates the component in the project the key was pressed in", function()
    local here = vim.fn.getcwd()
    local elsewhere = vim.fn.tempname()
    vim.fn.mkdir(elsewhere, "p")
    api.nvim_win_set_cursor(asked.win, { 4, 0 })
    press("V<leader>ax")
    api.nvim_set_current_win(other.win)
    vim.cmd.lcd(vim.fn.fnameescape(elsewhere))
    submit("Card")
    assert.are.equal(1, vim.fn.filereadable(here .. "/src/components/Card.astro"))
    assert.are.equal(0, vim.fn.filereadable(elsewhere .. "/src/components/Card.astro"))
  end)

  it("extracts nothing once the lines are others", function()
    api.nvim_win_set_cursor(asked.win, { 4, 0 })
    press("V<leader>ax")
    api.nvim_set_current_win(other.win)
    api.nvim_buf_set_lines(asked.buf, 0, 0, false, { "" })
    local before = text(asked.buf)
    submit("Card")
    assert.are.same(before, text(asked.buf))
    assert.are.equal(0, vim.fn.filereadable("src/components/Card.astro"))
    assert.is_truthy(table.concat(said):find("nothing extracted: Card", 1, true))
    untouched()
  end)
end)
