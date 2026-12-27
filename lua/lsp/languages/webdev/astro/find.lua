---@module 'lsp.languages.webdev.astro.find'
--- The file and usage searches of the Astro keymaps and commands: Telescope
--- when it is installed, else `ui.kit`'s chooser for the files. A search in the
--- text of all files has no such stand-in and says what it needs.

local notify = require("lib.nvim.notify").create("[lsp.languages.webdev.astro.find]")

local M = {}

---@internal
---@return table|nil builtin
local function telescope()
  local ok, builtin = pcall(require, "telescope.builtin")
  return ok and builtin or nil
end

--- `vim.fs.dir` that reads `$NAME` and `~` in `path` as ordinary characters (lib.nvim);
--- an older lib.nvim has no such function, then it is `vim.fs.dir` itself.
---@param path string
---@param opts? table
---@return fun(): string?, string?
local function dir_entries(path, opts)
  local ok, literal = pcall(require, "lib.nvim.fs.literal")
  if ok and type(literal) == "table" and type(literal.dir) == "function" then
    return literal.dir(path, opts)
  end
  return vim.fs.dir(path, opts)
end

---@internal
--- The files below `dir`, hidden ones left out as Telescope does.
---@param dir string
---@param ignore string[] Lua patterns
---@return string[] files relative to `dir`, sorted
local function files_in(dir, ignore)
  local files = {}
  for name, kind in
    dir_entries(dir, {
      depth = 32,
      skip = function(sub)
        return not vim.fs.basename(sub):find("^%.")
      end,
    })
  do
    local wanted = kind ~= "directory" and not vim.fs.basename(name):find("^%.")
    for _, pattern in ipairs(ignore) do
      wanted = wanted and not name:find(pattern)
    end
    if wanted then
      files[#files + 1] = name
    end
  end
  table.sort(files)
  return files
end

--- Pick a file below `dir` and open it in the current window.
---@param title string
---@param dir string relative to the current directory
---@param ignore? string[] Lua patterns of paths to leave out
---@return nil
function M.files(title, dir, ignore)
  local builtin = telescope()
  if builtin then
    builtin.find_files({
      prompt_title = title,
      search_dirs = { dir },
      file_ignore_patterns = ignore,
    })
    return
  end

  -- The chooser stays open while another window is entered, one with a directory
  -- of its own too: the file is opened where it was asked for, or not at all.
  local win, buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
  local root = vim.fn.getcwd() .. "/" .. dir
  local files = files_in(root, ignore or {})
  if #files == 0 then
    notify.warn("No files in " .. dir)
    return
  end
  require("ui.kit").select({
    items = files,
    title = title,
    on_select = function(file)
      if not vim.api.nvim_win_is_valid(win) or vim.api.nvim_win_get_buf(win) ~= buf then
        notify.warn(
          ("The window was closed or shows another file by now, not opened: %s/%s"):format(
            dir,
            file
          )
        )
        return
      end
      local ok, err = pcall(vim.api.nvim_win_call, win, function()
        -- without expansion, see `edit` in usercmds.lua
        vim.cmd({
          cmd = "edit",
          args = { root .. "/" .. file },
          magic = { file = false, bar = false },
        })
      end)
      if not ok then
        notify.warn(("Could not open %s/%s: %s"):format(dir, file, err))
      end
    end,
  })
end

--- Search the project for `component` in use.
---@param component string
---@return nil
function M.usage(component)
  local builtin = telescope()
  if not builtin then
    notify.warn("Searching for <" .. component .. " needs telescope.nvim, which is not installed")
    return
  end
  builtin.live_grep({
    prompt_title = "Component Usage: " .. component,
    default_text = "<" .. component,
  })
end

return M
