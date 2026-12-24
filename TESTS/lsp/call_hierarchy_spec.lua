--- Covers `lsp.core.call_hierarchy`: the on-demand docmap.nvim fallback
--- for `lsc`/`lsC` in a Lua buffer lua_ls cannot answer call hierarchy for.
---
--- Everything docmap.nvim-shaped is stubbed through `package.loaded` --
--- the real plugin is not a dependency of lsp.nvim's CI. What is pinned here
--- is the *contract*: which root gets asked for, that a client already
--- attached skips the whole detour, and that a buffer open before `install()`
--- ran still gets the client without the user reloading it by hand.

local call_hierarchy = require("lsp.core.call_hierarchy")

--- Collect what the actions notify, without touching the real notifier.
---@return string[] said
---@return function restore
local function capture_notify()
  ---@type string[]
  local said = {}
  local real = package.loaded["lib.nvim.notify"]
  package.loaded["lib.nvim.notify"] = {
    create = function()
      return setmetatable({}, {
        __index = function(_, level)
          return function(msg)
            said[#said + 1] = level .. ": " .. tostring(msg)
          end
        end,
      })
    end,
  }
  return said, function()
    package.loaded["lib.nvim.notify"] = real
  end
end

describe("lsp.core.call_hierarchy", function()
  local bufnr
  local said, restore_notify
  local real_get_clients

  before_each(function()
    said, restore_notify = capture_notify()
    real_get_clients = vim.lsp.get_clients
    -- the stubbed clients never answer `prepareCallHierarchy`: no wait for them
    call_hierarchy.prepare_timeout_ms = 0
    vim.cmd("enew!")
    bufnr = vim.api.nvim_get_current_buf()
    vim.bo[bufnr].filetype = "lua"
  end)

  after_each(function()
    -- an empty, unchanged buffer, which the next `enew!` takes over
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, {})
    vim.bo[bufnr].modified = false
    restore_notify()
    vim.lsp.get_clients = real_get_clients
    call_hierarchy.prepare_timeout_ms = 1000
    package.loaded["docmap"] = nil
    package.loaded["lazy"] = nil
    package.loaded["fzf-lua"] = nil
    package.loaded["lsp.servers.lua_ls.rootresolver"] = nil
  end)

  it("skips docmap.nvim entirely when a client already answers", function()
    vim.lsp.get_clients = function(filter)
      if filter and filter.method == "textDocument/prepareCallHierarchy" then
        return { {} }
      end
      return {}
    end
    local opened = {}
    package.loaded["fzf-lua"] = {
      lsp_incoming_calls = function()
        opened[#opened + 1] = "in"
      end,
      lsp_outgoing_calls = function()
        opened[#opened + 1] = "out"
      end,
    }
    -- docmap.nvim deliberately left unstubbed: if this were reached,
    -- `require("docmap")` would fail and the case would notify instead.
    call_hierarchy.incoming()
    call_hierarchy.outgoing()
    assert.are.same({ "in", "out" }, opened)
    assert.are.same({}, said)
  end)

  it("says so, without a picker, in a non-Lua buffer with no answering client", function()
    vim.bo[bufnr].filetype = "typescript"
    vim.lsp.get_clients = function()
      return {}
    end
    local opened = false
    package.loaded["fzf-lua"] = {
      lsp_incoming_calls = function()
        opened = true
      end,
    }
    call_hierarchy.incoming()
    assert.is_false(opened)
    assert.are.equal(1, #said)
    assert.is_truthy(said[1]:find("no attached server", 1, true))
  end)

  it("says docmap.nvim is needed when it cannot be found at all", function()
    vim.lsp.get_clients = function()
      return {}
    end
    call_hierarchy.incoming()
    assert.are.equal(1, #said)
    assert.is_truthy(said[1]:find("docmap.nvim", 1, true))
  end)

  it("installs a handle for the buffer's own root and opens the picker", function()
    vim.lsp.get_clients = function(filter)
      if filter and filter.method == "textDocument/prepareCallHierarchy" then
        return {}
      end
      return {}
    end
    package.loaded["lsp.servers.lua_ls.rootresolver"] = function(b)
      assert.are.equal(bufnr, b)
      return "/project/root"
    end
    local install_opts
    package.loaded["docmap"] = {
      install = function(opts)
        install_opts = opts
        return { root = opts.root }
      end,
    }
    local exec_autocmds_calls = {}
    local real_exec = vim.api.nvim_exec_autocmds
    vim.api.nvim_exec_autocmds = function(event, opts)
      exec_autocmds_calls[#exec_autocmds_calls + 1] = { event = event, opts = opts }
      -- Simulate docmap.nvim's own BufReadPost handler attaching now.
      vim.lsp.get_clients = function(filter)
        if filter and filter.method == "textDocument/prepareCallHierarchy" then
          return { {} }
        end
        return {}
      end
    end
    local opened = {}
    package.loaded["fzf-lua"] = {
      lsp_incoming_calls = function()
        opened[#opened + 1] = "in"
      end,
    }

    call_hierarchy.incoming()
    vim.api.nvim_exec_autocmds = real_exec

    assert.are.same({ root = "/project/root", callhierarchy = true }, install_opts)
    assert.are.equal(1, #exec_autocmds_calls)
    assert.are.same({ "BufReadPost", "BufNewFile" }, exec_autocmds_calls[1].event)
    assert.are.equal(bufnr, exec_autocmds_calls[1].opts.buffer)
    assert.are.same({ "in" }, opened)
  end)

  it("waits for a client that attaches only a few event-loop turns later", function()
    vim.lsp.get_clients = function()
      return {}
    end
    package.loaded["lsp.servers.lua_ls.rootresolver"] = function()
      return "/project/root"
    end
    package.loaded["docmap"] = {
      install = function(opts)
        return { root = opts.root }
      end,
    }
    local real_exec = vim.api.nvim_exec_autocmds
    vim.api.nvim_exec_autocmds = function()
      -- A real client starts here and is initialized only later.
      vim.schedule(function()
        vim.schedule(function()
          vim.lsp.get_clients = function(filter)
            if filter and filter.method == "textDocument/prepareCallHierarchy" then
              return { {} }
            end
            return {}
          end
        end)
      end)
    end
    local opened = {}
    package.loaded["fzf-lua"] = {
      lsp_incoming_calls = function()
        opened[#opened + 1] = "in"
      end,
    }

    call_hierarchy.incoming()
    vim.api.nvim_exec_autocmds = real_exec

    assert.are.same({ "in" }, opened)
    assert.are.same(
      { "info" },
      vim.tbl_map(function(line)
        return line:match("^(%a+):")
      end, said)
    )
  end)

  it("warns when the client never attaches", function()
    vim.lsp.get_clients = function()
      return {}
    end
    package.loaded["lsp.servers.lua_ls.rootresolver"] = function()
      return "/project/root"
    end
    package.loaded["docmap"] = {
      install = function()
        return {}
      end,
    }
    local real_exec = vim.api.nvim_exec_autocmds
    vim.api.nvim_exec_autocmds = function() end
    local real_timeout = call_hierarchy.attach_timeout_ms
    call_hierarchy.attach_timeout_ms = 50
    local opened = false
    package.loaded["fzf-lua"] = {
      lsp_incoming_calls = function()
        opened = true
      end,
    }

    call_hierarchy.incoming()
    vim.api.nvim_exec_autocmds = real_exec
    call_hierarchy.attach_timeout_ms = real_timeout

    assert.is_false(opened)
    assert.is_truthy(said[#said]:find("^warn: docmap.nvim's call%-hierarchy client did not attach"))
    -- how long it waited, and the setting as a line that can be run
    assert.is_truthy(said[#said]:find("within 50 ms", 1, true))
    local set = assert(said[#said]:match("require%b().attach_timeout_ms = %d+$"))
    assert(loadstring(set))()
    local raised = call_hierarchy.attach_timeout_ms
    call_hierarchy.attach_timeout_ms = real_timeout
    assert.are.equal(5000, raised)
  end)

  it("fires only docmap.nvim's groups, not a handler that moves the cursor", function()
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { "a", "b", "c", "d", "e", "f" })
    vim.api.nvim_win_set_cursor(0, { 6, 0 })
    vim.lsp.get_clients = function()
      return {}
    end
    package.loaded["lsp.servers.lua_ls.rootresolver"] = function()
      return "/project/root"
    end
    local fired = {}
    local docmap_group =
      vim.api.nvim_create_augroup("LibDocmapCallHierarchy:/project/root", { clear = true })
    local other_group = vim.api.nvim_create_augroup("LspSpecLastPosition", { clear = true })
    package.loaded["docmap"] = {
      install = function(opts)
        vim.api.nvim_create_autocmd("BufReadPost", {
          group = docmap_group,
          callback = function()
            fired[#fired + 1] = "docmap"
            vim.lsp.get_clients = function(filter)
              if filter and filter.method == "textDocument/prepareCallHierarchy" then
                return { {} }
              end
              return {}
            end
          end,
        })
        return { root = opts.root }
      end,
    }
    vim.api.nvim_create_autocmd("BufReadPost", {
      group = other_group,
      callback = function()
        fired[#fired + 1] = "last position"
        vim.api.nvim_win_set_cursor(0, { 1, 0 })
      end,
    })
    local line
    package.loaded["fzf-lua"] = {
      lsp_incoming_calls = function()
        line = vim.api.nvim_win_get_cursor(0)[1]
      end,
    }

    call_hierarchy.incoming()
    vim.api.nvim_del_augroup_by_id(docmap_group)
    vim.api.nvim_del_augroup_by_id(other_group)

    assert.are.same({ "docmap" }, fired)
    assert.are.equal(6, line)
  end)

  it("puts the view back when it has to fire every handler", function()
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { "a", "b", "c", "d", "e", "f" })
    vim.api.nvim_win_set_cursor(0, { 6, 0 })
    vim.lsp.get_clients = function()
      return {}
    end
    package.loaded["lsp.servers.lua_ls.rootresolver"] = function()
      return "/project/root"
    end
    package.loaded["docmap"] = {
      install = function(opts)
        return { root = opts.root }
      end,
    }
    local real_exec = vim.api.nvim_exec_autocmds
    vim.api.nvim_exec_autocmds = function()
      vim.api.nvim_win_set_cursor(0, { 1, 0 })
      vim.lsp.get_clients = function(filter)
        if filter and filter.method == "textDocument/prepareCallHierarchy" then
          return { {} }
        end
        return {}
      end
    end
    local line
    package.loaded["fzf-lua"] = {
      lsp_incoming_calls = function()
        line = vim.api.nvim_win_get_cursor(0)[1]
      end,
    }

    call_hierarchy.incoming()
    vim.api.nvim_exec_autocmds = real_exec

    assert.are.equal(6, line)
  end)

  it("force-loads a lazy docmap.nvim through lazy.nvim before requiring it", function()
    vim.lsp.get_clients = function()
      return {}
    end
    package.loaded["lsp.servers.lua_ls.rootresolver"] = function()
      return "/project/root"
    end
    local loaded_plugins
    package.loaded["lazy"] = {
      load = function(opts)
        loaded_plugins = opts.plugins
        -- Once lazy.nvim has "loaded" it, a bare require would succeed.
        package.loaded["docmap"] = {
          install = function()
            return {}
          end,
        }
      end,
    }
    local real_exec = vim.api.nvim_exec_autocmds
    vim.api.nvim_exec_autocmds = function() end
    local real_timeout = call_hierarchy.attach_timeout_ms
    call_hierarchy.attach_timeout_ms = 0

    call_hierarchy.incoming()
    vim.api.nvim_exec_autocmds = real_exec
    call_hierarchy.attach_timeout_ms = real_timeout

    assert.are.same({ "docmap.nvim" }, loaded_plugins)
  end)

  it("warns instead of raising when install() itself fails", function()
    vim.lsp.get_clients = function()
      return {}
    end
    package.loaded["lsp.servers.lua_ls.rootresolver"] = function()
      return "/project/root"
    end
    package.loaded["docmap"] = {
      install = function()
        error("scan failed")
      end,
    }
    call_hierarchy.incoming()
    local warned = false
    for _, line in ipairs(said) do
      if line:find("^warn:") and line:find("scan failed", 1, true) then
        warned = true
      end
    end
    assert.is_true(warned, "the warning names why install() failed: " .. table.concat(said, " | "))
  end)

  describe("the root docmap.nvim scans", function()
    local top
    local bufs

    ---@param rel string
    ---@return integer buf named <top>/<rel>, not read from disk
    local function buf_at(rel)
      local b = vim.api.nvim_create_buf(true, false)
      vim.api.nvim_buf_set_name(b, top .. "/" .. rel)
      bufs[#bufs + 1] = b
      return b
    end

    before_each(function()
      top = vim.fs.normalize(vim.fn.tempname()) .. "-ch-root"
      for _, d in ipairs({
        "/.git",
        "/lua/single",
        "/TESTS",
        "/packages/alpha/lua/alpha",
        "/packages/alpha/spec",
      }) do
        vim.fn.mkdir(top .. d, "p")
      end
      top = vim.fs.normalize(vim.uv.fs_realpath(top))
      bufs = {}
    end)

    after_each(function()
      for _, b in ipairs(bufs) do
        if vim.api.nvim_buf_is_valid(b) then
          vim.api.nvim_buf_delete(b, { force = true })
        end
      end
      vim.fn.delete(top, "rf")
    end)

    it("is the package whose lua/ holds the file in a monorepo", function()
      local b = buf_at("packages/alpha/lua/alpha/util.lua")
      assert.are.equal(top .. "/packages/alpha", call_hierarchy.docmap_root(b, top))
    end)

    it("is lua_ls' root when lua/ sits right under it", function()
      local b = buf_at("lua/single/init.lua")
      assert.are.equal(top, call_hierarchy.docmap_root(b, top))
    end)

    it("is lua_ls' root for a file outside every lua/", function()
      assert.are.equal(top, call_hierarchy.docmap_root(buf_at("TESTS/x_spec.lua"), top))
      assert.are.equal(
        top,
        call_hierarchy.docmap_root(buf_at("packages/alpha/spec/x_spec.lua"), top)
      )
    end)

    it("is what install() gets when lsc runs in a package of a monorepo", function()
      local b = buf_at("packages/alpha/lua/alpha/util.lua")
      vim.api.nvim_set_current_buf(b)
      vim.bo[b].filetype = "lua"
      vim.lsp.get_clients = function()
        return {}
      end
      package.loaded["lsp.servers.lua_ls.rootresolver"] = function()
        return top
      end
      local install_root
      package.loaded["docmap"] = {
        install = function(opts)
          install_root = opts.root
          error("stop here")
        end,
      }
      call_hierarchy.incoming()
      assert.are.equal(top .. "/packages/alpha", install_root)
    end)
  end)

  describe("with an answer to prepareCallHierarchy", function()
    local real_request_sync
    local opened

    before_each(function()
      real_request_sync = vim.lsp.buf_request_sync
      vim.lsp.get_clients = function(filter)
        if filter and filter.method == "textDocument/prepareCallHierarchy" then
          return { {} }
        end
        return {}
      end
      opened = {}
      package.loaded["fzf-lua"] = {
        lsp_incoming_calls = function()
          opened[#opened + 1] = "in"
        end,
        lsp_outgoing_calls = function()
          opened[#opened + 1] = "out"
        end,
      }
    end)

    after_each(function()
      vim.lsp.buf_request_sync = real_request_sync
    end)

    it("says so instead of opening a picker when the server answers null", function()
      -- fzf-lua raises on a null answer (it indexes `result[1]` of vim.NIL)
      vim.lsp.buf_request_sync = function(_, method)
        assert.are.equal("textDocument/prepareCallHierarchy", method)
        return { [1] = { result = vim.NIL } }
      end
      call_hierarchy.incoming()
      call_hierarchy.outgoing()
      assert.are.same({}, opened)
      assert.are.same({
        "info: no function under the cursor to show calls for",
        "info: no function under the cursor to show calls for",
      }, said)
    end)

    it("opens the picker when one server knows an item", function()
      vim.lsp.buf_request_sync = function()
        return { [1] = { result = vim.NIL }, [2] = { result = { { name = "helper" } } } }
      end
      call_hierarchy.incoming()
      assert.are.same({ "in" }, opened)
      assert.are.same({}, said)
    end)
  end)
end)
