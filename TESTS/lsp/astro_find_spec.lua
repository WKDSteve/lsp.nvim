--- The searches of the Astro keymaps and commands without Telescope: the file
--- searches fall back to `ui.kit`'s chooser and open the file in the window they
--- were asked in, `:AstroFindUsage` says what it needs. With Telescope they are
--- handed to it as ever.

describe("lsp.languages.webdev.astro.find", function()
  local api = vim.api
  local saved, chooser, said, asked, other, home, shown, cwd, root

  local LEADER = vim.g.mapleader or "\\"
  local COMMANDS = { "AstroListComponents", "AstroFindUsage" }

  ---@param builtin table|false false: Telescope is not installed
  local function telescope(builtin)
    package.loaded["telescope.builtin"] = builtin or nil
    package.preload["telescope.builtin"] = not builtin
        and function()
          error("module 'telescope.builtin' not found")
        end
      or nil
  end

  local function window(dir)
    vim.cmd.edit(vim.fn.fnameescape(root .. "/" .. dir .. "/index.astro"))
    vim.cmd.lcd(vim.fn.fnameescape(root .. "/" .. dir))
    return { win = api.nvim_get_current_win(), buf = api.nvim_get_current_buf() }
  end

  local function press(keys)
    api.nvim_feedkeys(keys, "x", false)
  end

  local function name(win)
    local path = api.nvim_buf_get_name(api.nvim_win_get_buf(win))
    return (path:gsub("\\", "/"):gsub("^.*/(%w+/src/)", "%1"))
  end

  before_each(function()
    saved = {
      kit = package.loaded["ui.kit"],
      builtin = package.loaded["telescope.builtin"],
      preload = package.preload["telescope.builtin"],
      notify = vim.notify,
      hidden = vim.o.hidden,
    }
    vim.o.hidden = true
    chooser, said = nil, {}
    package.loaded["ui.kit"] = {
      select = function(o)
        chooser = o
      end,
    }
    vim.notify = function(msg)
      said[#said + 1] = tostring(msg)
    end
    cwd = vim.fn.getcwd()
    root = vim.fn.tempname()
    for _, dir in ipairs({ "a", "b" }) do
      for _, file in ipairs({
        "components/ui/Button.astro",
        "components/Card.astro",
        "components/Card.test.ts",
        "components/.hidden",
        "layouts/Main.astro",
        "pages/$HOME [1].astro",
      }) do
        local path = root .. "/" .. dir .. "/src/" .. file
        vim.fn.mkdir(vim.fs.dirname(path), "p")
        vim.fn.writefile({ dir }, path)
      end
    end
    home, shown = api.nvim_get_current_win(), api.nvim_get_current_buf()
    vim.cmd("split")
    other = window("b")
    vim.cmd("split")
    asked = window("a")
    require("lsp.languages.webdev.astro.keymaps").attach()
    require("lsp.languages.webdev.astro.usercmds").setup()
    telescope(false)
  end)

  after_each(function()
    package.loaded["telescope.builtin"] = saved.builtin
    package.preload["telescope.builtin"] = saved.preload
    package.loaded["ui.kit"], vim.notify = saved.kit, saved.notify
    api.nvim_set_current_win(home)
    vim.cmd("silent! only!")
    api.nvim_win_set_buf(home, shown)
    for _, buf in ipairs(api.nvim_list_bufs()) do
      if api.nvim_buf_get_name(buf):find(vim.fs.basename(root), 1, true) then
        api.nvim_buf_delete(buf, { force = true })
      end
    end
    for cmd in pairs(api.nvim_get_commands({})) do
      if cmd:find("^Astro") then
        api.nvim_del_user_command(cmd)
      end
    end
    vim.cmd.cd(vim.fn.fnameescape(cwd))
    vim.fn.delete(root, "rf")
    vim.o.hidden = saved.hidden
  end)

  -- The defaults of gopath.nvim (`lua/gopath/config/DEFAULTS.lua`, `mappings`): a buffer-local key wins over
  -- them, so one of these here takes gopath's action away in every Astro buffer.
  it("leaves the default keys of gopath.nvim alone", function()
    local gopath =
      { "gP", "g|", "g\\", "g}", "gM", "gT", "gY", "g?", "gC", LEADER .. "pp", LEADER .. "pc" }
    local taken = {}
    for _, map in ipairs(api.nvim_buf_get_keymap(asked.buf, "n")) do
      taken[map.lhs] = true
    end
    assert.is_true(taken[LEADER .. "aC"])
    for _, lhs in ipairs(gopath) do
      assert.is_nil(taken[lhs], lhs)
    end
  end)

  it("moves and drops its keys as configured", function()
    local config = require("lsp.config")
    local function keys_with(opts)
      config.setup(opts)
      local buf = api.nvim_create_buf(false, true)
      api.nvim_buf_call(buf, function()
        require("lsp.languages.webdev.astro.keymaps").attach()
      end)
      local taken = {}
      for _, map in ipairs(api.nvim_buf_get_keymap(buf, "n")) do
        taken[map.lhs] = true
      end
      api.nvim_buf_delete(buf, { force = true })
      return taken
    end

    local taken =
      keys_with({ languages = { astro_keys = { pages = false, components = LEADER .. "zz" } } })
    assert.is_true(taken[LEADER .. "zz"])
    assert.is_nil(taken[LEADER .. "aC"])
    assert.is_nil(taken[LEADER .. "aP"])
    assert.is_true(taken[LEADER .. "aL"])
    assert.is_nil(keys_with({ languages = { astro_keys = false } })[LEADER .. "aL"])
    -- the catalogue switch is for the catalogue: the keys of a language stay
    assert.is_true(keys_with({ keymaps = false })[LEADER .. "aL"])
    keys_with({ languages = { astro_keys = { pagez = false } } })
    assert.is_true(#config.warnings() > 0, "an unknown action is reported")
    config.setup({})
  end)

  it("offers the files of each search without Telescope", function()
    press(LEADER .. "aC")
    assert.are.same({ "Card.astro", "ui/Button.astro" }, chooser.items)
    press(LEADER .. "aL")
    assert.are.same({ "Main.astro" }, chooser.items)
    press(LEADER .. "aP")
    assert.are.same({ "$HOME [1].astro" }, chooser.items)
    chooser = nil
    vim.cmd(COMMANDS[1])
    assert.are.same({ "Card.astro", "ui/Button.astro" }, chooser.items)
  end)

  it("opens the picked file, whatever its name", function()
    press(LEADER .. "aP")
    chooser.on_select(chooser.items[1], 1)
    assert.are.equal("a/src/pages/$HOME [1].astro", name(asked.win))
    assert.are.equal(asked.win, api.nvim_get_current_win())
  end)

  it("opens it in the window it was asked in, the focus stays", function()
    press(LEADER .. "aC")
    api.nvim_set_current_win(other.win)
    chooser.on_select(chooser.items[1], 1)
    assert.are.equal("a/src/components/Card.astro", name(asked.win))
    assert.are.equal(other.buf, api.nvim_win_get_buf(other.win))
    assert.are.equal(other.win, api.nvim_get_current_win())
  end)

  it("opens nothing and says so when that window is closed or shows another file", function()
    press(LEADER .. "aC")
    api.nvim_win_set_buf(asked.win, other.buf)
    chooser.on_select(chooser.items[1], 1)
    assert.are.equal(other.buf, api.nvim_win_get_buf(asked.win))
    api.nvim_set_current_win(other.win)
    api.nvim_win_close(asked.win, true)
    chooser.on_select(chooser.items[1], 1)
    assert.are.equal(other.buf, api.nvim_win_get_buf(other.win))
    assert.are.equal(2, #said)
    assert.is_truthy(said[2]:find("not opened: src/components/Card.astro", 1, true))
  end)

  it("says so when there is no file to offer", function()
    vim.fn.delete(root .. "/a/src/layouts", "rf")
    press(LEADER .. "aL")
    assert.is_nil(chooser)
    assert.is_truthy(said[1]:find("No files in src/layouts", 1, true))
  end)

  it("says what the usage search needs", function()
    api.nvim_buf_set_lines(asked.buf, 0, -1, false, { "Card" })
    vim.cmd(COMMANDS[2])
    assert.is_truthy(said[1]:find("needs telescope.nvim", 1, true))
  end)

  it("hands everything to Telescope when it is there", function()
    local calls = {}
    telescope({
      find_files = function(o)
        calls[#calls + 1] = o
      end,
      live_grep = function(o)
        calls[#calls + 1] = o
      end,
    })
    api.nvim_buf_set_lines(asked.buf, 0, -1, false, { "Card" })
    press(LEADER .. "aC")
    press(LEADER .. "aL")
    press(LEADER .. "aP")
    vim.cmd(COMMANDS[1])
    vim.cmd(COMMANDS[2])
    local components = {
      prompt_title = "Astro Components",
      search_dirs = { "src/components" },
      file_ignore_patterns = { "%.test%.", "%.spec%." },
    }
    assert.are.same({
      components,
      { prompt_title = "Astro Layouts", search_dirs = { "src/layouts" } },
      { prompt_title = "Astro Pages", search_dirs = { "src/pages" } },
      components,
      { prompt_title = "Component Usage: Card", default_text = "<Card" },
    }, calls)
    assert.is_nil(chooser)
  end)
end)
