--- A `root_dir` function that has not answered yet is neither a start nor a failure: every command says that the server
--- waits for its project folder, counts it apart, and the server starts once the folder is known. An answer of nil is a
--- failure, at once or late.

local stub = dofile(vim.fn.getcwd() .. "/TESTS/support/stub_server.lua")

local tracker = dofile(vim.fn.getcwd() .. "/TESTS/support/scratch.lua")

describe("a server whose project folder is not known yet", function()
  local LATE, READY = "pending_late", "pending_ready"
  local done, dir, buf, said, answers, late, real_notify
  local supervisor = require("lsp.core.supervisor")

  local function running(name)
    return vim.lsp.get_clients({ name = name })
  end
  local function heard(text)
    return table.concat(said, "\n"):find(text, 1, true) ~= nil
  end
  local function hears(text)
    vim.wait(4000, function()
      return heard(text)
    end, 10)
    assert.is_true(heard(text), ("%q in:\n%s"):format(text, table.concat(said, "\n")))
  end
  --- Answer every open question with `with`.
  local function answer(with)
    local open = answers
    answers = {}
    for _, on_dir in ipairs(open) do
      on_dir(with)
    end
  end
  local function attached(name, n)
    vim.wait(4000, function()
      return #running(name) == n
    end, 10)
    assert.are.equal(n, #running(name), name)
  end

  before_each(function()
    done = tracker.track()
    dir = vim.fs.normalize(vim.fn.tempname())
    vim.fn.mkdir(dir, "p")
    dir = vim.fs.normalize(vim.uv.fs_realpath(dir))
    vim.fn.writefile({ "x" }, dir .. "/a.txt")
    said, answers, late = {}, {}, false
    real_notify = vim.notify
    vim.notify = function(message)
      said[#said + 1] = tostring(message)
    end
    vim.lsp.config[LATE] = {
      cmd = stub.cmd({ name = LATE }),
      filetypes = { "pending_ft" },
      root_dir = function(_, on_dir)
        if late then
          answers[#answers + 1] = on_dir
        else
          on_dir(dir)
        end
      end,
    }
    vim.lsp.config[READY] =
      { cmd = stub.cmd({ name = READY }), filetypes = { "pending_ft" }, root_dir = dir }
    vim.cmd.edit(vim.fn.fnameescape(dir .. "/a.txt"))
    buf = vim.api.nvim_get_current_buf()
    vim.bo[buf].filetype = "pending_ft"
  end)

  after_each(function()
    vim.notify = real_notify
    for _, name in ipairs({ LATE, READY }) do
      for _, client in ipairs(running(name)) do
        supervisor.expect_stop(client.id)
        client:stop(true)
      end
      attached(name, 0)
      supervisor.reset(name)
      pcall(vim.lsp.enable, name, false)
    end
    done()
    vim.fn.delete(dir, "rf")
  end)

  it("answers with a third value, and reports the late start", function()
    late = true
    local heard_late = {}
    local started, reason, pending = supervisor.start(LATE, buf, {
      on_late = function(ok)
        heard_late[#heard_late + 1] = ok
      end,
    })
    assert.are.same({ false, nil, true }, { started, reason, pending })
    answer(dir)
    attached(LATE, 1)
    assert.are.same({ true }, heard_late)
  end)

  it("is a refusal when the answer is nil, or when the config answers at once or never", function()
    vim.lsp.config[LATE] = {
      cmd = stub.cmd({ name = LATE }),
      root_dir = function(_, on_dir)
        on_dir(nil)
      end,
    }
    local started, _, pending = supervisor.start(LATE, buf)
    assert.is_false(started)
    assert.is_nil(pending)
    vim.lsp.config[LATE] =
      { cmd = stub.cmd({ name = LATE }), root_dir_sync = true, root_dir = function() end }
    started, _, pending = supervisor.start(LATE, buf)
    assert.is_false(started)
    assert.is_nil(pending)
  end)

  it(":Lsp start says so, and says that it attached later", function()
    late = true
    require("lsp.usercmds.start").execute({ args = LATE })
    assert.is_true(heard("is waiting for its project folder"))
    assert.is_false(heard("Failed"))
    answer(dir)
    hears("attached successfully")
  end)

  it(":Lsp start says the failure when there is no folder after all", function()
    late = true
    require("lsp.usercmds.start").execute({ args = LATE })
    assert.is_false(heard("Failed"))
    answer(nil)
    hears("Failed to start LSP '" .. LATE .. "'")
    assert.are.equal(0, #running(LATE))
  end)

  it(":Lsp start counts it apart", function()
    late = true
    vim.lsp.enable({ LATE, READY })
    vim.bo[buf].filetype = "pending_ft"
    answers = {}
    attached(READY, 1)
    said = {}
    require("lsp.usercmds.start").execute({ args = "" })
    hears("Started 0/2 LSP server(s) (1 already running, 1 waiting for the project folder)")
  end)

  it(":Lsp restart does, for all and for one", function()
    assert.is_true((supervisor.start(LATE, buf)))
    assert.is_true((supervisor.start(READY, buf)))
    late = true
    require("lsp.usercmds.restart").execute({ args = "" })
    hears("Restarted 1/2 LSP server(s) (1 waiting for the project folder)")
    answer(dir)
    attached(LATE, 1)
    said = {}
    require("lsp.usercmds.restart").execute({ args = LATE })
    hears("is waiting for its project folder")
    assert.is_false(heard("Failed"))
    assert.is_false(heard("Restarted"))
    answer(dir)
    hears("Restarted LSP: " .. LATE)
  end)

  it(":Lsp force-restart does, without another attempt", function()
    late = true
    local started, pending = require("lsp.usercmds.recovery").retry_start(LATE, buf, 3)
    assert.are.same({ false, true }, { started, pending })
    assert.is_true(heard("is waiting for its project folder"))
    vim.wait(2300)
    assert.are.equal(1, #answers, "it is asked once")
    answer(dir)
    hears("started successfully on attempt 1")
  end)

  it("the restart after a crash does", function()
    supervisor.setup({ enable = true, initial_delay_ms = 10, max_delay_ms = 10 })
    assert.is_true((supervisor.start(LATE, buf)))
    attached(LATE, 1)
    vim.wait(200)
    late = true
    running(LATE)[1].rpc.terminate()
    hears("is waiting for its project folder")
    assert.is_false(heard("could not restart"))
    answer(dir)
    hears(LATE .. " restarted (attempt 1)")
    attached(LATE, 1)
  end)

  it("the other files of a restarted server are not waited for", function()
    late = true
    local asked = vim.uv.hrtime()
    supervisor.start_on(LATE, { buf, buf, buf, buf })
    assert.is_true((vim.uv.hrtime() - asked) / 1e6 < 250)
    answer(dir)
    attached(LATE, 1)
  end)
end)
