--- Covers the two `tools/` helpers that talk to more than one client at a
--- time, both of which used to treat "an answer" as "the answer".
---
--- Neither had a spec. They are the kind of code a suite skips because it
--- needs several clients behaving differently to say anything at all -- which
--- is exactly the condition under which both were wrong.

local file_uri = require("lib.nvim.uri")
local tracker = dofile(vim.fn.getcwd() .. "/TESTS/support/scratch.lua")

describe("lsp.tools.ts_type_lookup.cmds", function()
  -- the buffers and windows a case makes go with it (TESTS/support/scratch.lua)
  local done_tracking
  before_each(function()
    done_tracking = tracker.track()
  end)
  after_each(function()
    done_tracking()
  end)

  local saved

  before_each(function()
    saved = {
      get_clients = vim.lsp.get_clients,
      cmd = vim.cmd,
      executable = vim.fn.executable,
      isdirectory = vim.fn.isdirectory,
      system = vim.system,
      notify = vim.notify,
      program = require("lsp.core.server_cmd").program,
    }
  end)

  after_each(function()
    require("lsp.core.server_cmd").program = saved.program
    vim.lsp.get_clients = saved.get_clients
    vim.cmd = saved.cmd
    vim.fn.executable = saved.executable
    vim.fn.isdirectory = saved.isdirectory
    vim.system = saved.system
    vim.notify = saved.notify
    package.loaded["lsp.tools.ts_type_lookup.cmds"] = nil
  end)

  --- A client answering `workspace/symbol` with `result`.
  ---@param id integer
  ---@param result table[]
  ---@return table
  local function client(id, result)
    return {
      id = id,
      name = "ls" .. id,
      supports_method = function()
        return true
      end,
      request = function(_self, _method, _params, handler)
        handler(nil, result)
        return true, id
      end,
    }
  end

  ---@return table[]
  local function one_symbol()
    return {
      {
        name = "Foo",
        location = {
          uri = "file:///x.ts",
          range = {
            start = { line = 0, character = 0 },
            ["end"] = { line = 0, character = 3 },
          },
        },
      },
    }
  end

  -- `lsp.buf_request` runs its handler once *per client*, and both callers
  -- here treat their callback as the single answer. On a TypeScript buffer
  -- that is the normal case rather than an edge one: `ts_ls` and `eslint` both
  -- attach. Measured with two clients where the first answered empty and the
  -- second had the symbol -- the callback fired twice, so the command ran its
  -- node_modules fallback *and* opened a split. The fallback is a blocking
  -- `rg` over the whole tree, so the spurious one is not free.
  it("answers once for two clients, and does not fall back when one of them found it", function()
    vim.lsp.get_clients = function()
      return { client(1, {}), client(2, one_symbol()) }
    end

    local splits = 0
    local real_cmd = saved.cmd
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.cmd = setmetatable({
      vsplit = function()
        splits = splits + 1
      end,
    }, {
      __index = real_cmd,
      __call = function(_, c)
        if type(c) == "table" and c.cmd == "vsplit" then
          splits = splits + 1
          return
        end
        return real_cmd(c)
      end,
    })

    local cmds = require("lsp.tools.ts_type_lookup.cmds")
    local fallbacks = 0
    cmds.find_in_node_modules = function()
      fallbacks = fallbacks + 1
    end

    cmds.go_to_type_definition_for("Foo")

    assert.are.equal(1, splits, "one jump, not one per answering client")
    assert.are.equal(0, fallbacks, "the node_modules grep ran although a client had the symbol")
  end)

  -- The other half `buf_request` got wrong: with no client supporting the
  -- method it never calls the handler at all, so `peek_type_definition_for`
  -- -- which has no client guard of its own -- simply did nothing. No preview,
  -- no message, no fallback.
  it("tells the caller when no attached client answers workspace/symbol", function()
    vim.lsp.get_clients = function()
      return {}
    end

    local cmds = require("lsp.tools.ts_type_lookup.cmds")
    local told = 0
    cmds.find_in_node_modules = function()
      told = told + 1
    end

    cmds.peek_type_definition_for("Foo")

    assert.are.equal(1, told, "the command returned in silence")
  end)

  --- Common setup for `find_in_node_modules`: an attached-client-free buffer
  --- (so `get_root` falls back to `getcwd`), an existing node_modules, and rg
  --- available. `vim.system` answers at once with what the case wants; the
  --- argv of the last run is returned in the table.
  ---@param result string[]  Lines rg prints: stdout, or stderr when it failed.
  ---@param code integer
  local function stub_rg(result, code)
    local seen = {}
    vim.lsp.get_clients = function()
      return {}
    end
    require("lsp.core.server_cmd").program = function(name)
      return name
    end
    vim.fn.isdirectory = function()
      return 1
    end
    vim.system = function(cmd, _, on_exit)
      seen.cmd = cmd
      local text = table.concat(result, "\n")
      on_exit({
        code = code,
        signal = 0,
        stdout = code == 0 and text or "",
        stderr = code ~= 0 and text or "",
      })
      return { kill = function() end }
    end
    return seen
  end

  --- `find_in_node_modules`, and everything it scheduled.
  local function find(symbol)
    require("lsp.tools.ts_type_lookup.cmds").find_in_node_modules(symbol)
    local done = false
    vim.schedule(function()
      done = true
    end)
    assert(vim.wait(5000, function()
      return done
    end))
  end

  ---@return string[] messages
  local function capture_notify()
    local messages = {}
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.notify = function(msg)
      messages[#messages + 1] = msg
    end
    return messages
  end

  -- rg exits 1 for "no matches" -- an ordinary, successful empty search.
  it("reports no results for an rg exit of 1 (ERR-11)", function()
    stub_rg({}, 1)
    local messages = capture_notify()

    find("Foo")

    assert.are.equal(1, #messages)
    assert.truthy(messages[1]:match("No results"))
  end)

  -- rg exits 2 for an actual failure (malformed pattern, bad args, unreadable
  -- path); collapsing this onto "No results" told the user the symbol was not
  -- vendored when the search never ran to completion.
  it("reports a failure separately from an empty result (ERR-11)", function()
    stub_rg({ "rg: unmatched bracket" }, 2)
    local messages = capture_notify()

    find("Foo(")

    assert.are.equal(1, #messages)
    assert.falsy(messages[1]:match("No results"))
    assert.truthy(messages[1]:match("failed"))
  end)

  -- The pattern reaches rg as a literal string (`-F`), not a regex -- a
  -- symbol with regex metacharacters must not be reinterpreted (SEC-30).
  it("passes the symbol to rg as a fixed string", function()
    local seen = stub_rg({}, 1)
    capture_notify()

    find("Foo.Bar")

    local seen_cmd = seen.cmd
    assert.truthy(seen_cmd)
    assert.is_true(vim.tbl_contains(seen_cmd, "-F"), "rg was not told to match literally")
    assert.is_true(
      vim.tbl_contains(seen_cmd, "Foo.Bar"),
      "the raw symbol must still be passed through"
    )
  end)

  -- rg runs without `--column`, so its line is `path:line:match`, and the
  -- match is source text with colons of its own. Fields counted from the end
  -- made the line number a part of the path: `:vsplit .../index.d.ts:12`, an
  -- empty new file of that name.
  it("opens the file rg named, at the line rg named", function()
    local opened
    ---@diagnostic disable-next-line: duplicate-set-field
    local function note(c)
      opened = opened or {}
      opened[#opened + 1] = c
    end
    vim.cmd = setmetatable({
      vsplit = function(name)
        note("vsplit " .. name)
      end,
    }, {
      __call = function(_, c)
        note(type(c) == "table" and (c.cmd .. " " .. c.args[1]) or c)
      end,
    })
    for line, want in pairs({
      ["/p/node_modules/a/index.d.ts:12:export interface Foo {"] = "/p/node_modules/a/index.d.ts",
      ["/p/node_modules/a/index.d.ts:12:  foo: Foo;"] = "/p/node_modules/a/index.d.ts",
      ["/p/node_modules/a/index.d.ts:12:  { a: 1, b: Foo }"] = "/p/node_modules/a/index.d.ts",
      ["C:/p/node_modules/a/index.d.ts:12:  foo: Foo;"] = "C:/p/node_modules/a/index.d.ts",
    }) do
      opened = nil
      stub_rg({ line }, 0)
      find("Foo")
      assert.are.same({ "vsplit " .. want, "12" }, opened, line)
    end
  end)
end)

describe("lsp.tools.lsp_signature.fallback_providers", function()
  -- the buffers and windows a case makes go with it (TESTS/support/scratch.lua)
  local done_tracking
  before_each(function()
    done_tracking = tracker.track()
  end)
  after_each(function()
    done_tracking()
  end)

  ---@return table
  local function reload()
    package.loaded["lsp.tools.lsp_signature.fallback_providers"] = nil
    return require("lsp.tools.lsp_signature.fallback_providers")
  end

  ---@return integer
  local function live_timers()
    local n = 0
    vim.uv.walk(function(handle)
      if handle:get_type() == "timer" and not handle:is_closing() then
        n = n + 1
      end
    end)
    return n
  end

  ---@type table
  local PARAMS = {
    textDocument = { uri = "file:///x.lua" },
    position = { line = 0, character = 0 },
  }

  -- On Windows a buffer is named with `/`, a URI gives `\`, and a server may write `c%3A`
  it("shows the text of an open buffer, not the older one on disk", function()
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    -- the real path, as the server is told it: buffers are named by it, and /tmp is a link on macOS
    dir = vim.fs.normalize(assert(vim.uv.fs_realpath(dir)))
    vim.fn.writefile({ "on disk" }, dir .. "/a.lua")
    local bufnr = vim.fn.bufadd(dir .. "/a.lua")
    vim.fn.bufload(bufnr)
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { "unsaved" })

    local uris = { require("lsp.core.uri").from_fname(dir .. "/a.lua") }
    if vim.fn.has("win32") == 1 then
      uris[2] = uris[1]:gsub("^file:///(%a):", function(drive)
        return "file:///" .. drive:lower() .. "%3A"
      end)
    end
    local popup = "lsp.tools.lsp_signature.open_floating_preview"
    local real_popup = package.loaded[popup]
    local shown = {}
    package.loaded[popup] = function(lines)
      shown[#shown + 1] = lines[1]
      -- a buffer, so that the answer counts and the guard of 800 ms is given back
      return vim.api.nvim_create_buf(false, true), vim.api.nvim_get_current_win()
    end
    local fp = reload()
    package.loaded[popup] = real_popup
    for i, uri in ipairs(uris) do
      fp.try_providers({
        {
          id = i,
          name = "s",
          offset_encoding = "utf-16",
          supports_method = function()
            return true
          end,
          request = function(_, _, _, handler)
            local at = { line = 0, character = 0 }
            vim.schedule(function()
              handler(nil, { { uri = uri, range = { start = at, ["end"] = at } } })
            end)
            return true, 1
          end,
        },
      }, PARAMS, {})
      vim.wait(2000, function()
        return #shown == i
      end, 5)
    end
    package.loaded["lsp.tools.lsp_signature.fallback_providers"] = nil
    vim.fn.delete(dir, "rf")
    for i in ipairs(uris) do
      assert.are.equal("unsaved", shown[i])
    end
  end)

  it("shortens a path inside the current folder only, by whole folder names", function()
    local shorten = require("lsp.tools.lsp_signature.utils.helper").shorten_display_path
    local cwd = vim.fs.normalize(assert(vim.uv.cwd()))
    assert.are.equal("./src/a.ts", shorten(cwd .. "/src/a.ts"))
    assert.are.equal("a.ts", shorten(cwd .. "2/a.ts"))
    if vim.fn.has("win32") == 1 then
      assert.are.equal("./src/a.ts", shorten(cwd:sub(1, 1):lower() .. cwd:sub(2) .. "/src/a.ts"))
    end
  end)

  -- Each client gets an 800ms guard, and only the *answer* path closed it. A
  -- one-shot uv timer that has fired is still an open handle, so every client
  -- that timed out leaked its guard for the rest of the session -- and this
  -- runs off insert-mode cursor movement. Measured: three runs over three
  -- silent clients left nine timers behind.
  it("gives its timeout guard back when the guard is what fired", function()
    local fp = reload()

    ---@param id integer
    ---@return table
    local function mute(id)
      return {
        id = id,
        name = "mute" .. id,
        offset_encoding = "utf-16",
        server_capabilities = { definitionProvider = true, hoverProvider = true },
        supports_method = function()
          return true
        end,
        request = function()
          return true, id
        end, -- never calls back
        cancel_request = function()
          return true
        end,
      }
    end

    local before = live_timers()
    fp.try_providers({ mute(1), mute(2) }, PARAMS, {
      mode = "preview",
      callback = function() end,
    })
    assert.is_true(live_timers() > before, "the first guard is running")
    -- Until both guards fired and the chain ran out; a guard left open keeps this waiting to the end.
    vim.wait(5000, function()
      return live_timers() <= before
    end, 20)

    assert.are.equal(before, live_timers(), "a timed-out guard was left open")
  end)

  -- The guard moves on after 800ms, and the client it gave up on can still
  -- answer afterwards. That reached the caller a second time and put a second
  -- floating preview on top of the first.
  it("hands the caller one answer even when a client replies after its guard", function()
    local fp = reload()

    ---@type table[]
    local loc = {
      {
        uri = "file:///x.lua",
        range = {
          start = { line = 0, character = 0 },
          ["end"] = { line = 0, character = 1 },
        },
      },
    }

    local asked, replied = 0, 0
    local slow = {
      id = 1,
      name = "slow",
      offset_encoding = "utf-16",
      server_capabilities = { definitionProvider = true, hoverProvider = true },
      supports_method = function()
        return true
      end,
      request = function(_self, _method, _params, handler)
        asked = asked + 1
        vim.defer_fn(function()
          handler(nil, loc)
          replied = replied + 1
        end, 1200)
        return true, 1
      end,
      cancel_request = function()
        return true
      end,
    }
    local fast = {
      id = 2,
      name = "fast",
      offset_encoding = "utf-16",
      server_capabilities = { definitionProvider = true, hoverProvider = true },
      supports_method = function()
        return true
      end,
      request = function(_self, _method, _params, handler)
        handler(nil, loc)
        return true, 2
      end,
      cancel_request = function()
        return true
      end,
    }

    local calls = 0
    fp.try_providers({ slow, fast }, PARAMS, {
      mode = "preview",
      callback = function()
        calls = calls + 1
      end,
    })
    assert.is_true(
      vim.wait(5000, function()
        return asked > 0 and replied == asked
      end, 20),
      "the slow client answered in the end"
    )
    vim.wait(100) -- a second preview would be scheduled: let it come

    assert.are.equal(1, calls, "the late answer opened a second preview")

    -- Not reaching the caller is not enough: the window was opened before
    -- anyone asked, and `state` then knew the second one only. The first
    -- stayed on screen with nothing left to close it.
    local floats = 0
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_win_get_config(win).relative ~= "" then
        floats = floats + 1
      end
    end
    assert.are.equal(1, floats, "one popup on screen")
  end)

  --- Show the fallback popup for `file` and hand its buffer back.
  ---@param file string
  ---@param lnum0 integer
  ---@return integer bufnr
  local function popup_for(file, lnum0)
    local shown
    reload().try_providers(
      {
        {
          id = 1,
          name = "typedef",
          offset_encoding = "utf-16",
          request = function(_self, _method, _params, handler)
            local at = { line = lnum0, character = 0 }
            handler(
              nil,
              { { uri = file_uri.from_fname(file), range = { start = at, ["end"] = at } } }
            )
            return true, 1
          end,
        },
      },
      PARAMS,
      {
        mode = "i",
        callback = function(buf)
          shown = buf
        end,
      }
    )
    assert.is_true(vim.wait(2000, function()
      return shown ~= nil
    end, 10))
    return shown
  end

  ---@return string file `<tmp>/real.ts` with three lines
  local function real_file()
    local dir = vim.fs.normalize(vim.fn.tempname())
    vim.fn.mkdir(dir, "p")
    vim.fn.writefile({ "one", "two", "three" }, dir .. "/real.ts")
    return dir .. "/real.ts"
  end

  -- In insert mode the popup is not entered, so the current buffer is the
  -- user's own: `:doautocmd FileType typescript` ran every ftplugin and
  -- FileType autocommand for typescript in, say, a Lua buffer.
  it("fires FileType for the popup, not for the buffer the user is in", function()
    local user_buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_set_current_buf(user_buf)
    local fired = {}
    local id = vim.api.nvim_create_autocmd("FileType", {
      pattern = "typescript",
      callback = function(ev)
        fired[#fired + 1] = ev.buf
      end,
    })
    local popup = popup_for(real_file(), 1)
    vim.api.nvim_del_autocmd(id)
    require("lsp.tools.lsp_signature.state").close()
    assert.are.same({ popup }, fired)
  end)

  -- The scratch buffer carried the path of the file it previews, so that name
  -- was taken: opening the file while the popup was up showed the popup's one
  -- line in a `nofile` buffer instead of the file.
  it("the previewed file can still be opened while the popup is up", function()
    local file = real_file()
    popup_for(file, 1)
    vim.cmd.edit(vim.fn.fnameescape(file))
    local lines, bt = vim.api.nvim_buf_get_lines(0, 0, -1, false), vim.bo.buftype
    require("lsp.tools.lsp_signature.state").close()
    assert.are.same({ "one", "two", "three" }, lines)
    assert.are.equal("", bt)
  end)

  describe("answered after another window was entered", function()
    local late, told, notify, asked, asked_from

    before_each(function()
      late, told, asked_from, notify = nil, {}, {}, vim.notify
      vim.notify = function(msg)
        told[#told + 1] = tostring(msg)
      end
      asked = vim.api.nvim_get_current_buf()
    end)

    after_each(function()
      vim.notify = notify
    end)

    local CLIENT = {
      request = function(_, _, _, handler, bufnr)
        asked_from[#asked_from + 1] = bufnr
        late = handler
        return true, 1
      end,
    }

    ---@param mode string
    local function answer_elsewhere(mode)
      local shown = 0
      reload().try_providers({ CLIENT }, PARAMS, {
        mode = mode,
        callback = function()
          shown = shown + 1
        end,
      })
      vim.cmd("new")
      local other, wins = vim.api.nvim_get_current_win(), #vim.api.nvim_list_wins()
      late(nil, {
        uri = "file:///x.lua",
        range = { start = { line = 0, character = 0 }, ["end"] = { line = 0, character = 1 } },
      })
      vim.wait(50)
      assert.are.equal(0, shown)
      assert.are.equal(other, vim.api.nvim_get_current_win())
      assert.are.equal(wins, #vim.api.nvim_list_wins())
    end

    it("opens no popup there and says so", function()
      answer_elsewhere("n")
      assert.are.equal(1, #told)
      assert.is_truthy(told[1]:find("not shown since you moved on", 1, true))
    end)

    it("opens no popup there either while typing, without a word", function()
      answer_elsewhere("i")
      assert.are.same({}, told)
    end)

    it("asks the next provider about the buffer it was asked in", function()
      reload().try_providers({ CLIENT }, PARAMS, { mode = "n" })
      vim.cmd("new")
      late(nil, {})
      assert.are.same({ asked, asked }, asked_from)
    end)
  end)
end)
