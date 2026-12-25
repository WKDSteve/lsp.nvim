--- The prompt for the name of a new component or page stays open while another
--- window is entered: the file is created in the project it was asked for in and
--- opened in that window, or nothing is done.

local scratch = dofile(vim.fn.getcwd() .. "/TESTS/support/scratch.lua")

describe("lsp.languages.webdev.astro.usercmds: answer from another window", function()
  local api = vim.api
  local saved, submit, said, done, cwd
  local asked, other

  --- A project directory of its own, as the directory of the current window.
  local function project()
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    dir = vim.fs.normalize((vim.uv or vim.loop).fs_realpath(dir) or dir)
    vim.cmd.lcd(vim.fn.fnameescape(dir))
    local buf = api.nvim_create_buf(true, true)
    api.nvim_win_set_buf(0, buf)
    return { win = api.nvim_get_current_win(), buf = buf, dir = dir }
  end

  before_each(function()
    done = scratch.track()
    saved = { kit = package.loaded["ui.kit"], notify = vim.notify }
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
    vim.cmd("split")
    other = project()
    vim.cmd("split")
    asked = project()
    require("lsp.languages.webdev.astro.usercmds").setup()
  end)

  after_each(function()
    package.loaded["ui.kit"], vim.notify = saved.kit, saved.notify
    done()
    vim.cmd.cd(vim.fn.fnameescape(cwd))
    for _, t in ipairs({ asked, other }) do
      vim.fn.delete(t.dir, "rf")
    end
  end)

  for command, case in pairs({
    AstroNewComponent = { name = "Card", path = "/src/components/Card.astro" },
    AstroNewPage = { name = "about", path = "/src/pages/about.astro" },
  }) do
    it((":%s creates and opens it where it was asked for"):format(command), function()
      vim.cmd(command)
      api.nvim_set_current_win(other.win)
      submit(case.name)
      assert.are.equal(1, vim.fn.filereadable(asked.dir .. case.path))
      assert.are.equal(0, vim.fn.isdirectory(other.dir .. "/src"))
      assert.are.equal(other.buf, api.nvim_win_get_buf(other.win))
      local shown = api.nvim_buf_get_name(api.nvim_win_get_buf(asked.win))
      assert.are.equal(asked.dir .. case.path, vim.fs.normalize(shown))
    end)

    it((":%s creates nothing once the window shows another file"):format(command), function()
      vim.cmd(command)
      api.nvim_win_set_buf(asked.win, api.nvim_create_buf(true, true))
      api.nvim_set_current_win(other.win)
      submit(case.name)
      assert.are.equal(0, vim.fn.isdirectory(asked.dir .. "/src"))
      assert.are.equal(0, vim.fn.isdirectory(other.dir .. "/src"))
      assert.are.equal(other.buf, api.nvim_win_get_buf(other.win))
      assert.is_truthy(table.concat(said):find("not created: src/", 1, true))
    end)
  end
end)
