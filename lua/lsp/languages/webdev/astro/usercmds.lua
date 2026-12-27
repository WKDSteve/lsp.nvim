---@module 'lsp.languages.webdev.astro.usercmds'
--- Astro user commands: `:AstroDevStart`/`Stop`/`Build`/`Preview` (a terminal
--- running the astro CLI), plus `:AstroNewComponent`/`NewPage` scaffolding
--- and `:AstroListComponents`/`FindUsage`.

local notify = require("lib.nvim.notify").create("[lsp.languages.webdev.astro.commands]")
local usercmd = require("lib.nvim.bindings.usercmd")
local find = require("lsp.languages.webdev.astro.find")

local uv = vim.uv or vim.loop

local M = {}

--- Where a new file was asked for. The prompt for its name stays open while
--- another window is entered, one with a directory of its own too.
---@class LspAstro.Asked
---@field win integer
---@field buf integer
---@field root string # The current directory of that window.

---@internal
---@return LspAstro.Asked
local function asked_here()
  return {
    win = vim.api.nvim_get_current_win(),
    buf = vim.api.nvim_get_current_buf(),
    root = vim.fn.getcwd(),
  }
end

---@internal
--- `:edit` without expansion, in the window the file was asked for in.
--- `fnameescape` is not enough: on Windows a `$NAME` in the path is expanded
--- however it is escaped.
---@param asked LspAstro.Asked
---@param path string relative to `asked.root`
local function edit(asked, path)
  local ok, err = pcall(vim.api.nvim_win_call, asked.win, function()
    vim.cmd({
      cmd = "edit",
      args = { asked.root .. "/" .. path },
      magic = { file = false, bar = false },
    })
  end)
  if not ok then
    notify.warn(("Could not open %s: %s"):format(path, err))
  end
end

--- Write `template` to `path`, creating the directories above it, and open it.
---
--- `vim.fn.writefile` creates no directories. Measured in a project without a
--- `src/` tree, which is every project before its first component:
--- `:AstroNewComponent Widget` and `:AstroNewPage about` both died with
--- "E482: Can't open file src/components/Widget.astro for writing: no such
--- file or directory", swallowed into a notification by the usercmd wrapper --
--- so the command that exists to create a file created nothing. A nested name
--- (`:AstroNewComponent ui/Button`) failed the same way even with
--- `src/components` present.
---
--- `:edit` gets the path as it is (`edit`): as a part of a command line, a name
--- with a space made Neovim open two files.
---
--- `path` is claimed with `O_CREAT|O_EXCL` before anything is written to it:
--- a plain existence check leaves a race window between checking and writing,
--- and a "New ..." command must never silently clobber whatever its target
--- name already refers to. `EEXIST` means someone else got there first (or
--- the component/page already existed) -- the existing file is opened,
--- untouched, rather than overwritten.
---
--- Nothing is created once the window it was asked for in is closed or shows
--- another buffer: there is no place left to open it in.
---@param asked LspAstro.Asked
---@param path string relative to `asked.root`
---@param template string[]
---@return nil
local function scaffold(asked, path, template)
  if
    not vim.api.nvim_win_is_valid(asked.win) or vim.api.nvim_win_get_buf(asked.win) ~= asked.buf
  then
    notify.warn("The window was closed or shows another file by now, not created: " .. path)
    return
  end

  local target = asked.root .. "/" .. path
  vim.fn.mkdir(vim.fn.fnamemodify(target, ":h"), "p")

  local fd, open_err = uv.fs_open(target, "wx", 420) -- O_CREAT|O_EXCL, mode 0644
  if not fd then
    if type(open_err) == "string" and open_err:match("^EEXIST") then
      notify.warn(path .. " already exists -- opening it instead of overwriting it")
      edit(asked, path)
    else
      notify.warn("Could not create " .. path .. ": " .. tostring(open_err))
    end
    return
  end
  uv.fs_close(fd)

  -- A full disk does not raise: `writefile` answers -1.
  local wrote, code = pcall(vim.fn.writefile, template, target)
  if not wrote or code ~= 0 then
    -- `target` was already claimed above by the O_CREAT|O_EXCL open: left on
    -- disk, that empty file makes every future call see EEXIST and treat
    -- this name as "already exists", so a transient write failure (read-only
    -- directory, full disk) would block every retry forever, even once the
    -- underlying problem is fixed. Release the claim so a retry can succeed.
    uv.fs_unlink(target)
    notify.warn("Could not write " .. path)
    return
  end

  edit(asked, path)
