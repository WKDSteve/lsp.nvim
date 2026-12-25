--- Covers the callers that share one file walk in `lsp.core.workspace_diagnostics`:
--- one that raises must not take the file list from those behind it.
---
--- The walk and the clients are stubs: nothing is scanned and no server runs.

local WALK = "lib.nvim.fs.collect_recursive"
local MODULE = "lsp.core.workspace_diagnostics"

describe("lsp.core.workspace_diagnostics shared walk", function()
  local real_walk, real_module, real_clients, real_notify
  local finish, walks, said, root

  before_each(function()
    real_walk, real_module = package.loaded[WALK], package.loaded[MODULE]
    real_clients, real_notify = vim.lsp.get_clients, vim.notify
    walks, said = 0, {}
    root = vim.fs.normalize(vim.fn.tempname()) .. "-shared-walk"
    package.loaded[WALK] = {
      files_async = function(_, _, done)
        walks = walks + 1
        finish = done
      end,
    }
    package.loaded[MODULE] = nil
    vim.notify = function(msg, level)
      said[#said + 1] = { msg = tostring(msg), level = level }
    end
  end)

  after_each(function()
    package.loaded[WALK], package.loaded[MODULE] = real_walk, real_module
    vim.lsp.get_clients, vim.notify = real_clients, real_notify
  end)

  it("answers the later waiters when an earlier one raises", function()
    local asked = 0
    local function client(id, supports_method)
      return {
        id = id,
        root_dir = root,
        config = { filetypes = { "lua" } },
        supports_method = supports_method,
      }
    end
    vim.lsp.get_clients = function()
      return {
        client(1, function()
          error("first waiter is broken")
        end),
        client(2, function()
          asked = asked + 1
          return false
        end),
      }
    end

    local ok, count = require(MODULE).populate_now(0)
    assert.is_true(ok)
    assert.are.equal(2, count)
    assert.are.equal(1, walks, "both clients share one walk")

    finish({ root .. "/a.lua" })
    assert.are.equal(1, asked, "the second waiter got the file list")

    vim.wait(200, function()
      return #said > 0
    end, 5)
    assert.are.equal(1, #said)
    assert.is_truthy(said[1].msg:find("first waiter is broken", 1, true))
    assert.are.equal(vim.log.levels.ERROR, said[1].level)
  end)

  it("reports a walk that cannot start and walks again for the next call", function()
    vim.lsp.get_clients = function()
      return {
        {
          id = 3,
          root_dir = root,
          config = { filetypes = { "lua" } },
          supports_method = function()
            return false
          end,
        },
      }
    end
    package.loaded[WALK] = {
      files_async = function()
        walks = walks + 1
        error("no walk today")
      end,
    }

    local wd = require(MODULE)
    assert.is_true((wd.populate_now(0)))
    assert.is_true((wd.populate_now(0)))
    assert.are.equal(2, walks, "the failed walk does not keep its key busy")
    assert.are.equal(2, #said)
    assert.is_truthy(said[1].msg:find("no walk today", 1, true))
    assert.are.equal(vim.log.levels.ERROR, said[1].level)
  end)
end)
