--- File names are text wherever lsp.nvim shows or opens a file: `%`, key notation, wildcards and line breaks in them
--- have no meaning.

local tracker = dofile(vim.fn.getcwd() .. "/TESTS/support/scratch.lua")

describe("file names in lsp.nvim", function()
  local done_tracking
  before_each(function()
    done_tracking = tracker.track()
  end)
  after_each(function()
    done_tracking()
  end)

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
end)
