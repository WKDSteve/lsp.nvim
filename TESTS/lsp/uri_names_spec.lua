--- Neovim 0.13 deprecated the six `vim.uri_*()` functions for `vim.uri.*()`.
---
--- Neovim 0.13 is played here: `vim.uri` gets the new functions, and an old one raises when this
--- plugin calls it. Neovim's own LSP client of the version that runs still calls the old names, so
--- who calls decides.

local OLD = {
  "uri_decode",
  "uri_encode",
  "uri_from_bufnr",
  "uri_from_fname",
  "uri_to_bufnr",
  "uri_to_fname",
}

---@return string
local function repo_root()
  return vim.fs.normalize(vim.fn.getcwd())
end

--- The new names as far as this plugin uses them, with 0.13's answers.
---@param called table<string, integer>
---@return table
local function new_functions(called)
  local real = {} ---@type table<string, function>
  -- where `vim.uri` has the new names (0.13), the old ones only warn: not to be called from here
  local has_new = type(vim.uri) == "table" and vim.uri or {}
  for _, name in ipairs(OLD) do
    real[name] = has_new[(name:gsub("^uri_", ""))] or vim[name]
  end
  local uri = {
    encode = real.uri_encode,
    decode = real.uri_decode,
    from_fname = function(path)
      local host, rest = path:match("^//([^/]+)(.*)$")
      if host then
        return "file://" .. host .. real.uri_encode(rest)
      end
      return real.uri_from_fname(path)
    end,
    to_fname = function(given)
      local host, rest = given:match("^file://([^/]+)(/.*)$")
      if host and host ~= "localhost" then
        return "//" .. host .. real.uri_decode(rest)
      end
      return (real.uri_to_fname((given:gsub("^(file:[^?]*)%?.*$", "%1"))))
    end,
  }
  uri.from_buf = function(buf)
    local name = vim.api.nvim_buf_get_name(buf)
    return name:find("^%a[%w+.-]+:/") and name or uri.from_fname(name)
  end
  uri.to_buf = function(given)
    return vim.fn.bufadd(uri.to_fname(given))
  end
  local out = {}
  for name, fn in pairs(uri) do
    out[name] = function(...)
      called[name] = (called[name] or 0) + 1
      return fn(...)
    end
  end
  return out
end

