--- `writefile` answers -1 without raising when the write fails half way (a full
--- disk). Neither astro command may then report a file, and extracting must not
--- take the lines out of the buffer.

describe("lsp.languages.webdev.astro: a write that fails without raising", function()
  local api = vim.api
  local saved, submit, said, dir, cwd, buf

  local LINES = { "---", "---", "<p>one</p>", "<p>two</p>" }

  local function press(keys)
    api.nvim_feedkeys(api.nvim_replace_termcodes(keys, true, false, true), "x", false)
  end

  before_each(function()
    saved = {
      kit = package.loaded["ui.kit"],
      notify = vim.notify,
      writefile = vim.fn.writefile,
      leader = vim.g.mapleader,
    }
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
    dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    vim.cmd.cd(vim.fn.fnameescape(dir))
    buf = api.nvim_create_buf(true, true)
    api.nvim_buf_set_lines(buf, 0, -1, false, LINES)
    api.nvim_win_set_buf(0, buf)
    vim.fn.writefile = function()
      return -1
    end
  end)

  after_each(function()
    vim.fn.writefile = saved.writefile
    pcall(api.nvim_buf_delete, buf, { force = true })
    vim.cmd.cd(vim.fn.fnameescape(cwd))
    package.loaded["ui.kit"], vim.notify = saved.kit, saved.notify
    vim.g.mapleader = saved.leader
  end)

  it("extracting keeps the lines and reports no component", function()
    require("lsp.languages.webdev.astro.keymaps").attach()
    api.nvim_win_set_cursor(0, { 3, 0 })
    press("V<leader>ax")
    submit("Card")
    assert.are.same(LINES, api.nvim_buf_get_lines(buf, 0, -1, false))
    assert.are.equal(0, vim.fn.filereadable(dir .. "/src/components/Card.astro"))
    assert.is_nil(table.concat(said):find("Created component", 1, true))
  end)

  it(":AstroNewComponent says so and leaves no file", function()
    require("lsp.languages.webdev.astro.usercmds").setup()
    vim.cmd("AstroNewComponent Card")
    assert.is_truthy(table.concat(said):find("Could not write", 1, true))
    assert.are.equal(0, vim.fn.filereadable(dir .. "/src/components/Card.astro"))
  end)
end)
