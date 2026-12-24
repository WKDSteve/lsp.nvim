--- A folder may really be called `$NAME`. With a variable of that name set,
--- `vim.fs.find`, `vim.fs.root`, `vim.fs.dir` and `vim.fs.normalize` answer
--- with the folder its value names, and a program was started there. Every case
--- has both folders, the real `$NAME` one and the one the value names. What a
--- person typed or configured is still expanded, once.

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
    base = vim.uv.fs_realpath(base)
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
      local exepath = vim.fn.exepath
      stub(vim.fn, "exepath", function(name)
        return name == "glob.cmd" and literal .. "/npm/glob.cmd" or exepath(name)
      end)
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
end)
