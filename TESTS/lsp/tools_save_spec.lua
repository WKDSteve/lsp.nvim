--- eslint and prettier save a modified buffer before they rewrite its file.
--- That write must not force its way over what `:w` would stop at.

describe("lsp.tools.eslint_prettier: saving before a tool runs", function()
  local api = vim.api
  local saved, spawned, said, dir, buf, home

  local MODS = {
    "lsp.tools.eslint_prettier.eslint.fix",
    "lsp.tools.eslint_prettier.prettier.format",
  }

  before_each(function()
    saved = {
      spawn = package.loaded["lib.nvim.cross.uv.spawn_capture"],
      notify = vim.notify,
    }
    spawned, said = {}, {}
    vim.notify = function(msg)
      said[#said + 1] = tostring(msg)
    end
    package.loaded["lib.nvim.cross.uv.spawn_capture"] = function(argv)
      spawned[#spawned + 1] = argv[1]
    end
    for _, mod in ipairs(MODS) do
      package.loaded[mod] = nil
    end
    require("lsp.tools.eslint_prettier.eslint").set_eslint_bin("ESLINT")
    require("lsp.tools.eslint_prettier.prettier").set_prettier_bin("PRETTIER")
    dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    vim.fn.writefile({ "{}" }, dir .. "/package.json")
    vim.fn.writefile({ "on disk" }, dir .. "/a.ts")
    -- Not `:edit`: it would take over the empty start buffer, and deleting it
    -- afterwards leaves a new one behind.
    home = api.nvim_get_current_buf()
    buf = vim.fn.bufadd(dir .. "/a.ts")
    vim.fn.bufload(buf)
    api.nvim_set_current_buf(buf)
    api.nvim_buf_set_lines(buf, 0, -1, false, { "typed" })
  end)

  after_each(function()
    api.nvim_set_current_buf(home)
    pcall(api.nvim_buf_delete, buf, { force = true })
    package.loaded["lib.nvim.cross.uv.spawn_capture"], vim.notify = saved.spawn, saved.notify
    for _, mod in ipairs(MODS) do
      package.loaded[mod] = nil
    end
  end)

  it("eslint leaves a read-only file alone and says so", function()
    vim.bo[buf].readonly = true
    local code
    require("lsp.tools.eslint_prettier.eslint.fix").eslint_fix(buf, function(c)
      code = c
    end)
    assert.are.same({ "on disk" }, vim.fn.readfile(dir .. "/a.ts"))
    assert.are.same({}, spawned)
    assert.are.equal(1, code)
    assert.is_truthy(table.concat(said):find("not saved", 1, true))
  end)

  it("prettier leaves a read-only file alone and says so", function()
    vim.bo[buf].readonly = true
    require("lsp.tools.eslint_prettier.prettier.format").prettier_format(buf)
    assert.are.same({ "on disk" }, vim.fn.readfile(dir .. "/a.ts"))
    assert.are.same({}, spawned)
    assert.is_truthy(table.concat(said):find("not saved", 1, true))
  end)

  it("saves and starts the tool when nothing is in the way", function()
    require("lsp.tools.eslint_prettier.prettier.format").prettier_format(buf)
    assert.are.same({ "typed" }, vim.fn.readfile(dir .. "/a.ts"))
    assert.are.same({ "PRETTIER" }, spawned)
  end)
end)
