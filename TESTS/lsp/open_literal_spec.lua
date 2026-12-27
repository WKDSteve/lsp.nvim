--- Every place that opens or writes a file takes its path by the letter, whatever a folder on the way is called: a
--- blank, a `$NAME` with that variable set, a line break, a leading `+`, `%`, `#`, `|`. What the config names is
--- expanded, once.

---@diagnostic disable: duplicate-set-field

local tracker = dofile(vim.fn.getcwd() .. "/TESTS/support/scratch.lua")

local NAME, ROOT = "LSP_NVIM_OPEN_SPEC", "LSP_NVIM_OPEN_SPEC_ROOT"
-- no `g:`: Windows takes no colon in a name
local MARK = "let lsp_open_spec = 1"
local names = { "a b", "$" .. NAME, "+" .. MARK, "50%", "a#b", "a'b" }
if vim.fn.has("win32") == 0 then
  -- the last one: `:edit` reads "`=" in its argument as the start of an expression, escaped or not
  vim.list_extend(names, { "a\n" .. MARK, "a|" .. MARK, "`=(`" })
end

describe("a path is taken by the letter", function()
  local base, done_tracking, home, commands
  local real = {
    log = vim.lsp.log.get_filename,
    stdpath = vim.fn.stdpath,
    notify = vim.notify,
  }

  before_each(function()
    done_tracking = tracker.track()
    commands = vim.api.nvim_get_commands({})
    home = vim.api.nvim_get_current_win()
    base = vim.fn.tempname()
    vim.env[NAME] = "val"
    vim.notify = function() end
    for _, name in ipairs(vim.list_extend({ "val" }, names)) do
      vim.fn.mkdir(base .. "/" .. name, "p")
      vim.fn.writefile({ "x", "*zz.tag*" }, base .. "/" .. name .. "/a.txt")
    end
    base = vim.fs.normalize(vim.uv.fs_realpath(base))
  end)

  after_each(function()
    vim.lsp.log.get_filename, vim.fn.stdpath, vim.notify = real.log, real.stdpath, real.notify
    vim.env[NAME], vim.env[ROOT], vim.g.lsp_open_spec = nil, nil, nil
    done_tracking()
    for name in pairs(vim.api.nvim_get_commands({})) do
      if not commands[name] then
        vim.api.nvim_del_user_command(name)
      end
    end
    vim.fn.delete(base, "rf")
  end)

  ---@return string
  local function shown()
    local name = vim.api.nvim_buf_get_name(0):gsub("\\", vim.fn.has("win32") == 1 and "/" or "\\")
    -- Neovim 0.13 names the buffer of an opened folder with a closing slash
    return (name:gsub("(.)/$", "%1"))
  end

  --- `open` with the folder of each name: the file `a.txt` of it is shown, in `count` windows.
  ---@param count integer
  ---@param open fun(dir: string): string|nil want  the path to see instead of `a.txt`
  local function each(count, open)
    local bad = {}
    for _, name in ipairs(names) do
      vim.api.nvim_set_current_win(home)
      vim.cmd("silent! only!")
      vim.cmd("enew!")
      local dir = base .. "/" .. name
      local ok, want = pcall(open, dir)
      local got, wins = shown(), #vim.api.nvim_list_wins()
      if not ok or got ~= (want or dir .. "/a.txt") or wins ~= count then
        bad[#bad + 1] = ("%s: %s, shown %s, %d windows"):format(
          vim.inspect(name),
          tostring(want),
          got,
          wins
        )
      end
      assert.is_nil(vim.g.lsp_open_spec, "nothing of the name is run: " .. name)
    end
    assert.are.same({}, bad)
  end

  local function log_in(dir)
    vim.lsp.log.get_filename = function()
      return dir .. "/a.txt"
    end
  end

  it(":Lsp log open", function()
    require("lsp.bindings.usrcmds").setup()
    each(2, function(dir)
      log_in(dir)
      vim.cmd("Lsp log open")
    end)
  end)

  it(":LspLog", function()
    require("lsp.usercmds").attach(true)
    each(2, function(dir)
      log_in(dir)
      vim.cmd("LspLog")
    end)
  end)

  --- The first entry of the winbar menu for `target`.
  local function menu(target)
    for _, item in ipairs(require("lsp.core.winbar.click").menu_items(home, target)) do
      if item.name == "Open in split" or item.name == "Open folder" then
        return item.cmd()
      end
    end
    error("no such entry")
  end

  it("the winbar menu, a file", function()
    each(2, function(dir)
      menu({ path = dir .. "/a.txt", kind = "file" })
    end)
  end)

  it("the winbar menu, a folder", function()
    each(1, function(dir)
      menu({ path = dir, kind = "folder" })
      return dir
    end)
  end)

  it("the page of a deprecated word", function()
    local word = require("lsp.tools.deprecated_help.word")
    each(2, function(dir)
      word.jump({ lines = {}, file = dir .. "/a.txt", tag = "zz.tag", lnum = 2 })
    end)
  end)

  it("the page of a deprecated word is not the one the variable points at", function()
    local help_float = require("lsp.tools.deprecated_help.help_float")
    local find_tags = help_float.find_tags
    help_float.find_tags = function()
      return { help = base .. "/val/a.txt" }
    end
    local file = base .. "/$" .. NAME .. "/a.txt"
    local ok, err = pcall(
      require("lsp.tools.deprecated_help.word").jump,
      { lines = {}, file = file, tag = "help", lnum = 2 }
    )
    help_float.find_tags = find_tags
    assert.is_true(ok, err)
    assert.are.equal(file, shown())
  end)

  it("a configured help page is expanded once", function()
    local word = require("lsp.tools.deprecated_help.word")
    vim.env[ROOT] = base .. "/$" .. NAME
    assert.are.equal(base .. "/$" .. NAME .. "/a.txt", word.resolve_page("$" .. ROOT .. "/a.txt"))
    assert.are.equal(base .. "/val/a.txt", word.resolve_page(base .. "/$" .. NAME .. "/a.txt"))
    local expanded = vim.fs.normalize(vim.uv.os_homedir()) .. "/lsp_open_spec_none.txt"
    local readable, asked = vim.fn.filereadable, nil
    vim.fn.filereadable = function(path)
      asked = path
      return 0
    end
    word.resolve_page("~/lsp_open_spec_none.txt")
    vim.fn.filereadable = readable
    assert.are.equal(expanded, asked)
  end)

  it("gw in the report of lspdoctor writes below the cache folder", function()
    local doctor = require("lsp.lspdoctor")
    local bad = {}
    local dir
    vim.fn.stdpath = function(what)
      return what == "cache" and dir or real.stdpath(what)
    end
    for _, name in ipairs(names) do
      vim.api.nvim_set_current_win(home)
      vim.cmd("silent! only!")
      dir = base .. "/" .. name
      doctor.buffer(0, true)
      local report = vim.api.nvim_buf_get_lines(0, 0, -1, false)
      local ok, err = pcall(vim.api.nvim_feedkeys, "gw", "xt", false)
      local written
      for _, file in ipairs(vim.fn.readdir(dir)) do
        if file:find("^lspdoctor_.*%.md$") then
          written = vim.fn.readfile(dir .. "/" .. file)
        end
      end
      if not ok or not vim.deep_equal(written, report) then
        bad[#bad + 1] = ("%s: %s"):format(vim.inspect(name), tostring(err))
      end
      assert.is_nil(vim.g.lsp_open_spec, "nothing of the name is run: " .. name)
    end
    assert.are.same({}, bad)
    assert.are.same(
      { "a.txt" },
      vim.fn.readdir(base .. "/val"),
      "the folder of the variable is left alone"
    )
  end)
end)
