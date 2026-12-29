---@module 'lsp.languages.webdev.astro.keymaps'
--- Astro keymaps: component navigation/search, section jumps, import and
--- component scaffolding, preview and format. The keys are
--- `languages.astro.keys` (`<leader>a*` by default), one entry per action.

local notify = require("lib.nvim.notify").create("[lsp.languages.webdev.astro.keymaps]")
local map = require("lib.nvim.bindings.keymap")
local find = require("lsp.languages.webdev.astro.find")

local uv = vim.uv or vim.loop

local M = {}

---@return nil
function M.attach()
  local bufnr = vim.api.nvim_get_current_buf()
  if not bufnr or type(bufnr) ~= "number" then
    notify.notify("bufnr in astro keymaps attaching is not valid")
    return
  end

  ---@type table<string, string|false>|false
  local keys = require("lsp.config").get().languages.astro.keys
  if keys == false then
    return
  end

  ---@param action string # Entry of `languages.astro.keys`.
  ---@param mode string
  ---@param rhs function
  ---@param desc string
  local function bind(action, mode, rhs, desc)
    local lhs = keys[action]
    if lhs then
      map(mode, lhs, rhs, { buffer = bufnr, desc = desc })
    end
  end

  -- Component navigation
  bind("find_components", "n", function()
    find.files("Astro Components", "src/components", { "%.test%.", "%.spec%." })
  end, "Find Astro Components")

  -- Layout navigation
  bind("find_layouts", "n", function()
    find.files("Astro Layouts", "src/layouts")
  end, "Find Astro Layouts")

  -- Page navigation
  bind("find_pages", "n", function()
    find.files("Astro Pages", "src/pages")
  end, "Find Astro Pages")

  -- Script Block Navigation
  bind("jump_script", "n", function()
    vim.fn.search("^<script", "w")
  end, "Jump to <script>")

  -- Style Block Navigation
  bind("jump_style", "n", function()
    vim.fn.search("^<style", "w")
  end, "Jump to <style>")

  -- Template Block Navigation
  bind("jump_template", "n", function()
    vim.fn.search("^---$", "w")
    vim.cmd("normal! j")
  end, "Jump to template (after frontmatter)")

  -- Frontmatter Navigation
  bind("jump_frontmatter", "n", function()
    vim.fn.cursor(1, 1)
    vim.fn.search("^---$", "c")
  end, "Jump to frontmatter")

  -- Toggle between Script/Template/Style
  bind("next_section", "n", function()
    local line = vim.fn.line(".")

    -- Find next section boundary. `next_line` starts at "nothing found"
    -- rather than at the line count: seeded with `total`, a boundary that sits
    -- ON the last line failed the `next_line < total` test and the cursor
    -- wrapped to line 1 instead of moving to it. Measured on a four-line
    -- buffer whose only boundary is `<style>` on line 4 -- the mapping left
    -- the cursor on line 1.
    local patterns = { "^<script", "^<style", "^---$" }
    local next_line = 0

    for _, pat in ipairs(patterns) do
      vim.fn.cursor(line, 1)
      local found = vim.fn.search(pat, "W")
      if found > 0 and (next_line == 0 or found < next_line) then
        next_line = found
      end
    end

    if next_line > 0 then
      vim.fn.cursor(next_line, 1)
    else
      -- Nothing below the cursor: wrap to the top.
      vim.fn.cursor(1, 1)
    end
  end, "Next Astro section")

  -- Import statement navigation
  bind("next_import", "n", function()
    vim.fn.search("^import ", "w")
  end, "Jump to next import")

  -- Add import statement
  bind("add_import", "n", function()
    -- The prompt stays open while another window is entered: `bufnr` gets the
    -- import, not the buffer that is current with the answer.
    local win = vim.api.nvim_get_current_win()
    require("ui.kit").input({
      title = "Component name: ",
      on_submit = function(component)
        if component ~= "" then
          local import_line =
            string.format('import %s from "@/components/%s.astro";', component, component)

          if not vim.api.nvim_buf_is_loaded(bufnr) then
            notify.warn("The buffer was closed, import not added: " .. import_line)
            return
          end

          -- Find frontmatter end
          for i, line in ipairs(vim.api.nvim_buf_get_lines(bufnr, 1, 20, false)) do
            if line == "---" then
              if not pcall(vim.api.nvim_buf_set_lines, bufnr, i, i, false, { import_line }) then
                notify.warn("The buffer is not modifiable, import not added: " .. import_line)
              elseif vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == bufnr then
                vim.api.nvim_win_set_cursor(win, { i + 2, 0 })
              end
              return
            end
          end
        end
      end,
    })
  end, "Add component import")

  -- Extract to Component
  bind("extract_component", "v", function()
    -- The LIVE selection, not `'<`/`'>`. Those marks are written when Visual
    -- mode is left, and a mapping invoked from Visual mode runs while it is
    -- still active, so they still describe the *previous* selection -- or
    -- nothing at all. Measured on a fresh `Vj` over lines 4-5 of an
    -- index.astro: `line("'<")` and `line("'>")` both read 0, so `getline(0,
    -- 0)` returned an empty list, the component file was written with an empty
    -- body, `deletebufline(bufnr, 0, 0)` removed nothing, no `<Name />` was
    -- inserted -- and the user was told "Created component:" all the same.
    -- `line("v")` is the anchor end of the selection that is open right now
    -- and `line(".")` is the cursor end; either may be the upper one.
    local start_line = vim.fn.line("v")
    local end_line = vim.fn.line(".")
    if start_line > end_line then
      start_line, end_line = end_line, start_line
    end
    local lines = vim.api.nvim_buf_get_lines(bufnr, start_line - 1, end_line, false)

    -- The range is captured, so leave Visual mode before the prompt opens its
    -- own window over it.
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "nx", false)
    local tick = vim.api.nvim_buf_get_changedtick(bufnr)
    -- The project the key was pressed in: the window entered while the prompt
    -- is open may have a directory of its own.
    local root = vim.fn.getcwd()

    require("ui.kit").input({
      title = "Component name: ",
      on_submit = function(name)
        if name == "" then
          return
        end

        -- The prompt stays open while another window is entered. The line numbers
        -- hold for the text they were read from only.
        if
          not vim.api.nvim_buf_is_loaded(bufnr)
          or vim.api.nvim_buf_get_changedtick(bufnr) ~= tick
        then
          notify.warn(
            "The buffer was changed or closed since the selection, nothing extracted: " .. name
          )
          return
        end

        -- Create new component file
        local shown = "src/components/" .. name .. ".astro"
        local component_path = root .. "/" .. shown

        -- `writefile` does not create directories: measured, this died with
        -- "E482: Can't open file src/components/X.astro for writing" in a
        -- project that has no `src/components` yet -- which is every project
        -- before its first component, and every nested `ui/Button` name.
        vim.fn.mkdir(vim.fn.fnamemodify(component_path, ":h"), "p")

        -- Claimed with `O_CREAT|O_EXCL` rather than checked-then-written
        -- (ERR-31): a name that already exists must not be silently
        -- overwritten with the extracted snippet, and a plain existence
        -- check would leave a race window between checking and writing. On
        -- `EEXIST` the selection is left alone -- nothing was extracted, so
        -- neither the file nor the buffer should look like it was.
        local fd, open_err = uv.fs_open(component_path, "wx", 420) -- mode 0644
        if not fd then
          if type(open_err) == "string" and open_err:match("^EEXIST") then
            notify.warn(shown .. " already exists -- nothing extracted")
          else
            notify.warn("Could not create " .. shown .. ": " .. tostring(open_err))
          end
          return
        end
        uv.fs_close(fd)

        local content = { "---", "---", "" }
        vim.list_extend(content, lines)

        -- A full disk does not raise: `writefile` answers -1.
        local wrote, code = pcall(vim.fn.writefile, content, component_path)
        if not wrote or code ~= 0 then
          -- Same dead end as the scaffolding path in usercmds.lua: the
          -- O_CREAT|O_EXCL open above already claimed `component_path`, so
          -- leaving the empty file behind here would make every retry see
          -- EEXIST and treat it as "already exists" forever.
          uv.fs_unlink(component_path)
          notify.warn("Could not write " .. shown)
          return
        end

        -- Replace the selection with the component usage, on `bufnr` rather
        -- than on whatever is current when the prompt resolves, and in one
        -- call so the insert cannot land against a range the delete shifted.
        vim.api.nvim_buf_set_lines(bufnr, start_line - 1, end_line, false, { "<" .. name .. " />" })

        notify.notify("Created component: " .. shown)
      end,
    })
  end, "Extract to component")

  -- Preview in Browser
  bind("preview", "n", function()
    local file = vim.fn.expand("%:p")
    -- the pattern below and the address want "/", Windows gives "\"
    local relative = vim.fs.normalize(vim.fn.fnamemodify(file, ":."), { expand_env = false })

    -- Convert file path to URL path
    local url_path = relative:gsub("^src/pages/", ""):gsub("%.astro$", "")
    if url_path:match("index$") then
      url_path = url_path:gsub("index$", "")
    end

    -- The file name is part of the URL: encoded, so that a blank, `#` or `?` stays part of it.
    url_path = url_path:gsub("[^A-Za-z0-9%-%._~/]", function(char)
      return ("%%%02X"):format(char:byte())
    end)
    local url = "http://localhost:4321/" .. url_path
    -- system_open (vim.ui.open() outside Windows) picks the platform opener itself (xdg-open / open / start)
    -- and spawns it detached via vim.system(), so the UI thread is never
    -- blocked. The previous vim.fn.system({"xdg-open", url}) both blocked until
    -- the opener returned and only worked on Linux.
    -- "No opener here" is a return value (nil, message), not an error.
    local ok_open, cmd, err = pcall(require("lsp.core.system_open"), url)
    if not ok_open or not cmd then
      notify.warn("Could not open " .. url .. ": " .. tostring(ok_open and err or cmd))
    end
  end, "Preview in browser")

  -- Format Astro file
  bind("format", "n", function()
    local ok, conform = pcall(require, "conform")
    if ok then
      conform.format({ bufnr = bufnr, timeout_ms = 2000 })
    else
      vim.lsp.buf.format({ bufnr = bufnr, timeout_ms = 2000 })
    end
  end, "Format Astro file")
end

return M
