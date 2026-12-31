--- A folder may really be called `$NAME`. With a variable of that name set,
--- `vim.fs.find`, `vim.fs.root`, `vim.fs.dir` and `vim.fs.normalize` answer
--- with the folder its value names, and a program was started there. Every case
--- has both folders, the real `$NAME` one and the one the value names. What a
--- person typed or configured is still expanded, once.

local file_uri = require("lib.nvim.uri")
local tracker = dofile(vim.fn.getcwd() .. "/TESTS/support/scratch.lua")

local NAME, OUTER = "LSP_NVIM_LITERAL_SPEC", "LSP_NVIM_LITERAL_SPEC_OUTER"

describe("a folder called $NAME", function()
  local done_tracking, base, literal, foreign, cwd
  ---@type (fun())[]
  local undo

  --- Replace `tbl[key]` until the case is over.
  local function stub(tbl, key, value)
    local before = tbl == vim.env and vim.env[key] or rawget(tbl, key)
    undo[#undo + 1] = function()
      tbl[key] = before
    end
    tbl[key] = value
  end

  --- The same file in both folders.
  local function both(rel, text)
    for _, dir in ipairs({ literal, foreign }) do
      vim.fn.mkdir(vim.fs.dirname(dir .. "/" .. rel), "p")
      vim.fn.writefile({ text or "" }, dir .. "/" .. rel)
    end
  end

  local function buffer(path)
    local bufnr = vim.fn.bufadd(path)
    vim.fn.bufload(bufnr)
    vim.api.nvim_set_current_buf(bufnr)
    return bufnr
  end

  before_each(function()
    done_tracking = tracker.track()
    undo = {}
    cwd = vim.uv.cwd()
    base = vim.fn.tempname()
    vim.fn.mkdir(base, "p")
    -- with "/" on Windows, too: that is how the modules answer
    base = vim.fs.normalize(vim.uv.fs_realpath(base), { expand_env = false })
    literal, foreign = base .. "/$" .. NAME, base .. "/val"
    vim.fn.mkdir(literal, "p")
    vim.fn.mkdir(foreign, "p")
    vim.env[NAME] = "val"
  end)

  after_each(function()
    for i = #undo, 1, -1 do
      undo[i]()
    end
    vim.env[NAME], vim.env[OUTER] = nil, nil
    vim.uv.chdir(cwd)
    done_tracking()
    vim.fn.delete(base, "rf")
  end)

  it("eslint and prettier are started in the project of the buffer", function()
    both("package.json", '{ "eslintConfig": {}, "prettier": {} }')
    both("src/a.ts", "const a = 1")
    local buf = buffer(literal .. "/src/a.ts")
    local started = {}
    stub(package.loaded, "lib.nvim.cross.uv.spawn_capture", function(argv, opts)
      started[argv[1]] = { cwd = opts.cwd, file = argv[3] }
    end)
    stub(package.loaded, "lsp.tools.eslint_prettier.eslint.fix", nil)
    stub(package.loaded, "lsp.tools.eslint_prettier.prettier.format", nil)
    stub(require("lsp.tools.eslint_prettier.eslint"), "get_eslint_bin", function()
      return "ESLINT"
    end)
    stub(require("lsp.tools.eslint_prettier.prettier"), "get_prettier_bin", function()
      return "PRETTIER"
    end)

    require("lsp.tools.eslint_prettier.eslint.fix").eslint_fix(buf)
    require("lsp.tools.eslint_prettier.prettier.format").prettier_format(buf)

    local want = { cwd = literal, file = literal .. "/src/a.ts" }
    assert.are.same({ ESLINT = want, PRETTIER = want }, started)
  end)

  it("`flutter run` is started in the project of the buffer", function()
    both("app/pubspec.yaml", "name: app")
    both("app/packages/x/.git", "gitdir: elsewhere")
    both("app/packages/x/lib/main.dart")
    both("tool/.git", "gitdir: elsewhere")
    both("tool/bin/main.dart")
    local started = {}
    stub(vim.fn, "jobstart", function(_, opts)
      started[#started + 1] = opts.cwd
      return 1
    end)
    -- whether or not flutter is installed here
    stub(require("lsp.core.server_cmd"), "path", function(name)
      return name
    end)
    stub(package.loaded, "lsp.languages.app.dart", nil)
    local run = require("lsp.languages.app.dart")._run_or_focus

    buffer(literal .. "/app/packages/x/lib/main.dart")
    run()
    -- the pubspec above wins over the nearer `.git`, as before
    assert.are.same({ literal .. "/app" }, started)

    package.loaded["lsp.languages.app.dart"] = nil
    buffer(literal .. "/tool/bin/main.dart")
    require("lsp.languages.app.dart")._run_or_focus()
    assert.are.equal(literal .. "/tool", started[2])
  end)

  it("omnisharp gets the project of the buffer", function()
    both("proj/App.csproj")
    both("proj/src/Q.cs")
    both("repo/.git", "gitdir: elsewhere")
    both("repo/src/Q.cs")
    local real = vim.fn.executable
    stub(vim.fn, "executable", function(name)
      return name == "omnisharp" and 1 or real(name)
    end)
    stub(package.loaded, "lsp.servers.csharp", nil)
    local config
    -- a table, which the module checks for, that takes the registration
    stub(
      vim.lsp,
      "config",
      setmetatable({}, {
        __call = function(_, _, cfg)
          config = cfg
        end,
      })
    )
    require("lsp.servers.csharp").setup({}, { enable = false })

    local got = {}
    for _, rel in ipairs({ "proj/src/Q.cs", "repo/src/Q.cs" }) do
      config.root_dir(buffer(literal .. "/" .. rel), function(root)
        got[#got + 1] = root
      end)
    end
    assert.are.same({ literal .. "/proj", literal .. "/repo" }, got)
  end)

  it("lua_ls and marksman get the project of the buffer", function()
    both("vcs/.git", "gitdir: elsewhere")
    both("vcs/lua/stylua.toml")
    both("vcs/lua/a.lua")
    both("tool/stylua.toml")
    both("tool/lua/a.lua")
    both("notes/.marksman.toml")
    both("notes/sub/a.md")
    stub(package.loaded, "lsp.core.root_scope", {
      get = function()
        return "git"
      end,
    })
    stub(package.loaded, "lsp.servers.lua_ls.rootresolver", nil)
    local lua_ls = require("lsp.servers.lua_ls.rootresolver")
    assert.are.equal(literal .. "/vcs", lua_ls(buffer(literal .. "/vcs/lua/a.lua")))
    assert.are.equal(literal .. "/tool", lua_ls(buffer(literal .. "/tool/lua/a.lua")))
    local marksman = require("lsp.servers.marksman.rootresolver")()
    assert.are.equal(literal .. "/notes", marksman(buffer(literal .. "/notes/sub/a.md")))
  end)

  it("a server started by hand gets the project of the buffer from `root_markers`", function()
    both("far/.first")
    both("far/near/.second")
    both("far/near/.third")
    both("far/near/src/a.txt")
    local buf = buffer(literal .. "/far/near/src/a.txt")
    local name, root = "literal_root_stub", nil
    stub(vim.lsp, "start", function(config)
      root = config.root_dir
      return 1
    end)
    local function root_for(markers)
      vim.lsp.config(name, { cmd = { vim.v.progpath }, root_markers = markers })
      root = nil
      assert.is_true((require("lsp.core.supervisor").start(name, buf)))
      return root
    end
    assert.are.equal(literal .. "/far", root_for({ ".first", ".second" }), "in their order")
    assert.are.equal(literal .. "/far/near", root_for({ { ".first", ".second" } }), "one priority")
    local by_test = function(entry, dir)
      return entry == ".third" and dir == literal .. "/far/near"
    end
    assert.are.equal(literal .. "/far/near", root_for({ by_test }))
    assert.is_nil(root_for({ ".no-such-marker-anywhere" }))
  end)

  describe("on Windows", function()
    before_each(function()
      local has = vim.fn.has
      stub(vim.fn, "has", function(feature)
        return feature == "win32" and 1 or has(feature)
      end)
      local stdpath = vim.fn.stdpath
      stub(vim.fn, "stdpath", function(what)
        return what == "data" and literal or stdpath(what)
      end)
    end)

    it("the script of a Node server is the one beside its shim", function()
      local shim = '"%_prog%"  "%dp0%\\..\\srv\\main.js" %*'
      both("mason/packages/srv/node_modules/.bin/srv.cmd", shim)
      both("mason/packages/srv/node_modules/srv/main.js")
      local cmd = assert(require("lsp.core.mason_node").cmd("srv"))
      assert.are.equal(literal .. "/mason/packages/srv/node_modules/srv/main.js", cmd[#cmd])

      -- installed with `npm install -g`
      both("npm/glob.cmd", '"%_prog%"  "%dp0%\\node_modules\\glob\\main.js" %*')
      both("npm/node_modules/glob/main.js")
      stub(vim.env, "PATH", literal .. "/npm")
      cmd = assert(require("lsp.core.mason_node").cmd("glob"))
      assert.are.equal(literal .. "/npm/node_modules/glob/main.js", cmd[#cmd])

      -- the check against the working directory compares the two real folders
      vim.uv.chdir(foreign .. "/npm")
      assert.is_table(require("lsp.core.mason_node").cmd("glob"))
      vim.uv.chdir(literal .. "/npm")
      assert.is_nil(require("lsp.core.mason_node").cmd("glob"))
    end)

    it("a server executable is the one that was found", function()
      both("mason/packages/x/x.exe")
      local exe = literal .. "/mason/packages/x/x.exe"
      assert.are.equal(exe, require("lsp.core.direct_exe").resolve("x", { exe }))
    end)
  end)

  it("a server is told about the files and folders of the buffer's project", function()
    both(".git/HEAD")
    both("a.lua", "return 1")
    both("package.json", "{}")
    both("packages/web/package.json", "{}")
    vim.fn.writefile({ "return 2" }, foreign .. "/foreign.lua")
    vim.fn.writefile({ "return 2" }, literal .. "/mine.lua")
    local buf = buffer(literal .. "/a.lua")
    local sent, folders = {}, {}
    local client = {
      id = 4711,
      name = "stub",
      config = { filetypes = { "lua" } },
      attached_buffers = { [buf] = true },
      workspace_folders = {},
      server_capabilities = {
        workspace = { workspaceFolders = { supported = true, changeNotifications = true } },
        textDocumentSync = 1,
      },
      is_stopped = function()
        return false
      end,
      supports_method = function()
        return true
      end,
      notify = function(_, method, params)
        if method == "textDocument/didOpen" then
          sent[#sent + 1] =
            vim.fs.normalize(file_uri.to_fname(params.textDocument.uri), { expand_env = false })
        end
        return true
      end,
      _add_workspace_folder = function(_, dir)
        folders[#folders + 1] = dir
      end,
    }
    stub(vim.lsp, "get_clients", function()
      return { client }
    end)
    stub(vim.lsp, "get_client_by_id", function()
      return client
    end)

    assert.is_true((require("lsp.core.workspace_diagnostics").populate_now(buf)))
    vim.wait(2000, function()
      return vim.list_contains(sent, literal .. "/mine.lua")
        or vim.list_contains(sent, foreign .. "/foreign.lua")
    end, 10)
    assert.is_true(vim.list_contains(sent, literal .. "/mine.lua"), vim.inspect(sent))

    local workspace = require("lsp.core.workspace_folders")
    vim.fn.delete(foreign .. "/packages", "rf")
    local offered = workspace.candidates(buf)
    assert.is_true(vim.list_contains(offered, literal), vim.inspect(offered))
    assert.is_true(vim.list_contains(offered, literal .. "/packages/web"), vim.inspect(offered))
    assert.is_true((workspace.add(literal, buf)))
    assert.are.same({ literal }, folders)
  end)

  it("the project of the working directory and its settings file are its own", function()
    both(".git/HEAD")
    both("sub/x")
    vim.fn.writefile({ "{}" }, foreign .. "/.nvim-lsp.json")
    vim.fn.mkdir(foreign .. "/other")
    vim.uv.chdir(literal .. "/sub")
    assert.are.equal(literal, (require("lsp.core.workspace_projects").resolve(".")))
    stub(vim.env, "REPOS_DIR", literal)
    assert.are.same({ "sub" }, require("lsp.core.workspace_projects").repo_names())
    local project = require("lsp.config.project")
    assert.is_nil(project.find(".nvim-lsp.json", literal .. "/sub"))
    vim.fn.writefile({ "{}" }, literal .. "/.nvim-lsp.json")
    assert.are.equal(
      literal .. "/.nvim-lsp.json",
      project.find(".nvim-lsp.json", literal .. "/sub")
    )
  end)

  it("a typed or configured project is expanded, once", function()
    -- the value names a folder whose own name holds the name of the other variable
    vim.env[OUTER] = literal
    stub(package.loaded, "lsp.core.workspace_projects", nil)
    local projects = require("lsp.core.workspace_projects")
    assert.are.equal(literal, (projects.resolve("$" .. OUTER)))
    vim.uv.chdir(base)
    assert.are.equal(foreign, (projects.resolve("$" .. NAME)))

    assert.are.same({}, projects.seed({ ["$" .. OUTER .. "/a"] = false, ["~/b"] = false }))
    local seen = {}
    for _, entry in ipairs(projects.list()) do
      seen[entry.path] = entry.enabled
    end
    assert.are.same({
      [literal .. "/a"] = false,
      [vim.fs.normalize(vim.uv.os_homedir()) .. "/b"] = false,
    }, seen)
    assert.is_false((projects.state_of(literal .. "/a/x.lua")))
  end)
end)
