--- `:TypeDefGoTo` and `:TypeDefPeek` ask a server first. Its answer is about the
--- window and the project the lookup was asked in, whatever is current by then.

local scratch = dofile(vim.fn.getcwd() .. "/TESTS/support/scratch.lua")

describe("lsp.tools.ts_type_lookup.cmds: a late answer of the server", function()
  local api = vim.api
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
      executable = vim.fn.executable,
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
    vim.fn.executable = function()
      return 1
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
    vim.fn.executable, vim.notify = saved.executable, saved.notify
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

    it(name .. " opens nothing over the window gone to", function()
      local file = asked.root .. "/t.ts"
      vim.fn.writefile({ "export type T = 1" }, file)
      local range = { start = { line = 0, character = 0 }, ["end"] = { line = 0, character = 1 } }
      cmds[name]("T")
      api.nvim_set_current_win(other.win)
      local before = #api.nvim_list_wins()
      late(
        nil,
        { { location = { uri = require("lib.nvim.uri").from_fname(file), range = range } } }
      )
      assert.are.equal(other.win, api.nvim_get_current_win())
      assert.are.equal(before, #api.nvim_list_wins())
      assert.are.equal(1, #told)
      assert.is_truthy(told[1]:find("not opened since you moved on", 1, true))
    end)
  end
end)