end

---@return nil
function M.setup()
  -- Start Astro dev server
  usercmd.create("AstroDevStart", function()
    if require("lsp.languages.webdev.astro.build").terminal("dev") then
      vim.cmd("wincmd J")
      vim.cmd("resize 10")
    end
  end, { desc = "Start Astro dev server" })

  -- Stop Astro dev server (in the background: lsp.languages.webdev.astro.build)
  usercmd.create("AstroDevStop", function()
    require("lsp.languages.webdev.astro.build").dev_stop()
  end, { desc = "Stop Astro dev server" })

  -- Build Astro project (in the background, one build at a time)
  usercmd.create("AstroBuild", function()
    require("lsp.languages.webdev.astro.build").build()
  end, { desc = "Build Astro project" })

  usercmd.create("AstroBuildCancel", function()
    require("lsp.languages.webdev.astro.build").cancel()
  end, { desc = "Cancel the running Astro build" })

  -- Preview production build
  usercmd.create("AstroPreview", function()
    if require("lsp.languages.webdev.astro.build").terminal("preview") then
      vim.cmd("wincmd J")
      vim.cmd("resize 10")
    end
  end, { desc = "Preview Astro build" })

  -- Create new component
  usercmd.create("AstroNewComponent", function(opts)
    local asked = asked_here()
    local function create(name)
      if name == "" then
        return
      end

      local path = "src/components/" .. name .. ".astro"
      local template = {
        "---",
        "interface Props {}",
        "",
        "const {} = Astro.props;",
        "---",
        "",
        "<div>",
        "  <!-- Component content -->",
        "</div>",
      }

      scaffold(asked, path, template)
    end

    if opts.args ~= "" then
      create(opts.args)
    else
      require("ui.kit").input({ title = "Component name: ", on_submit = create })
    end
  end, {
    nargs = "?",
    desc = "Create new Astro component",
  })

  -- Create new page
  usercmd.create("AstroNewPage", function(opts)
    local asked = asked_here()
    local function create(name)
      if name == "" then
        return
      end

      if not name:match("%.astro$") then
        name = name .. ".astro"
      end

      local path = "src/pages/" .. name
      local template = {
        "---",
        'import Layout from "@/layouts/Layout.astro";',
        "---",
        "",
        '<Layout title="Page">',
        "  <main>",
        "    <h1>Page Content</h1>",
        "  </main>",
        "</Layout>",
      }

      scaffold(asked, path, template)
    end

    if opts.args ~= "" then
      create(opts.args)
    else
      require("ui.kit").input({
        title = "Page name (e.g., about.astro): ",
        on_submit = create,
      })
    end
  end, {
    nargs = "?",
    desc = "Create new Astro page",
  })

  -- List all components
  usercmd.create("AstroListComponents", function()
    find.files("Astro Components", "src/components", { "%.test%.", "%.spec%." })
  end, { desc = "List all Astro components" })

  -- Find component usage
  usercmd.create("AstroFindUsage", function()
    find.usage(vim.fn.expand("<cword>"))
  end, { desc = "Find component usage" })

  -- Check project structure
  usercmd.create("AstroCheckStructure", function()
    local required_dirs = {
      "src/components",
      "src/layouts",
      "src/pages",
      "public",
    }

    local missing = {}
    for _, dir in ipairs(required_dirs) do
      if vim.fn.isdirectory(dir) == 0 then
        table.insert(missing, dir)
      end
    end

    if #missing > 0 then
      notify.warn("Missing directories:\n" .. table.concat(missing, "\n"))
    else
      notify.info("Project structure is valid")
    end
  end, { desc = "Check Astro project structure" })
end

return M
