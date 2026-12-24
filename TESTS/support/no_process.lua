--- Tripwires for specs about what would be started: every way out to a process is replaced, so a
--- spec (also one run against code that does not have the fix) can never start anything.

local M = {}

--- Replace `uv.spawn`, `vim.system`, `jobstart` and `vim.ui.open` by recorders.
---@return table[] calls   # what was asked for, `{ name, argv }`
---@return fun() restore
function M.install()
  local calls = {}
  local uv = vim.uv or vim.loop
  local saved = {
    spawn = uv.spawn,
    system = vim.system,
    jobstart = vim.fn.jobstart,
    open = vim.ui.open,
  }
  uv.spawn = function(path, opts)
    calls[#calls + 1] = { "uv.spawn", { path, unpack(opts and opts.args or {}) } }
    return nil
  end
  vim.system = function(argv)
    calls[#calls + 1] = { "vim.system", argv }
    error("vim.system is stubbed in this spec")
  end
  vim.fn.jobstart = function(argv)
    calls[#calls + 1] = { "jobstart", argv }
    return -1
  end
  vim.ui.open = function(path)
    calls[#calls + 1] = { "vim.ui.open", { path } }
    return nil, "vim.ui.open is stubbed in this spec"
  end
  return calls,
    function()
      uv.spawn = saved.spawn
      vim.system = saved.system
      vim.fn.jobstart = saved.jobstart
      vim.ui.open = saved.open
    end
end

return M
