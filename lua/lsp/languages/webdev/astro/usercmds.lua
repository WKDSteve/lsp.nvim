---@module 'lsp.languages.webdev.astro.usercmds'
--- Astro user commands: `:AstroDevStart`/`Stop`/`Build`/`Preview` (a terminal
--- running the astro CLI), plus `:AstroNewComponent`/`NewPage` scaffolding
--- and `:AstroListComponents`/`FindUsage`.

local notify = require("lib.nvim.notify").create("[lsp.languages.webdev.astro.commands]")
local usercmd = require("lib.nvim.bindings.usercmd")

local uv = vim.uv or vim.loop

local M = {}

---@internal
--- `:edit` without expansion. `fnameescape` is not enough: on Windows a `$NAME`
--- in the path is expanded however it is escaped.
---@param path string
local function edit(path)
  vim.cmd({ cmd = "edit", args = { path }, magic = { file = false, bar = false } })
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
---@param path string
---@param template string[]
---@return nil
local function scaffold(path, template)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")

  local fd, open_err = uv.fs_open(path, "wx", 420) -- O_CREAT|O_EXCL, mode 0644
  if not fd then
    if type(open_err) == "string" and open_err:match("^EEXIST") then
      notify.warn(path .. " already exists -- opening it instead of overwriting it")
      edit(path)
    else
      notify.warn("Could not create " .. path .. ": " .. tostring(open_err))
    end
    return
  end
  uv.fs_close(fd)

  if not pcall(vim.fn.writefile, template, path) then
    -- `path` was already claimed above by the O_CREAT|O_EXCL open: left on
    -- disk, that empty file makes every future call see EEXIST and treat
    -- this name as "already exists", so a transient write failure (read-only
    -- directory, full disk) would block every retry forever, even once the
    -- underlying problem is fixed. Release the claim so a retry can succeed.
    uv.fs_unlink(path)
    notify.warn("Could not write " .. path)
    return
  end

  edit(path)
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

      scaffold(path, template)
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

      scaffold(path, template)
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
    require("telescope.builtin").find_files({
      prompt_title = "Astro Components",
      search_dirs = { "src/components" },
      file_ignore_patterns = { "%.test%.", "%.spec%." },
    })
  end, { desc = "List all Astro components" })

  -- Find component usage
  usercmd.create("AstroFindUsage", function()
    local component = vim.fn.expand("<cword>")
    require("telescope.builtin").live_grep({
      prompt_title = "Component Usage: " .. component,
      default_text = "<" .. component,
    })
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
