--- File names are text wherever lsp.nvim shows or opens a file: `%`, key notation, wildcards and line breaks in them
--- have no meaning.

local file_uri = require("lib.nvim.uri")
local tracker = dofile(vim.fn.getcwd() .. "/TESTS/support/scratch.lua")
local windows = vim.fn.has("win32") == 1

--- Names for files; the second list cannot exist on Windows.
local NAMES = {
  "plain",
  "a b",
  "ä~1",
  "a'b",
  "a`b`c",
  "$(a)",
  "a$HOME",
  "a%b",
  "%",
  "#",
  "[ab]",
  "{a,b}",
  "a,b",
  "-a",
  "+a",
}
if not windows then
  vim.list_extend(NAMES, { 'a"b', "a*b", "a?b", "a|b", "a\\b", "a<lt>b", "<cfile>", "a\nb" })
end

describe("file names in lsp.nvim", function()
  local done_tracking, root, cwd, home

  before_each(function()
    done_tracking = tracker.track()
    cwd, home = vim.fn.getcwd(), vim.api.nvim_get_current_win()
    root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    root = vim.uv.fs_realpath(root)
  end)

  after_each(function()
    vim.fn.chdir(cwd)
    done_tracking()
    vim.fn.delete(root, "rf")
  end)

  ---@return string
  local function current()
    return (vim.api.nvim_buf_get_name(0):gsub("\\", windows and "/" or "\\"))
  end

  --- Back to the window the case began in, the others closed.
  local function close_others()
    vim.api.nvim_set_current_win(home)
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      if win ~= home and vim.api.nvim_win_is_valid(win) then
        vim.api.nvim_win_close(win, true)
      end
    end
  end

  it("stand in the status line of the signature popup as they are", function()
    local open_floating_preview = require("lsp.tools.lsp_signature.open_floating_preview")
    for _, name in ipairs({ "plain.lua", "100%.lua", "a%{1+1}b.lua", "%f%m.lua" }) do
      for _, key in ipairs({ "title", "footer" }) do
        local _, win = open_floating_preview({ ("x"):rep(60) }, { [key] = "src/" .. name })
        local shown = vim.api.nvim_eval_statusline(vim.wo[win].statusline, { winid = win }).str
        vim.api.nvim_win_close(win, true)
        assert.are.equal("src/" .. name, vim.trim(shown))
      end
    end
  end)

  it("lead `o` in the type definition preview to that file", function()
    local saved = vim.lsp.get_clients
    local path
    vim.lsp.get_clients = function()
      return {
        {
          id = 1,
          name = "ls",
          supports_method = function()
            return true
          end,
          request = function(_, _, _, handler)
            local pos = { line = 1, character = 0 }
            handler(nil, {
              {
                name = "T",
                location = {
                  uri = file_uri.from_fname(path),
                  range = { start = pos, ["end"] = pos },
                },
              },
            })
            return true, 1
          end,
        },
      }
    end
    local ok, err = pcall(function()
      for _, name in ipairs(NAMES) do
        path = vim.fs.normalize(root, { expand_env = false }) .. "/" .. name .. ".ts"
        vim.fn.writefile({ "one", "two" }, path)
        require("lsp.tools.ts_type_lookup.cmds").peek_type_definition_for("T")
        local mapped = vim.fn.maparg("o", "n", false, true)
        assert.are.equal(1, mapped.buffer, name)
        vim.api.nvim_feedkeys("o", "mx", false)
        assert.are.equal(path, current(), name)
        assert.are.equal(2, vim.api.nvim_win_get_cursor(0)[1], name)
        close_others()
      end
    end)
    vim.lsp.get_clients = saved
    assert(ok, err)
  end)

  it("open as they are from the type lookup", function()
    for _, name in ipairs(NAMES) do
      local path = vim.fs.normalize(root, { expand_env = false }) .. "/" .. name .. ".ts"
      vim.fn.writefile({ "one", "two" }, path)
      require("lsp.tools.ts_type_lookup.cmds")._open_loc_in_split(path, 2)
      assert.are.equal(path, current(), name)
      assert.are.equal(2, vim.api.nvim_win_get_cursor(0)[1], name)
      close_others()
    end
  end)

  it("open as they are from :AstroNewComponent, new and there already", function()
    local notify = vim.notify
    vim.notify = function() end -- "already exists"
    vim.fn.chdir(root)
    require("lsp.languages.webdev.astro.usercmds").setup()
    local ok, err = pcall(function()
      for _, name in ipairs(NAMES) do
        for _ = 1, 2 do
          vim.api.nvim_cmd(
            { cmd = "AstroNewComponent", args = { name }, magic = { file = false, bar = false } },
            {}
          )
          assert.are.equal(name .. ".astro", vim.fs.basename(current()), name)
          assert.are.equal("interface Props {}", vim.fn.getline(2), name)
          vim.cmd("enew")
        end
      end
    end)
    vim.notify = notify
    assert(ok, err)
  end)
end)
