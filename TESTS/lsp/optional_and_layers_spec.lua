--- Two rules the docs state: ui.nvim is optional for `:LspDoctor`, and the core requires no adapter.

describe("lsp.lspdoctor without ui.nvim", function()
  local saved = {}
  local names = { "ui.kit", "lsp.lspdoctor" }

  before_each(function()
    for _, name in ipairs(names) do
      saved[name] = { loaded = package.loaded[name], preload = package.preload[name] }
      package.loaded[name] = nil
    end
    package.preload["ui.kit"] = function()
      error("module 'ui.kit' not found")
    end
  end)

  after_each(function()
    for _, name in ipairs(names) do
      package.loaded[name] = saved[name].loaded
      package.preload[name] = saved[name].preload
    end
  end)

  it("loads, takes its options and runs a report", function()
    local ok, doctor = pcall(require, "lsp.lspdoctor")
    assert.is_true(ok, tostring(doctor))
    doctor.setup({ use_notify = true })
    local ran, err = pcall(doctor.startup, 0, false)
    assert.is_true(ran, tostring(err))
  end)
end)

describe("the layer rule core -> integrations and pack", function()
  it("no module of lsp.core requires an adapter or the pack", function()
    local root = vim.fn.getcwd() .. "/lua/lsp/core"
    local files = vim.fs.find(function(name)
      return name:sub(-4) == ".lua"
    end, { path = root, type = "file", limit = math.huge })
    assert.is_true(#files > 10, "the core was found")
    local found = {}
    for _, file in ipairs(files) do
      local text = table.concat(vim.fn.readfile(file), "\n")
      -- every spelling of a require: require("x"), require 'x', pcall(require, "x")
      for target in text:gmatch("require[%s%(,]*[\"']([%w_%.]+)[\"']") do
        if target:match("^lsp%.integrations") or target:match("^lsp%.pack") then
          found[#found + 1] = file:sub(#root + 2) .. " -> " .. target
        end
      end
    end
    assert.are.same({}, found)
  end)
end)