--- Run `fn` as on Neovim 0.13, with the plugin's modules loaded anew.
---@param fn fun(called: table<string, integer>)
local function on_013(fn)
  local saved, called = {}, {}
  local own = repo_root() .. "/lua/"
  local uri_before = rawget(vim, "uri")
  local fake = new_functions(called)
  for _, name in ipairs(OLD) do
    local real = vim[name]
    saved[name] = real
    vim[name] = function(...)
      -- level 2 is the caller; a `pcall` in between is C
      for level = 2, 4 do
        local info = debug.getinfo(level, "S")
        if not info then
          break
        end
        if info.what ~= "C" then
          local file = vim.fs.normalize(vim.fn.fnamemodify(info.source:sub(2), ":p"))
          if file:sub(1, #own) == own then
            error(("vim.%s is deprecated, called from %s"):format(name, file:sub(#own + 1)), 0)
          end
          break
        end
      end
      return real(...)
    end
  end
  local loaded = {}
  for name in pairs(package.loaded) do
    if name == "lsp" or name:find("^lsp%.") then
      loaded[name] = package.loaded[name]
      package.loaded[name] = nil
    end
  end
  vim.uri = fake
  local ok, err = pcall(fn, called)
  vim.uri = uri_before
  for name in pairs(saved) do
    vim[name] = saved[name]
  end
  for name in pairs(package.loaded) do
    if name == "lsp" or name:find("^lsp%.") then
      package.loaded[name] = nil
    end
  end
  for name, mod in pairs(loaded) do
    package.loaded[name] = mod
  end
  if not ok then
    error(err, 0)
  end
end

--- The lines of the Lua files below `dir` that call an old function outside a comment.
---@param dir string
---@param except table<string, true>
---@return string[] found
---@return integer files how many files were read
local function old_calls(dir, except)
  local found, files = {}, 0
  local root = repo_root()
  for name, kind in vim.fs.dir(root .. "/" .. dir, { depth = 20 }) do
    local file = dir .. "/" .. name
    if kind == "file" and name:sub(-4) == ".lua" and not except[file] then
      files = files + 1
      for lnum, line in ipairs(vim.fn.readfile(root .. "/" .. file)) do
        local code = line:gsub("%-%-.*$", "")
        for _, old in ipairs(OLD) do
          if code:find("vim." .. old, 1, true) then
            found[#found + 1] = ("%s:%d: vim.%s"):format(file, lnum, old)
          end
        end
      end
    end
  end
  return found, files
end

describe("the URI functions Neovim 0.13 deprecated", function()
  local tracker = dofile(vim.fn.getcwd() .. "/TESTS/support/scratch.lua")
  local done
  before_each(function()
    done = tracker.track()
  end)
  after_each(function()
    done()
  end)

  it("are called in lsp.core.uri only", function()
    local found, files = old_calls("lua", { ["lua/lsp/core/uri.lua"] = true })
    assert.is_true(files > 100, "the folder was read")
    assert.are.same({}, found)
  end)

  it("are not called by the specs and sheets", function()
    local found, files = old_calls("TESTS", { ["TESTS/lsp/uri_names_spec.lua"] = true })
    assert.is_true(files > 100, "the folder was read")
    assert.are.same({}, found)
  end)

  it("are left alone by lsp.core.uri on 0.13", function()
    on_013(function(called)
      local uri = require("lsp.core.uri")
      local path = vim.fs.normalize(vim.fn.tempname()) .. "/a b.md"
      local as_uri = uri.from_fname(path)
      assert.is_truthy(as_uri:find("/a%20b.md", 1, true))
      assert.are.equal(path, vim.fs.normalize(uri.to_fname(as_uri)))
      local buf = uri.to_bufnr(as_uri)
      assert.are.equal(as_uri, uri.from_bufnr(buf))
      for _, name in ipairs({ "from_fname", "to_fname", "from_buf", "to_buf" }) do
        assert.is_truthy(called[name], name .. " is the new one")
      end
    end)
  end)

  it("are not needed to read a link, a heading and a peek on 0.13", function()
    on_013(function(called)
      local links = require("lsp.core.env_links")
      assert.are.equal("a b.md", (links.split("a%20b.md#c")))
      assert.are.equal(3, links.heading_lookup({ ["second-part"] = 3 }, "second%2Dpart"))
      assert.are.equal(2, called.decode)

      local file = vim.fn.tempname() .. ".txt"
      vim.fn.writefile({ "one", "two" }, file)
      local peek = require("lsp.core.peek")
      local entry = peek.open({
        uri = require("lib.nvim.uri").from_fname(file),
        lnum = 1,
        char = 0,
        encoding = "utf-8",
      })
      assert.is_truthy(entry)
      assert.are.same({ "one", "two" }, vim.api.nvim_buf_get_lines(entry.buf, 0, -1, false))
      peek.close_all()
      vim.fn.delete(file)
    end)
  end)

  it("keep their answers before 0.13, a network path above all", function()
    if vim.uri and vim.uri.to_fname then
      print("n/a  this Neovim has the new functions")
      return
    end
    local uri = require("lsp.core.uri")
    -- A server that names another machine gets a local path opened, as before: Windows would connect to it.
    assert.are.equal("/server/share/a.md", uri.to_fname("file://server/share/a.md"))
    local buf = uri.to_bufnr("file://server/share/a.md")
    assert.is_nil(vim.fs.normalize(vim.api.nvim_buf_get_name(buf)):find("^//"))
    -- The client opened the document under this spelling: any other names another document.
    assert.are.equal(
      vim.uri_from_fname("//server/share/a.md"),
      uri.from_fname("//server/share/a.md")
    )
    vim.api.nvim_buf_set_name(0, "//server/share/b.md")
    assert.are.equal(vim.uri_from_bufnr(0), uri.from_bufnr(0))
    -- An unescaped "?" is part of the name.
    assert.are.equal("/a?b", uri.to_fname("file:///a?b"))
  end)
end)
