--- The jump to a diagnostic shows its message in a window (`lsp.diagnostics.loclist`), without the option `float` of
--- `vim.diagnostic.jump`: Neovim 0.12 marks it deprecated, 0.13 warns at every jump.

local loclist = require("lsp.diagnostics.loclist")

describe("lsp.diagnostics.loclist jumps", function()
  local buf, ns, orig_deprecate, orig_jump, orig_config, warned, given

  before_each(function()
    orig_config = vim.diagnostic.config().jump
    warned, given = {}, {}
    orig_deprecate, orig_jump = vim.deprecate, vim.diagnostic.jump
    -- Test doubles, restored below.
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.deprecate = function(name)
      warned[#warned + 1] = name
    end
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.diagnostic.jump = function(opts)
      given[#given + 1] = vim.deepcopy(opts)
      return orig_jump(opts)
    end
    buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "one", "two", "three", "four" })
    ns = vim.api.nvim_create_namespace("diag_jump_window_spec")
    local severity = vim.diagnostic.severity
    vim.diagnostic.set(ns, buf, {
      { lnum = 1, col = 0, message = "first message", severity = severity.ERROR },
      { lnum = 2, col = 0, message = "second message", severity = severity.WARN },
      { lnum = 3, col = 0, message = "third message", severity = severity.ERROR },
    })
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
  end)

  after_each(function()
    vim.deprecate, vim.diagnostic.jump = orig_deprecate, orig_jump
    vim.diagnostic.config({ jump = orig_config })
    vim.diagnostic.reset(ns, buf)
    for _, w in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative ~= "" then
        vim.api.nvim_win_close(w, true)
      end
    end
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
  end)

  ---The message windows on screen, as their first line that holds a message of this spec.
  ---@return string[]
  local function shown()
    local out = {}
    for _, w in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_win_get_config(w).relative ~= "" then
        local lines = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(w), 0, -1, false)
        out[#out + 1] = table.concat(lines, "\n"):match("%a+ message") or "?"
      end
    end
    return out
  end

  ---Run `fn` and give the scheduled window time to come.
  ---@param fn fun()
  ---@return string[] shown
  ---@return integer line of the cursor
  local function after(fn)
    fn()
    vim.wait(20)
    return shown(), vim.api.nvim_win_get_cursor(0)[1]
  end

  it("forward and backward: the cursor moves and the message is on screen", function()
    local windows, line = after(loclist.next_loc)
    assert.same({ "first message" }, windows)
    assert.equals(2, line)

    windows, line = after(function()
      loclist.next_loc(nil, 2)
    end)
    assert.same({ "third message" }, windows)
    assert.equals(4, line)

    windows, line = after(loclist.prev_loc)
    assert.same({ "second message" }, windows)
    assert.equals(3, line)
  end)

  it("uses nothing Neovim calls deprecated", function()
    after(loclist.next_loc)
    after(loclist.prev_loc)
    assert.same({}, warned)
    assert.equals(2, #given)
    for _, opts in ipairs(given) do
      -- 0.11 takes `float` without a word, so the warning alone would not show it there
      assert.is_nil(opts.float)
    end
  end)

  it("past the end and past the start of the file", function()
    vim.api.nvim_win_set_cursor(0, { 4, 0 })
    local windows, line = after(loclist.next_loc)
    assert.same({ "first message" }, windows)
    assert.equals(2, line)

    windows, line = after(loclist.prev_loc)
    assert.same({ "third message" }, windows)
    assert.equals(4, line)
  end)

  it("with a severity only that one is a target", function()
    local windows, line = after(function()
      loclist.next_loc(vim.diagnostic.severity.WARN)
    end)
    assert.same({ "second message" }, windows)
    assert.equals(3, line)

    vim.api.nvim_win_set_cursor(0, { 4, 0 })
    windows, line = after(function()
      loclist.prev_loc(vim.diagnostic.severity.ERROR)
    end)
    assert.same({ "first message" }, windows)
    assert.equals(2, line)
  end)

  it("without a target no window opens and the cursor stays", function()
    local windows, line = after(function()
      loclist.next_loc(vim.diagnostic.severity.HINT)
    end)
    assert.same({}, windows)
    assert.equals(1, line)
  end)

  it("the user's own on_jump does not run next to it, one window stays", function()
    local own = 0
    vim.diagnostic.config({
      jump = {
        on_jump = function()
          own = own + 1
        end,
      },
    })
    local windows = after(loclist.next_loc)
    assert.same({ "first message" }, windows)
    assert.equals(0, own)
  end)
end)
