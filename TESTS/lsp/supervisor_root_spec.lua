--- `:Lsp start`, `restart`, `recover` and the restart after a crash all go through `supervisor.start`. A config that
--- names its root with `root_markers` has to get the same root there as from `vim.lsp.enable`: without it the server
--- runs in single-file mode, and the next file of the project starts a second one beside it.

local stub = dofile(vim.fn.getcwd() .. "/TESTS/support/stub_server.lua")

describe("the root of a server started by hand", function()
  local name = "root_markers_stub"
  local dir, buf
  local supervisor = require("lsp.core.supervisor")

  before_each(function()
    dir = vim.fs.normalize(vim.fn.tempname())
    vim.fn.mkdir(dir .. "/src", "p")
    dir = vim.fs.normalize(vim.uv.fs_realpath(dir))
    vim.fn.writefile({}, dir .. "/.stub-root")
    vim.fn.writefile({ "x" }, dir .. "/src/a.txt")
    vim.lsp.config(name, { cmd = stub.cmd({ name = name }), root_markers = { ".stub-root" } })
    buf = vim.fn.bufadd(dir .. "/src/a.txt")
    vim.fn.bufload(buf)
  end)

  after_each(function()
    for _, client in ipairs(vim.lsp.get_clients({ name = name })) do
      client:stop(true)
    end
    vim.wait(2000, function()
      return #vim.lsp.get_clients({ name = name }) == 0
    end, 10)
    vim.api.nvim_buf_delete(buf, { force = true })
    vim.fn.delete(dir, "rf")
  end)

  ---@return vim.lsp.Client[]
  local function clients()
    return vim.lsp.get_clients({ name = name })
  end

  ---@param client vim.lsp.Client|nil
  local function root_of(client)
    return client and client.root_dir and vim.fs.normalize(client.root_dir) or "no root"
  end

  ---@param fields table
  local function configure(fields)
    vim.lsp.config[name] = vim.tbl_extend(
      "force",
      { cmd = stub.cmd({ name = name }), filetypes = { "txt_stub" } },
      fields
    )
  end

  it("is the folder of the marker", function()
    assert.is_true((supervisor.start(name, buf)))
    assert.are.equal(dir, root_of(clients()[1]))
    assert.are.equal(1, #(clients()[1].workspace_folders or {}))
    assert.is_nil(vim.lsp.config[name].root_dir, "the registered config stays as it is")
  end)

  it("is none when no marker is found: the server starts as before", function()
    configure({ root_markers = { ".no-such-marker-anywhere" } })
    assert.is_true((supervisor.start(name, buf)))
    assert.are.equal("no root", root_of(clients()[1]))
  end)

  for _, how in ipairs({ "root_markers", "a function", "a function that answers later" }) do
    it("is the one Neovim itself would take, from " .. how, function()
      local fields = { root_markers = { ".stub-root" } }
      if how ~= "root_markers" then
        fields = {
          root_dir = function(bufnr, on_dir)
            local found = vim.fs.root(bufnr, ".stub-root")
            if how == "a function" then
              return on_dir(found)
            end
            vim.defer_fn(function()
              on_dir(found)
            end, 50)
          end,
        }
      end
      configure(fields)
      assert.is_true((supervisor.start(name, buf)))
      local first = clients()[1]
      assert.are.equal(dir, root_of(first))

      -- the second file of the project, attached by Neovim
      vim.fn.writefile({ "y" }, dir .. "/src/b.txt")
      local second = vim.fn.bufadd(dir .. "/src/b.txt")
      vim.fn.bufload(second)
      vim.lsp.enable(name)
      vim.bo[second].filetype = "txt_stub"
      vim.wait(2000, function()
        return #vim.lsp.get_clients({ name = name, bufnr = second }) > 0
      end, 10)
      local ids = vim.tbl_map(function(c)
        return c.id
      end, clients())
      vim.lsp.enable(name, false)
      vim.api.nvim_buf_delete(second, { force = true })
      assert.are.same({ first.id }, ids, "one server for both files")
    end)
  end

  it("an answer after the wait still starts the server, a refusal never does", function()
    local answer
    configure({
      root_dir = function(_, on_dir)
        answer = on_dir
      end,
    })
    assert.is_false((supervisor.start(name, buf)))
    assert.are.equal(0, #clients())
    answer(dir)
    vim.wait(2000, function()
      return #clients() > 0
    end, 10)
    assert.are.equal(dir, root_of(clients()[1]))
  end)
end)
