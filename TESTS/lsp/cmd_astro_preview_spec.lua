--- `<leader>ap` puts the name of the page into a URL, encoded, and hands it to
--- `lsp.core.system_open`. Nothing is opened: that is a stub here, as is every way to a process
--- (TESTS/support/no_process.lua), and the page is only a buffer name.

local no_process = dofile(vim.fn.getcwd() .. "/TESTS/support/no_process.lua")
local tracker = dofile(vim.fn.getcwd() .. "/TESTS/support/scratch.lua")

local OPENER = "lsp.core.system_open"

describe("lsp.languages.webdev.astro.keymaps: preview in browser", function()
  local calls, restore, done_tracking, saved, seen

  before_each(function()
    done_tracking = tracker.track()
    calls, restore = no_process.install()
    saved, seen = package.loaded[OPENER], {}
    package.loaded[OPENER] = function(target)
      seen[#seen + 1] = target
      return true
    end
  end)

  after_each(function()
    package.loaded[OPENER] = saved
    restore()
    done_tracking()
    assert.are.same({}, calls, "vim.ui.open or a process was used")
  end)

  ---@param name string  # below src/pages
  local function preview(name)
    local buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(buf, vim.fn.getcwd() .. "/src/pages/" .. name)
    vim.api.nvim_set_current_buf(buf)
    require("lsp.languages.webdev.astro.keymaps").attach()
    vim.fn.maparg("<leader>ap", "n", false, true).callback()
  end

  it("opens the page with the name encoded", function()
    preview("docs/a&b c#d?.astro")
    assert.are.same({ "http://localhost:4321/docs/a%26b%20c%23d%3F" }, seen)
  end)

  it("drops the index of a folder", function()
    preview("blog/index.astro")
    assert.are.same({ "http://localhost:4321/blog/" }, seen)
  end)
end)
