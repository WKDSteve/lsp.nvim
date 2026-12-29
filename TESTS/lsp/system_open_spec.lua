---@diagnostic disable: duplicate-set-field, need-check-nil
-- TESTS/lsp/system_open_spec.lua -- on Windows and WSL a folder and an address
-- goes to a program as one argument, never through one that reads it as command text (cmd.exe, wslview). Nothing is
-- started: the platform, `vim.system` and `jobstart` are replaced.

local URL = "https://example.com/ü?a=1&b=%20c#d"

---Run `fn` as on `os_name` ("windows"|"wsl"|"linux") and return the argv of what it started.
---@param os_name string
---@param fn fun()
---@return string[][]
local function started(os_name, fn)
  local seen = {}
  local real = {
    has = vim.fn.has,
    executable = vim.fn.executable,
    jobstart = vim.fn.jobstart,
    system = vim.system,
  }
  local names, saved = { "is_windows", "is_wsl", "is_macos" }, {}
  for _, name in ipairs(names) do
    saved[name] = package.loaded["lib.nvim.cross.platform." .. name]
    package.loaded["lib.nvim.cross.platform." .. name] = function()
      return name == "is_" .. os_name
    end
  end
  -- On the workstation lib.nvim starts explorer.exe through `uv.spawn`, which is not replaced here:
  -- the role of the machine must not reach the code under test.
  local role = vim.env.NVIM_MACHINE_ROLE
  vim.env.NVIM_MACHINE_ROLE = nil
  local flags =
    { win32 = os_name == "windows", wsl = os_name == "wsl", mac = false, macunix = false }
  vim.fn.has = function(feature)
    if flags[feature] ~= nil then
      return flags[feature] and 1 or 0
    end
    return real.has(feature)
  end
  vim.fn.executable = function()
    return 1
  end
  vim.fn.jobstart = function(argv)
    seen[#seen + 1] = argv
    return 1
  end
  vim.system = function(argv)
    seen[#seen + 1] = argv
    return { pid = 1 }
  end
  local ok, err = pcall(fn)
  vim.fn.has, vim.fn.executable, vim.fn.jobstart, vim.system =
    real.has, real.executable, real.jobstart, real.system
  vim.env.NVIM_MACHINE_ROLE = role
  for _, name in ipairs(names) do
    package.loaded["lib.nvim.cross.platform." .. name] = saved[name]
  end
  if not ok then
    error(err, 0)
  end
  return seen
end

---The name of a program without its folder and without `.exe`, in lower case: lib.nvim may give the
---full path (either separator) or the bare name, and Windows does not tell the case apart.
---@param program string
---@return string
local function program_name(program)
  return (program:match("[^/\\]*$"):lower():gsub("%.exe$", ""))
end

describe("lsp.core.system_open", function()
  it("shows the folder of the winbar as a path", function()
    local folder = { path = "/tmp/a&b/src", kind = "folder" }
    local seen = started("windows", function()
      require("lsp.core.winbar.click").menu_items(vim.api.nvim_get_current_win(), folder)[2].cmd()
    end)
    assert.equals(1, #seen)
    local program = program_name(seen[1][1])
    assert.is_true(program == "explorer" or program == "rundll32", seen[1][1])
    assert.equals("\\tmp\\a&b\\src", seen[1][#seen[1]])
  end)

  it("hands the astro preview address over as one argument", function()
    local before, buf = vim.api.nvim_get_current_buf(), vim.api.nvim_create_buf(true, true)
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_buf_set_name(buf, vim.fn.getcwd() .. "/src/pages/a&b.astro")
    require("lsp.languages.webdev.astro.keymaps").attach()
    local preview
    for _, map in ipairs(vim.api.nvim_buf_get_keymap(0, "n")) do
      if map.desc and map.desc:find("Preview in browser", 1, true) then
        preview = map.callback
      end
    end
    for _, os_name in ipairs({ "windows", "wsl" }) do
      local seen = started(os_name, preview)
      local url = "http://localhost:4321/a%26b"
      assert.equals(1, #seen, os_name)
      seen[1][1] = program_name(seen[1][1])
      assert.same({ { "rundll32", "url.dll,FileProtocolHandler", url } }, seen, os_name)
    end
    vim.api.nvim_set_current_buf(before)
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it("keeps vim.ui.open elsewhere", function()
    local real, got = vim.ui.open, nil
    vim.ui.open = function(target)
      got = target
      return {}
    end
    started("linux", function()
      require("lsp.core.system_open")(URL)
    end)
    vim.ui.open = real
    assert.are.equal(URL, got)
  end)

  it("opens a folder called $NAME under its own name", function()
    if vim.fn.has("win32") == 1 then
      print(
        "n/a  the paths of macOS and Linux; on Windows lib.nvim's cross.open_default opens the folder"
      )
      return
    end
    local click = require("lsp.core.winbar.click")
    local win = vim.api.nvim_get_current_win()
    ---What the opener gets for "Show in system explorer" on `target`.
    local function shown(target)
      local seen = started("linux", function()
        click.menu_items(win, target)[2].cmd()
      end)
      assert.equals(1, #seen)
      assert.equals(2, #seen[1])
      assert.equals("xdg-open", seen[1][1])
      return seen[1][2]
    end
    vim.env.LSP_OPEN_NAME = "value"
    local passed, why = pcall(function()
      for _, folder in ipairs({ "/project/$LSP_OPEN_NAME", "/project/$LSP_OPEN_NAME/a #%41" }) do
        for _, target in ipairs({
          { path = folder, kind = "folder" },
          { path = folder .. "/x.lua", kind = "file" },
        }) do
          local got = shown(target)
          assert.is_truthy(got:find("^file:///"), got)
          assert.equals(folder, require("lsp.core.uri").to_fname(got))
        end
      end
      local slashes = shown({ path = "//project/$LSP_OPEN_NAME", kind = "folder" })
      assert.is_truthy(slashes:find("^file:///project/"), slashes)
      -- nothing to expand: the path as it is, and a URL never changes
      for _, path in ipairs({ "/project/src", "/project/-name", "/project/$LSP_OPEN_UNSET" }) do
        assert.equals(path, shown({ path = path, kind = "folder" }))
      end
      local url = "https://example.com/$LSP_OPEN_NAME?q=${LSP_OPEN_NAME}"
      local seen = started("linux", function()
        require("lsp.core.system_open")(url)
      end)
      assert.same({ { "xdg-open", url } }, seen)
    end)
    vim.env.LSP_OPEN_NAME = nil
    if not passed then
      error(why, 0)
    end
  end)
end)
