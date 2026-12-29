--- The switch the four indicators share (inlay hints, code-action indicator, implementation markers, winbar
--- breadcrumb): a global default and per-filetype overrides. What a switch answers, says and lists has to be the same
--- in every one of them, and so do the two places where they differ (`inlay_hints`: refuses without the API, counts the
--- buffers). What each does with the resolved state is in its own spec.

describe("the per-filetype switch", function()
  local MODULES = {
    { name = "inlay_hints", label = "inlay hints", tail = " (0 buffers)", default = false },
    { name = "lightbulb", label = "code-action indicator", tail = "", default = false },
    { name = "implement", label = "implementation markers", tail = "", default = false },
    { name = "winbar", label = "winbar breadcrumb", tail = "", default = true },
  }

  ---@type string[]
  local said = {}
  local loaded = {}

  --- A fresh module whose notifier writes to `said`; the state is file-local.
  ---@param name string
  ---@return table
  local function reload(name)
    local id = "lsp.core." .. name
    if package.loaded[id] then
      pcall(package.loaded[id].detach)
    end
    package.loaded[id] = nil
    local notify = require("lib.nvim.notify")
    local create = notify.create
    notify.create = function(prefix)
      if prefix ~= ("[%s]"):format(id) then
        return create(prefix)
      end
      return {
        info = function(msg)
          said[#said + 1] = "info " .. msg
        end,
        warn = function(msg)
          said[#said + 1] = "warn " .. msg
        end,
      }
    end
    local ok, mod = pcall(require, id)
    notify.create = create
    assert(ok, mod)
    loaded[id] = mod
    said = {}
    return mod
  end

  after_each(function()
    for id, mod in pairs(loaded) do
      pcall(mod.detach)
      package.loaded[id] = nil
    end
    loaded = {}
  end)

  --- The lines of `status()` from the override heading to the next empty line.
  ---@param mod table
  ---@return string[]
  local function override_lines(mod)
    local out, on = {}, false
    for _, line in ipairs(mod.status()) do
      on = on or line:find("^per%-filetype overrides") ~= nil
      if on and line == "" then
        break
      elseif on then
        out[#out + 1] = line
      end
    end
    return out
  end

  for _, m in ipairs(MODULES) do
    describe(m.name, function()
      it("starts at its default, without overrides", function()
        local mod = reload(m.name)
        assert.are.equal(m.default, mod.enabled())
        assert.are.equal(m.default, mod.enabled("lua"))
        assert.are.same({}, mod.overridden())
        assert.are.same({ "per-filetype overrides: (none)" }, override_lines(mod))
      end)

      it("sets the default and one filetype, says so and answers the value", function()
        local mod = reload(m.name)
        assert.are.equal(true, mod.set(true))
        assert.are.equal(false, mod.set(false, "lua"))
        assert.are.equal(true, mod.set("yes", "ada"), "any true value is on")
        assert.are.equal(false, mod.set(nil, "c"), "and none is off")
        assert.are.same({
          ("info %s on%s"):format(m.label, m.tail),
          ("info %s off for lua%s"):format(m.label, m.tail),
          ("info %s on for ada%s"):format(m.label, m.tail),
          ("info %s off for c%s"):format(m.label, m.tail),
        }, said)
        assert.are.equal(true, mod.enabled())
        assert.are.equal(false, mod.enabled("lua"))
        assert.are.equal(true, mod.enabled("rust"), "no override follows the default")
        assert.are.same({ "ada", "c", "lua" }, mod.overridden())
        assert.are.same({
          "per-filetype overrides",
          "  ada              on",
          "  c                off",
          "  lua              off",
        }, override_lines(mod))
        assert.are.equal("global:         on", mod.status()[3])
      end)

      it("keeps a toggled filetype when the default changes afterwards", function()
        local mod = reload(m.name)
        mod.set(false)
        assert.are.equal(true, mod.toggle("lua"))
        assert.are.equal(false, mod.toggle("lua"))
        assert.are.same({ "lua" }, mod.overridden(), "equal to the default, still an override")
        assert.are.equal(true, mod.toggle())
        assert.are.equal(false, mod.enabled("lua"))
        assert.are.equal(true, mod.enabled())
      end)

      it("clears an override, and says when there was none", function()
        local mod = reload(m.name)
        mod.set(true)
        mod.set(false, "lua")
        said = {}
        mod.clear("lua")
        mod.clear("lua")
        mod.set(false)
        mod.set(true, "lua")
        mod.clear("lua")
        assert.are.same({
          ("info %s: lua follows the global default (on)"):format(m.label),
          ("info %s: lua had no override"):format(m.label),
          ("info %s off%s"):format(m.label, m.tail),
          ("info %s on for lua%s"):format(m.label, m.tail),
          ("info %s: lua follows the global default (off)"):format(m.label),
        }, said)
        assert.are.same({}, mod.overridden())
      end)

      it("takes only names with a boolean from the configuration, and starts over", function()
        local mod = reload(m.name)
        mod.set(true, "old")
        said = {}
        mod.setup({
          enable = false,
          filetypes = { lua = true, c = false, ada = "yes", [1] = true },
        })
        assert.are.equal(false, mod.enabled())
        assert.are.same({ "c", "lua" }, mod.overridden())
        assert.are.equal(true, mod.enabled("lua"))
        mod.setup({ enable = true, filetypes = "lua" })
        assert.are.equal(true, mod.enabled())
        assert.are.same({}, mod.overridden())
        mod.setup()
        assert.are.equal(m.default, mod.enabled(), "no option means the default")
        assert.are.same({}, said, "setup says nothing")
      end)

      it("does not share its state with the others", function()
        local mods = {}
        for _, other in ipairs(MODULES) do
          mods[other.name] = reload(other.name)
          mods[other.name].set(false)
        end
        mods[m.name].set(true)
        mods[m.name].set(true, "lua")
        for _, other in ipairs(MODULES) do
          assert.are.equal(other.name == m.name, mods[other.name].enabled("rust"))
          assert.are.same(other.name == m.name and { "lua" } or {}, mods[other.name].overridden())
        end
      end)
    end)
  end

  it("inlay_hints refuses to switch without the API, and changes nothing", function()
    local real = vim.lsp.inlay_hint
    local mod = reload("inlay_hints")
    mod.set(true, "lua")
    said = {}
    vim.lsp.inlay_hint = false -- `nil` would load it again (`vim.lsp` is lazy)
    local ok, err = pcall(function()
      assert.are.equal(true, mod.set(true))
      assert.are.equal(false, mod.set(false, "lua"))
      mod.clear("lua")
    end)
    vim.lsp.inlay_hint = real
    assert(ok, err)
    assert.are.same({
      "warn vim.lsp.inlay_hint is unavailable (Neovim 0.10+ required)",
      "warn vim.lsp.inlay_hint is unavailable (Neovim 0.10+ required)",
      "info inlay hints: lua follows the global default (off)",
    }, said)
    assert.are.equal(false, mod.enabled())
  end)

  it("inlay_hints counts the buffers a switch reached, by filetype", function()
    local real_clients, real_enable = vim.lsp.get_clients, vim.lsp.inlay_hint.enable
    local mod = reload("inlay_hints")
    local lua_buf = vim.api.nvim_create_buf(false, true)
    local c_buf = vim.api.nvim_create_buf(false, true)
    vim.bo[lua_buf].filetype = "lua"
    vim.bo[c_buf].filetype = "c"
    local calls = {}
    vim.lsp.get_clients = function(o)
      local ours = o and (o.bufnr == lua_buf or o.bufnr == c_buf)
      return ours and { { server_capabilities = { inlayHintProvider = true } } } or {}
    end
    vim.lsp.inlay_hint.enable = function(on, o)
      calls[#calls + 1] = { o.bufnr, on }
    end
    local ok, err = pcall(function()
      mod.set(true)
      assert.are.same({ { lua_buf, true }, { c_buf, true } }, calls)
      calls = {}
      mod.set(false, "lua")
      assert.are.same({ { lua_buf, false } }, calls)
      calls = {}
      mod.clear("lua")
      assert.are.same({ { lua_buf, true } }, calls, "the new state is in effect when it is applied")
    end)
    vim.lsp.get_clients, vim.lsp.inlay_hint.enable = real_clients, real_enable
    vim.api.nvim_buf_delete(lua_buf, { force = true })
    vim.api.nvim_buf_delete(c_buf, { force = true })
    assert(ok, err)
    assert.are.equal("info inlay hints on (2 buffers)", said[1])
    assert.are.equal("info inlay hints off for lua (1 buffer)", said[2])
  end)

  it("setup starts a first round for the default or for a single override, and else not", function()
    for _, name in ipairs({ "lightbulb", "implement" }) do
      local mod = reload(name)
      local real, planned = vim.schedule, 0
      ---@diagnostic disable-next-line: duplicate-set-field
      vim.schedule = function()
        planned = planned + 1
      end
      local ok, err = pcall(function()
        mod.setup({ enable = false })
        assert.are.equal(0, planned, name .. ": off everywhere")
        mod.setup({ enable = false, filetypes = { lua = true } })
        assert.are.equal(1, planned, name .. ": on for one filetype")
        mod.setup({ enable = true })
        assert.are.equal(2, planned, name .. ": on by default")
      end)
      vim.schedule = real
      assert(ok, err)
    end
  end)

  it(
    "lightbulb asks again after every switch, and not after a clear without an override",
    function()
      local debounce = require("lib.nvim.debounce")
      local real, asked = debounce.new, 0
      local mod = reload("lightbulb")
      debounce.new = function()
        return {
          call = function()
            asked = asked + 1
          end,
          cancel = function() end,
        }
      end
      local ok, err = pcall(function()
        mod.setup({ enable = false })
        mod.set(true)
        mod.set(false, "lua")
        mod.toggle("lua")
        assert.are.equal(3, asked)
        mod.clear("lua")
        assert.are.equal(4, asked)
        mod.clear("lua")
        assert.are.equal(4, asked)
      end)
      debounce.new = real
      assert(ok, err)
    end
  )
end)
