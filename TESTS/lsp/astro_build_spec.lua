---@diagnostic disable: missing-fields
--- `:AstroBuild`, `:AstroBuildCancel` and `:AstroDevStop`
--- (lsp.languages.webdev.astro.build): the programs run in the background and
--- the editor never waits for them. `testing perf` measured a freeze at both
--- starts (`vim.system():wait()`), for a real build its whole duration.
---
--- No real astro or pkill: `vim.system` is a stand-in whose `wait()` throws and
--- whose end the case calls by hand (`job.finish`). A command that waits for
--- its program is red here twice: the throw, and a start without an exit
--- callback.

---@class AstroBuildSpec.Job
---@field argv string[]
---@field opts table
---@field on_exit fun(res: table)|nil
---@field killed string[]
---@field finish fun(code: integer, stdout?: string, stderr?: string, signal?: integer)
---@field wait fun()
---@field kill fun(self: AstroBuildSpec.Job, signal: string)
---@field is_closing fun(): boolean

describe("lsp.languages.webdev.astro.build", function()
  local saved = {}
  ---@type string[]
  local notes
  ---@type AstroBuildSpec.Job[]
  local jobs
  ---@type boolean  the next vim.system call raises (a program that cannot be started)
  local spawn_fails

  before_each(function()
    notes, jobs, spawn_fails = {}, {}, false
    saved.system, saved.executable, saved.notify = vim.system, vim.fn.executable, vim.notify
    local safe_cmd = require("lsp.core.safe_cmd")
    saved.find = safe_cmd.find
    ---@diagnostic disable-next-line: duplicate-set-field
    safe_cmd.find = function(name)
      if name == "astro" or name == "pkill" then
        return name
      end
      return saved.find(name)
    end

    ---@diagnostic disable-next-line: duplicate-set-field
    vim.notify = function(msg)
      notes[#notes + 1] = tostring(msg)
    end
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.fn.executable = function(name)
      if name == "astro" or name == "pkill" then
        return 1
      end
      return saved.executable(name)
    end
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.system = function(argv, opts, on_exit)
      if spawn_fails then
        error("ENOENT: no such file or directory (cmd): '" .. argv[1] .. "'")
      end
      ---@type AstroBuildSpec.Job
      local job = { argv = argv, opts = opts or {}, on_exit = on_exit, killed = {} }
      function job.wait()
        error("vim.system():wait() blocks the editor", 2)
      end
      function job.kill(_, signal)
        job.killed[#job.killed + 1] = signal
      end
      function job.is_closing()
        return false
      end
      function job.finish(code, stdout, stderr, signal)
        if stderr and job.opts.stderr then
          job.opts.stderr(nil, stderr)
          job.opts.stderr(nil, nil)
        end
        if job.on_exit then
          job.on_exit({ code = code, signal = signal or 0, stdout = stdout or "" })
        end
      end
      jobs[#jobs + 1] = job
      return job
    end

    require("lsp.languages.webdev.astro.usercmds").setup()
  end)

  after_each(function()
    vim.system, vim.fn.executable, vim.notify = saved.system, saved.executable, saved.notify
    require("lsp.core.safe_cmd").find = saved.find
    for _, name in ipairs({ "AstroDevStart", "AstroDevStop", "AstroBuild", "AstroBuildCancel" }) do
      pcall(vim.api.nvim_del_user_command, name)
    end
    for _, name in ipairs({
      "AstroPreview",
      "AstroNewComponent",
      "AstroNewPage",
      "AstroListComponents",
      "AstroFindUsage",
      "AstroCheckStructure",
    }) do
      pcall(vim.api.nvim_del_user_command, name)
    end
    package.loaded["lsp.languages.webdev.astro.usercmds"] = nil
    package.loaded["lsp.languages.webdev.astro.build"] = nil
  end)

  ---@param text string
  ---@return boolean
  local function said(text)
    return table.concat(notes, "\n"):find(text, 1, true) ~= nil
  end

  ---@param text string
  local function wait_for(text)
    vim.wait(2000, function()
      return said(text)
    end, 5)
    assert(said(text), ("never said %q: %s"):format(text, vim.inspect(notes)))
  end

  it(":AstroBuild returns at once and says the output when the build ends", function()
    vim.cmd("AstroBuild")

    assert.are.equal(1, #jobs)
    assert.is_function(jobs[1].on_exit, "astro build was started without an exit callback")
    assert.are.equal("build", jobs[1].argv[2])
    assert.is_false(said("blocks the editor"), "the command waited: " .. vim.inspect(notes))
    assert.is_true(require("lsp.languages.webdev.astro.build").building())
    assert.is_false(said("built 3 page(s)"))

    jobs[1].finish(0, "built 3 page(s)")
    wait_for("built 3 page(s)")
    assert.is_false(require("lsp.languages.webdev.astro.build").building())
  end)

  -- `res.stdout or res.stderr` never reached stderr: the output is "" for an
  -- empty stream, and "" is truthy in Lua. A failing build showed an empty INFO
  -- notification and swallowed the reason.
  it("reports the exit code and what a failed build wrote to stderr", function()
    vim.cmd("AstroBuild")
    jobs[1].finish(1, "", "Could not resolve @/layouts/Layout.astro")
    wait_for("astro build exited 1")
    assert.is_true(said("Could not resolve @/layouts/Layout.astro"), vim.inspect(notes))
  end)

  -- libuv reports a program a signal ended as exit code 0 plus the signal: an
  -- OOM-killed build read as a success and showed its half output as the result.
  it("a build a signal ended is not a success", function()
    vim.cmd("AstroBuild")
    jobs[1].finish(0, "building page 1 of 3", nil, 9)
    wait_for("astro build exited 137")
  end)

  it("refuses a second build while one runs", function()
    vim.cmd("AstroBuild")
    vim.cmd("AstroBuild")
    assert.are.equal(1, #jobs)
    assert.is_true(said("already running"), vim.inspect(notes))

    jobs[1].finish(0, "ok")
    wait_for("ok")
    vim.cmd("AstroBuild")
    assert.are.equal(2, #jobs, "a finished build kept blocking the next one")
    jobs[2].finish(0, "again")
    wait_for("again")
  end)

  it(":AstroBuildCancel stops the build and says so", function()
    vim.cmd("AstroBuild")
    vim.cmd("AstroBuildCancel")
    assert.are.same({ "sigterm" }, jobs[1].killed)

    -- the killed program ends; that end reads as a cancel, not as a failure
    jobs[1].finish(143)
    wait_for("astro build cancelled")
    assert.is_false(said("astro build exited"), vim.inspect(notes))
    assert.is_false(require("lsp.languages.webdev.astro.build").building())
  end)

  it("a cancel that overtakes a build that just succeeded still reads as cancelled", function()
    vim.cmd("AstroBuild")
    jobs[1].finish(0, "built")
    -- the end is scheduled, not yet delivered
    vim.cmd("AstroBuildCancel")
    wait_for("astro build cancelled")
    assert.is_false(said("built"), vim.inspect(notes))
  end)

  it("quitting Neovim stops a running build", function()
    vim.cmd("AstroBuild")
    vim.api.nvim_exec_autocmds("VimLeavePre", { group = "AstroRun.build" })
    assert.are.same({ "sigterm" }, jobs[1].killed)
    jobs[1].finish(143)
    wait_for("astro build cancelled")
  end)

  it("says why when astro cannot be started", function()
    spawn_fails = true
    vim.cmd("AstroBuild")
    wait_for("astro build exited -1")
    assert.is_true(said("ENOENT"), vim.inspect(notes))
    assert.is_false(require("lsp.languages.webdev.astro.build").building())
  end)

  it(":AstroDevStop runs pkill -f 'astro dev' in the background", function()
    vim.cmd("AstroDevStop")
    assert.are.equal(1, #jobs)
    assert.are.same(
      { "pkill", "-f", "astro dev" },
      {
        (jobs[1].argv[1] or ""):match("[^/\\]*$"):match("^[^.]*"),
        jobs[1].argv[2],
        jobs[1].argv[3],
      }
    )
    assert.is_function(jobs[1].on_exit, "pkill was started without an exit callback")
    assert.is_false(said("Astro dev server stopped"))

    jobs[1].finish(0)
    wait_for("Astro dev server stopped")
  end)

  it(":AstroDevStop says when no dev server was running", function()
    vim.cmd("AstroDevStop")
    jobs[1].finish(1)
    wait_for("No Astro dev server was running")
    assert.is_false(said("Astro dev server stopped"))
  end)

  -- npm puts an extensionless sh shim next to `astro.cmd`; `exepath("astro")`
  -- takes the shim, which Windows cannot start (ENOENT), although
  -- `executable("astro")` is 1.
  it("starts astro.cmd on Windows when npm put a shim next to it", function()
    vim.fn.executable = saved.executable
    require("lsp.core.safe_cmd").find = saved.find
    local dir = vim.fs.normalize(vim.fn.tempname()) .. "_astro_bin"
    vim.fn.mkdir(dir, "p")
    vim.fn.writefile({ "#!/bin/sh", 'exec node "$0" "$@"' }, dir .. "/astro")
    vim.fn.writefile({ "@echo off" }, dir .. "/astro.cmd")
    local path = vim.env.PATH
    local sep = require("lib.nvim.cross.platform.is_windows")() and ";" or ":"
    vim.env.PATH = dir .. sep .. path
    local ok, program = pcall(require("lsp.languages.webdev.astro.build").program, "astro")
    vim.env.PATH = path
    vim.fn.delete(dir, "rf")
    assert(ok, program)

    if require("lib.nvim.cross.platform.is_windows")() then
      assert.are.equal("astro.cmd", vim.fs.basename(program):lower())
    else
      assert.are.equal("astro", program)
    end
  end)
end)
