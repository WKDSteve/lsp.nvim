--- `:TypeDefGoTo` and `:TypeDefPeek` ask a server first. Its answer is about the
--- window and the project the lookup was asked in, whatever is current by then.

local scratch = dofile(vim.fn.getcwd() .. "/TESTS/support/scratch.lua")

describe("lsp.tools.ts_type_lookup.cmds: a late answer of the server", function()
  local api = vim.api
  local server_cmd = require("lsp.core.server_cmd")
  local saved, done, cmds, told, searched, late
  local asked, other, dir

  --- A project with its own `node_modules`, as the directory of the current window.
  local function project(name)
    local root = dir .. "/" .. name
    vim.fn.mkdir(root .. "/node_modules", "p")
    vim.cmd.lcd(vim.fn.fnameescape(root))
    return { win = api.nvim_get_current_win(), root = root }
  end

  before_each(function()
    done = scratch.track()
    saved = {
      get_clients = vim.lsp.get_clients,
      system = vim.system,
      program = server_cmd.program,
      notify = vim.notify,
      cwd = vim.fn.getcwd(),
    }
    told, searched = {}, {}
    dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    dir = vim.fs.normalize((vim.uv or vim.loop).fs_realpath(dir) or dir)
    vim.notify = function(msg)
      told[#told + 1] = tostring(msg)
    end
    vim.lsp.get_clients = function()
      return {
        {
          supports_method = function()
            return true
          end,
          request = function(_, _, _, handler)
            late = handler
            return true, 1
          end,
        },
      }
    end
    -- the search is not started, so it needs no rg on this machine
    server_cmd.program = function(name)
      return name
    end
    vim.system = function(argv)
      searched[#searched + 1] = vim.fs.normalize(argv[#argv])
      return { kill = function() end }
    end
    vim.cmd("new")
    other = project("b")
    vim.cmd("new")
    asked = project("a")
    package.loaded["lsp.tools.ts_type_lookup.cmds"] = nil
    cmds = require("lsp.tools.ts_type_lookup.cmds")
  end)

  after_each(function()
    vim.lsp.get_clients, vim.system = saved.get_clients, saved.system
    server_cmd.program, vim.notify = saved.program, saved.notify
    package.loaded["lsp.tools.ts_type_lookup.cmds"] = nil
    done()
    vim.cmd.cd(vim.fn.fnameescape(saved.cwd))
    vim.fn.delete(dir, "rf")
  end)

  for _, name in ipairs({ "go_to_type_definition_for", "peek_type_definition_for" }) do
    it(name .. " searches the node_modules of the project it was asked in", function()
      cmds[name]("T")
      api.nvim_set_current_win(other.win)
      late(nil, {})
      assert.are.same({ asked.root .. "/node_modules" }, searched)
    end)
  end

  --- The answer of the server: `T` is in line 2 of a file of the project asked in.
  local function found()
    local file = asked.root .. "/t.ts"
    vim.fn.writefile({ "// types", "export type T = 1" }, file)
    local range = { start = { line = 1, character = 0 }, ["end"] = { line = 1, character = 1 } }
    late(nil, { { location = { uri = require("lib.nvim.uri").from_fname(file), range = range } } })
  end

  --- The window that shows the file of the answer.
  local function shown()
    for _, win in ipairs(api.nvim_list_wins()) do
      if vim.fs.basename(api.nvim_buf_get_name(api.nvim_win_get_buf(win))) == "t.ts" then
        return win
      end
    end
  end

  it("the float of a peek does not open over the window gone to", function()
    cmds.peek_type_definition_for("T")
    api.nvim_set_current_win(other.win)
    local before = #api.nvim_list_wins()
    found()
    assert.are.equal(other.win, api.nvim_get_current_win())
    assert.are.equal(before, #api.nvim_list_wins())
    assert.are.equal(1, #told)
    assert.is_truthy(told[1]:find("not opened since you moved on", 1, true))
  end)

  it("the definition opens beside the window it was asked in, without the focus", function()
    cmds.go_to_type_definition_for("T")
    api.nvim_set_current_win(other.win)
    found()
    assert.are.equal(other.win, api.nvim_get_current_win())
    local win = assert(shown(), "the file is not shown")
    assert.are.equal(api.nvim_win_get_position(asked.win)[1], api.nvim_win_get_position(win)[1])
    assert.are.equal(2, api.nvim_win_get_cursor(win)[1])
    assert.are.equal(1, #told)
    assert.is_truthy(told[1]:find("without the focus", 1, true))
  end)

  it("the definition opens without the focus, too, when that window is closed", function()
    cmds.go_to_type_definition_for("T")
    api.nvim_win_close(asked.win, true)
    api.nvim_set_current_win(other.win)
    found()
    assert.are.equal(other.win, api.nvim_get_current_win())
    assert.is_truthy(shown())
  end)

  it("the definition takes the focus of who is still there", function()
    cmds.go_to_type_definition_for("T")
    found()
    assert.are.equal(shown(), api.nvim_get_current_win())
    assert.are.same({}, told)
  end)
end)
