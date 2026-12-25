--- Covers `lsp.core.foreign` and what uses it: a file on another computer that a language server names is not read
--- for a preview, a signature popup or a list, and the window says which key goes there.
---
--- Every look at such a path is recorded and never made: on Windows it would be a connection. The path is a text, so
--- the cases are the same on every system.

local FAR = "lsp-far"
--- A spelling that is a path on another computer on every Neovim. Others are a local path before 0.13, where the slashes
--- in front are folded into one.
local URI = "file:///%5C" .. FAR .. "/share/x.lua"
local SHARE = "/\\" .. FAR .. "/share/x.lua"

local foreign = require("lsp.core.foreign")
local tracker = dofile(vim.fn.getcwd() .. "/TESTS/support/scratch.lua")

---@param mod table
---@param name string
---@param value any
---@param undo function[]
local function swap(mod, name, value, undo)
  local real = rawget(mod, name)
  undo[#undo + 1] = function()
    mod[name] = real
  end
  mod[name] = value
end

--- Run `fn`; the calls that would have looked at a path of the other computer. A jump gets an empty buffer.
---@param fn fun()
---@return string[]
local function looks(fn)
  local out, undo = {}, {}
  local uv = vim.uv
  for _, group in ipairs({
    { uv, { fs_stat = false, fs_lstat = false, fs_realpath = false, fs_open = false } },
    { uv, { fs_scandir = false, fs_readlink = false, fs_access = false } },
    { vim.fn, { filereadable = 0, isdirectory = 0, glob = "", resolve = "", getftype = "" } },
    { vim.fn, { bufadd = 0, bufload = 0, fnamemodify = "" } },
    { io, { open = false } },
  }) do
    for name, answer in pairs(group[2]) do
      local real = group[1][name]
      swap(group[1], name, function(path, ...)
        local far = type(path) == "string" and path:find(FAR, 1, true)
        -- `:t` and `:e` only cut the text, `:p`, `:~` and `:.` look at the folder
        if far and not (name == "fnamemodify" and not (...):find(":[p~.8]")) then
          out[#out + 1] = name .. " " .. path
          return answer or nil
        end
        return real(path, ...)
      end, undo)
    end
  end
  local read = vim.fn.readfile
  swap(vim.fn, "readfile", function(path, ...)
    if path:find(FAR, 1, true) then
      out[#out + 1] = "readfile " .. path
      return { "text of the other computer" }
    end
    return read(path, ...)
  end, undo)
  local uri = require("lsp.core.uri")
  local to_bufnr = uri.to_bufnr
  swap(uri, "to_bufnr", function(given)
    if given:find(FAR, 1, true) then
      out[#out + 1] = "to_bufnr " .. given
      local buf = vim.api.nvim_create_buf(true, false)
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "one", "two", "three" })
      return buf
    end
    return to_bufnr(given)
  end, undo)
  local ok, err = pcall(fn)
  for i = #undo, 1, -1 do
    undo[i]()
  end
  if not ok then
    error(err, 0)
  end
  return out
end

--- Run `fn` with Neovim 0.13's `vim.uri.to_fname`, the one that answers differently.
---@param fn fun()
local function on_013(fn)
  local before = rawget(vim, "uri")
  if not (vim.uri and vim.uri.to_fname) then
    vim.uri = {
      to_fname = function(uri)
        local host, path = uri:match("^file://([^/]*)(.*)$")
        return (host ~= "" and "//" .. host or "") .. require("lib.nvim.uri").decode(path)
      end,
    }
  end
  local ok, err = pcall(fn)
  vim.uri = before
  if not ok then
    error(err, 0)
  end
end

--- Run `fn` with a fresh `lsp.core.foreign` and a lib.nvim that has no `fs.foreign_host`; the warnings it gave.
---@param fn fun(old: table)
---@return string[] warnings
local function with_old_lib(fn)
  local module, undo, warnings = "lib.nvim.fs.foreign_host", {}, {}
  swap(package.loaded, module, nil, undo)
  swap(package.preload, module, function()
    error("module not found", 0)
  end, undo)
  swap(package.loaded, "lsp.core.foreign", nil, undo)
  swap(vim, "notify", function(message)
    warnings[#warnings + 1] = message
  end, undo)
  local ok, err = pcall(function()
    fn(require("lsp.core.foreign"))
    vim.wait(20, function()
      return false
    end)
  end)
  for i = #undo, 1, -1 do
    undo[i]()
  end
  if not ok then
    error(err, 0)
  end
  return warnings
end

-- The rule itself, with every spelling, is tested in lib.nvim (`TESTS/fs_foreign_host_spec.lua`).
describe("lsp.core.foreign", function()
  it("asks lib.nvim which computer a path is on", function()
    for path, host in pairs({
      ["\\\\Server\\share\\x"] = "server",
      ["file:///%5C%5Cserver%5Cshare%5Cx"] = "server",
      ["//localhost/c$/x"] = "localhost",
      ["//wsl.localhost/Distro/x"] = "wsl.localhost",
      ["//./pipe/x"] = "",
      -- where the rule lsp.nvim had of its own answered otherwise
      ["file://server/../other/x"] = "",
      ["file://c:445/share/x"] = "c:445",
      ["//?//C:/x"] = "",
      ["file://%3F/UNC/server/share/x"] = "server",
    }) do
      assert.are.equal(host, foreign.host(path), path)
    end
    for _, path in ipairs({
      "/home/me/x",
      "C:\\x",
      "\\\\?\\C:\\x",
      "file://C:/x",
      "jdt://contents/x",
    }) do
      assert.is_nil(foreign.host(path), path)
    end
  end)

  it(
    "looks at nothing that may be elsewhere with a lib.nvim without that module, and says so",
    function()
      local warnings = with_old_lib(function(old)
        for _, path in ipairs({
          "//server/share/x",
          "\\\\server\\share\\x",
          "/\\server/share/x",
          "/??/UNC/server/x",
          "\\??\\UNC\\server\\x",
          "file://server/share/x",
          "FILE:///%2Fserver/x",
        }) do
          assert.are.equal("", old.host(path), path)
          assert.are.equal("", old.refused(path), path)
        end
        for _, path in ipairs({
          "/",
          "/home/me/x",
          "C:/x",
          "C:\\x",
          "src/x.lua",
          "",
          "jdt://contents/x",
        }) do
          assert.is_nil(old.host(path), path)
        end
      end)
      assert.are.equal(1, #warnings)
      assert.is_truthy(warnings[1]:find("lib.nvim is too old", 1, true))
    end
  )
end)

describe("a file on another computer that a server names", function()
  local done, undo, clients
  before_each(function()
    done, undo = tracker.track(), {}
    clients = {}
    swap(vim.lsp, "get_clients", function()
      return clients
    end, undo)
  end)
  after_each(function()
    pcall(function()
      require("lsp.core.peek").close_all()
    end)
    require("lsp.tools.lsp_signature.state").close()
    for i = #undo, 1, -1 do
      undo[i]()
    end
    done()
  end)

  ---@param buf? integer
  ---@return string
  local function text(buf)
    return table.concat(vim.api.nvim_buf_get_lines(buf or 0, 0, -1, false), "\n")
  end

  local function target(uri)
    return { uri = uri or URI, lnum = 1, char = 1, encoding = "utf-8" }
  end

  it("may be read where the project is on that computer", function()
    assert.are.equal(FAR, foreign.refused(SHARE))
    for _, client in ipairs({
      { root_dir = "\\\\LSP-FAR\\share\\project" },
      { config = { root_dir = "//lsp-far/other" } },
      { workspace_folders = { { uri = "file://LSP-Far/share", name = "share" } } },
      { workspace_folders = { { uri = "file:////lsp-far/share", name = "share" } } },
    }) do
      clients = { client }
      assert.is_nil(foreign.refused(SHARE), vim.inspect(client))
      assert.are.equal("lsp-far.example", foreign.refused("//lsp-far.example/share/x"))
      assert.are.equal("", foreign.refused("//lsp-far/../other/share/x"))
    end
    -- a root whose computer is not clear is no project's computer: not for that name, and not for another such path
    for _, root in ipairs({ "//./C:/../UNC/lsp-far/share", "file://lsp-far/../other/share" }) do
      clients = { { root_dir = root, workspace_folders = { { uri = root, name = "x" } } } }
      assert.are.equal(FAR, foreign.refused(SHARE), root)
      assert.are.equal("", foreign.refused("//./pipe/x"), root)
    end
    clients = {}
    swap(vim.api, "nvim_buf_get_name", function()
      return "//lsp-far/share/open.lua"
    end, undo)
    assert.is_nil(foreign.refused(SHARE))
  end)

  it("is not opened for a peek, which names the configured keys", function()
    local peek = require("lsp.core.peek")
    local config = require("lsp.config")
    local before = config.get().peek.keys
    config.get().peek.keys =
      { close = "q", edit = "gX", vsplit = false, split = "", tabedit = "gT" }
    local win = vim.api.nvim_get_current_win()
    local entry
    local list = looks(function()
      entry = peek.open(target())
    end)
    assert.are.same({}, list)
    assert.is_truthy(entry)
    local shown = text(entry.buf)
    assert.is_truthy(shown:find(SHARE, 1, true))
    assert.is_truthy(shown:find("on another computer (lsp-far)", 1, true))
    assert.is_truthy(shown:find("gX opens it in the window you came from.", 1, true))
    assert.is_truthy(shown:find("gT opens it in a new tab.", 1, true))
    assert.is_nil(shown:find("split", 1, true))

    -- the key is the jump there
    list = looks(function()
      vim.api.nvim_feedkeys("gX", "xt", false)
    end)
    config.get().peek.keys = before
    assert.are.same({ "to_bufnr " .. URI }, list)
    assert.are.equal(win, vim.api.nvim_get_current_win())
    assert.are.equal("one\ntwo\nthree", text())
    assert.are.same({ 2, 1 }, vim.api.nvim_win_get_cursor(0))
    assert.are.same({}, peek.entries())
  end)

  it("names the jump key in a peek without keys of its own", function()
    local peek = require("lsp.core.peek")
    local config = require("lsp.config")
    local before = config.get().peek.keys
    config.get().peek.keys = {}
    vim.keymap.set("n", "gY", "<cmd>lua vim.lsp.buf.type_definition()<cr>", { buffer = 0 })
    local buf = vim.api.nvim_get_current_buf()
    local ok, entry = pcall(peek.open, target(), buf, "type_definition")
    config.get().peek.keys = before
    assert(ok, entry)
    assert.is_truthy(text(entry.buf):find("gY goes there.", 1, true))
  end)

  it("stands in the list of a peek as it is named", function()
    swap(vim.lsp, "buf_request_all", function(_, _, _, handler)
      handler({
        [1] = {
          result = {
            { uri = URI, range = { start = { line = 1, character = 0 } } },
            { uri = URI, range = { start = { line = 2, character = 0 } } },
          },
        },
      })
    end, undo)
    clients = { {} }
    local items = {}
    swap(vim.ui, "select", function(list, opts)
      for _, item in ipairs(list) do
        items[#items + 1] = opts.format_item(item)
      end
    end, undo)
    local list = looks(function()
      require("lsp.core.peek").peek("definition")
    end)
    assert.are.same({}, list)
    assert.are.same({
      SHARE .. ":2 (on another computer)",
      SHARE .. ":3 (on another computer)",
    }, items)
  end)

  --- The popup of the signature fallback for one answer.
  ---@param uri string
  ---@return string text, string[] looks
  local function popup(uri)
    local client = {
      request = function(_, _, _, handler)
        handler(nil, { { uri = uri, range = { start = { line = 0, character = 0 } } } })
        return true, 1
      end,
    }
    local shown
    local list = looks(function()
      require("lsp.tools.lsp_signature.fallback_providers").try_providers({ client }, {}, {
        providers = { "textDocument/typeDefinition" },
        callback = function(buf)
          shown = text(buf)
        end,
      })
      vim.wait(2000, function()
        return shown ~= nil
      end, 5)
    end)
    return shown, list
  end

  it("is not read for a signature popup, which names the jump key", function()
    vim.keymap.set("n", "gZ", "<cmd>lua vim.lsp.buf.type_definition()<cr>", { buffer = 0 })
    local shown, list = popup(URI)
    assert.are.same({}, list)
    assert.is_truthy(shown:find("on another computer (lsp-far), not read", 1, true))
    assert.is_truthy(shown:find("gZ in the code goes there.", 1, true))
  end)

  it("is read there when the project is on that computer", function()
    clients = { { root_dir = "//lsp-far/share" } }
    local _, list = popup(URI)
    assert.are.same({ "open " .. SHARE }, list)
    list = looks(function()
      require("lsp.core.peek").open(target())
    end)
    assert.are.equal("to_bufnr " .. URI, list[1])
  end)

  it("is not read for :TypeDefPeek, whose key opens it", function()
    local cmds = require("lsp.tools.ts_type_lookup.cmds")
    clients = {
      {
        supports_method = function()
          return true
        end,
        request = function(_, _, _, handler)
          handler(nil, {
            {
              name = "T",
              location = { uri = URI, range = { start = { line = 4, character = 0 } } },
            },
          })
          return true, 1
        end,
      },
    }
    local opened
    swap(cmds, "_open_loc_in_split", function(fname, line)
      opened = { fname, line }
    end, undo)
    local list = looks(function()
      cmds.peek_type_definition_for("T")
    end)
    assert.are.same({}, list)
    assert.is_truthy(text():find("on another computer (lsp-far)", 1, true))
    assert.is_truthy(text():find("o opens it in a split.", 1, true))
    vim.api.nvim_feedkeys("o", "xt", false)
    assert.are.same({ SHARE, 5 }, opened)
  end)

  it("gets no buffer for a diagnostic of lua_ls, unless it is open", function()
    local publish
    swap(
      require("lsp.tools.deprecated_help.lsp_common"),
      "register_server_callback",
      function(_, fn)
        publish = fn
      end,
      undo
    )
    local defaults = require("lsp.tools.deprecated_help.defaults")
    require("lsp.tools.deprecated_help.lsp.lua_ls.lua_ls").setup({})
    local client = { name = "lua_ls", offset_encoding = "utf-8", attached_buffers = {} }
    swap(vim.lsp, "get_client_by_id", function()
      return client
    end, undo)
    swap(vim, "notify", function() end, undo)
    local function report(uri)
      publish(nil, {
        uri = uri,
        diagnostics = {
          {
            range = { start = { line = 0, character = 0 }, ["end"] = { line = 0, character = 7 } },
            severity = 2,
            code = "deprecated",
            message = "Deprecated.",
          },
        },
      }, { client_id = 1 }, {})
      vim.wait(50, function()
        return false
      end)
    end
    local function keys(buf)
      return #vim.api.nvim_buf_get_keymap(buf, "n")
    end
    assert.is_truthy(defaults.keymap)

    assert.are.same(
      {},
      looks(function()
        report(URI)
      end)
    )

    -- one the user has open is found by its name, without a look at it
    local open = vim.api.nvim_get_current_buf()
    vim.api.nvim_buf_set_lines(open, 0, -1, false, { "old_one()" })
    local name = vim.api.nvim_buf_get_name
    swap(vim.api, "nvim_buf_get_name", function(buf)
      return buf == open and "\\\\LSP-FAR\\share\\x.lua" or name(buf)
    end, undo)
    local other = vim.api.nvim_create_buf(false, true)
    client.attached_buffers = { [other] = true }
    assert.are.same(
      {},
      looks(function()
        report(URI)
      end)
    )
    assert.are.equal(1, keys(open))

    -- a local file as before: it has a buffer afterwards
    local file = vim.fs.normalize(vim.fn.tempname()) .. ".lua"
    report(require("lib.nvim.uri").from_fname(file))
    assert.are.equal(1, vim.fn.bufexists(file))
  end)

  it("is left alone by the preview of the fzf-lua pickers", function()
    local class = {}
    class.__index = class
    function class.extend()
      return setmetatable({}, class)
    end
    function class.get_tmp_buffer()
      return vim.api.nvim_create_buf(false, true)
    end
    local real = {}
    function class.populate_preview_buf(_, line)
      real[#real + 1] = line
    end
    for name, mod in pairs({
      ["fzf-lua.config"] = {
        globals = {
          previewers = {
            builtin = {
              syntax = true,
              _ctor = function()
                return class
              end,
            },
          },
          lsp = {
            symbols = {
              previewer = function()
                return "builtin"
              end,
            },
          },
        },
      },
      ["fzf-lua.utils"] = {
        nbsp = "\194\160",
        strip_ansi_coloring = function(line)
          return (line:gsub("\27%[[%d;]*m", ""))
        end,
      },
    }) do
      swap(package.loaded, name, mod, undo)
    end
    local asked
    local function ask(opts)
      asked = opts
    end
    swap(package.loaded, "fzf-lua", {
      lsp_workspace_symbols = ask,
      lsp_incoming_calls = ask,
      lsp_outgoing_calls = ask,
      lsp_type_super = ask,
      lsp_type_sub = ask,
      lsp_document_symbols = ask,
      lsp_live_workspace_symbols = ask,
      diagnostics_document = ask,
      diagnostics_workspace = ask,
    }, undo)
    clients = { {
      supports_method = function()
        return true
      end,
    } }
    swap(vim.lsp, "buf_request_sync", function()
      return { { result = { {} } } }
    end, undo)
    local actions = require("lsp.bindings.actions")
    for _, name in ipairs({ "incoming_calls", "outgoing_calls", "type_super", "type_sub" }) do
      asked = nil
      actions[name]()
      assert.is_truthy(asked and asked.previewer, name)
    end
    local entries = require("lsp.config.KEYMAPS").entries
    for _, name in ipairs({
      "picker_document_symbols",
      "picker_workspace_symbols",
      "picker_document_diagnostics",
      "picker_workspace_diagnostics",
    }) do
      asked = nil
      assert.are.equal("function", type(entries[name].rhs), name)
      entries[name].rhs()
      assert.is_truthy(asked and asked.previewer, name)
    end
    clients = {}
    assert.is_true(require("lsp.tools.ts_type_lookup.symbol_picker").pick("T"))
    assert.are.equal("T", asked.lsp_query)
    assert.is_true(asked.previewer.syntax)

    local previewer = asked.previewer._ctor()
    local shown
    previewer.opts = { actions = { enter = function() end } }
    previewer.win = {
      validate_preview = function()
        return true
      end,
      update_preview_title = function() end,
    }
    previewer.set_preview_buf = function(_, buf)
      shown = text(buf)
    end
    local line = "i\194\160" .. SHARE .. ":\27[0;32m3\27[0m:1: [Class] T"
    assert.are.same(
      {},
      looks(function()
        previewer:populate_preview_buf(line)
      end)
    )
    assert.are.same({}, real)
    assert.is_truthy(shown:find("on another computer (lsp-far)", 1, true))
    assert.is_truthy(shown:find("enter goes there.", 1, true))
    previewer:populate_preview_buf("i\194\160/home/me/x.lua:3:1: [Class] //T:1:")
    assert.are.equal(1, #real)
  end)

  it("leaves a picker to the command of fzf-lua when the module cannot be loaded", function()
    swap(package.loaded, "fzf-lua", nil, undo)
    swap(package.preload, "fzf-lua", function()
      error("not there")
    end, undo)
    local ran
    vim.api.nvim_create_user_command("FzfLua", function(args)
      ran = args.args
    end, { nargs = "*" })
    undo[#undo + 1] = function()
      vim.api.nvim_del_user_command("FzfLua")
    end
    require("lsp.config.KEYMAPS").entries.picker_workspace_symbols.rhs()
    assert.are.equal("lsp_live_workspace_symbols", ran)
  end)

  it("is one with the answers of Neovim 0.13 too", function()
    on_013(function()
      local uri = "file://" .. FAR .. "/share/x.lua"
      assert.are.equal("//" .. FAR .. "/share/x.lua", require("lsp.core.uri").to_fname(uri))
      local _, list = popup(uri)
      assert.are.same({}, list)
      local entry
      list = looks(function()
        entry = require("lsp.core.peek").open(target(uri))
      end)
      assert.are.same({}, list)
      assert.is_truthy(text(entry.buf):find("on another computer (lsp-far)", 1, true))
    end)
  end)
end)
