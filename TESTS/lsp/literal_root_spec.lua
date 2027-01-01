--- `vim.lsp.enable` finds the root of a server with `root_markers` itself, and expands a folder that is really called
--- `$NAME` on the way: the server ran in the folder the variable names. Real starts with the in-process stub server.

local S = dofile(vim.fn.getcwd() .. "/TESTS/support/stub_server.lua")
local tracker = dofile(vim.fn.getcwd() .. "/TESTS/support/scratch.lua")

local NAME, FT = "LSP_NVIM_LITERAL_ROOT", "literalrootft"

describe("the root of a server Neovim starts by itself", function()
  local done_tracking, base, literal, foreign, plain, name
  local count = 0

  local function write(path)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    vim.fn.writefile({ "" }, path)
  end

  local function open(path)
    write(path)
    -- Not `:edit`: on Windows `fnameescape` leaves the `$` alone, and the variable would be put in here already.
    vim.cmd.buffer(vim.fn.bufadd(path))
    assert.are.equal(path, vim.fs.normalize(vim.api.nvim_buf_get_name(0), { expand_env = false }))
    vim.bo.filetype = FT
    return vim.api.nvim_get_current_buf()
  end

  --- Register `config` the way the server modules do, and enable it.
  local function register(config)
    require("lsp.core.server_cmd").config(
      name,
      vim.tbl_extend("keep", config or {}, {
        cmd = S.cmd({ name = name }),
        filetypes = { FT },
        root_markers = { ".first", ".second" },
      })
    )
    vim.lsp.enable(name)
  end

  --- The client of this case on `buf`, once it runs.
  local function client(buf)
    local found
    vim.wait(2000, function()
      found = vim.lsp.get_clients({ bufnr = buf, name = name })[1]
      return found ~= nil and found.initialized
    end, 5)
    return assert(found, "no server was started")
  end

  before_each(function()
    done_tracking = tracker.track()
    count = count + 1
    name = "literal_root_stub_" .. count
    package.loaded["lsp.core.literal_root"] = nil
    base = vim.fn.tempname()
    vim.fn.mkdir(base, "p")
    base = vim.fs.normalize(vim.uv.fs_realpath(base), { expand_env = false })
    literal, foreign, plain = base .. "/$" .. NAME, base .. "/val", base .. "/plain"
    vim.env[NAME] = "val"
    for _, dir in ipairs({ literal, foreign, plain }) do
      write(dir .. "/app/.first")
    end
  end)

  after_each(function()
    vim.lsp.enable(name, false)
    for _, c in ipairs(vim.lsp.get_clients({ name = name })) do
      c:stop(true)
    end
    vim.wait(500, function()
      return #vim.lsp.get_clients({ name = name }) == 0
    end, 5)
    pcall(vim.api.nvim_del_augroup_by_name, "lsp_nvim_literal_root")
    vim.env[NAME] = nil
    done_tracking()
    vim.fn.delete(base, "rf")
  end)

  it("is the project of the buffer in a folder called $NAME", function()
    register()
    assert.are.equal(literal .. "/app", client(open(literal .. "/app/src/a.txt")).root_dir)
  end)

  it("is right for a buffer that was open before the server was registered", function()
    local buf = open(literal .. "/app/src/a.txt")
    register()
    -- What `vim.lsp.enable` does at once in an editor that has started; only its own group hears it.
    vim.cmd.doautoall("nvim.lsp.enable FileType")
    assert.are.equal(literal .. "/app", client(buf).root_dir)
  end)

  it("is the same one by hand and by itself: one server, not two", function()
    register()
    local buf = open(literal .. "/app/src/a.txt")
    local first = client(buf)
    assert.is_true((require("lsp.core.supervisor").start(name, buf)))
    assert.are.equal(first.id, client(open(literal .. "/app/src/b.txt")).id)
    assert.are.equal(1, #vim.lsp.get_clients({ name = name }))
  end)

  it("is none when the buffer is in no project, whatever the other folder holds", function()
    write(foreign .. "/alone/.second")
    register()
    assert.is_nil(client(open(literal .. "/alone/a.txt")).root_dir)
  end)

  it("follows `root_markers` that were set later", function()
    register()
    write(literal .. "/app/deep/.own")
    vim.lsp.config(name, { root_markers = { ".own" } })
    assert.are.equal(literal .. "/app/deep", client(open(literal .. "/app/deep/a.txt")).root_dir)
  end)

  it("leaves a config alone that finds its root itself", function()
    register({
      root_dir = function(_, on_dir)
        on_dir(plain)
      end,
    })
    assert.are.equal(plain, client(open(literal .. "/app/src/a.txt")).root_dir)
  end)

  it("stays with Neovim as long as no path has a `$`", function()
    register()
    assert.are.equal(plain .. "/app", client(open(plain .. "/app/src/a.txt")).root_dir)
    assert.is_nil(vim.lsp.config[name].root_dir)
    -- and afterwards it is still the same root
    client(open(literal .. "/app/src/a.txt"))
    assert.are.equal(plain .. "/app", client(open(plain .. "/app/src/b.txt")).root_dir)
  end)

  it("without a project, a start by hand still runs without a root", function()
    register()
    open(literal .. "/app/src/a.txt")
    vim.lsp.enable(name, false)
    local buf = open(literal .. "/nowhere/a.txt")
    assert.is_true((require("lsp.core.supervisor").start(name, buf)))
    assert.is_nil(client(buf).root_dir)
  end)
end)
