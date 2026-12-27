-- TESTS/lsp/literal_walk_spec.lua — the Astro file chooser without Telescope: a folder called `$NAME` while that
-- variable is set is walked itself, not the folder the variable leads to. With a lib.nvim that has no
-- `fs.literal.dir` the walk still works.

local function put(path, lines)
  vim.fn.mkdir(vim.fs.dirname(path, { expand_env = false }), "p")
  vim.fn.writefile(lines, path)
end

local find = require("lsp.languages.webdev.astro.find")

local function seed(folder, side)
  put(folder .. "/src/sub/" .. side .. ".astro", { "x" })
end

local function walk(folder)
  assert(vim.uv.chdir(folder))
  local items = {}
  local kit, builtin, preload =
    package.loaded["ui.kit"],
    package.loaded["telescope.builtin"],
    package.preload["telescope.builtin"]
  package.loaded["telescope.builtin"] = nil
  package.preload["telescope.builtin"] = function()
    error("module 'telescope.builtin' not found")
  end
  package.loaded["ui.kit"] = {
    select = function(opts)
      items = opts.items
    end,
  }
  local ok, err = pcall(find.files, "spec", "src")
  package.loaded["ui.kit"], package.loaded["telescope.builtin"], package.preload["telescope.builtin"] =
    kit, builtin, preload
  assert(ok, tostring(err))
  return table.concat(items, ",")
end

local expected = "sub/literal.astro"
local plain_expected = "sub/plain.astro"

local function eq(got, want, msg)
  assert(got == want, ("%s: expected %q, got %q"):format(msg, want, tostring(got)))
end

describe("literal directory walk", function()
  it("reads $NAME in a folder name literally", function()
    local base = vim.fs.normalize(vim.fn.tempname(), { expand_env = false })
    local literal_dir, decoy, plain = base .. "/$LITWALK_SPEC", base .. "/decoy", base .. "/plain"
    local env, cwd = vim.env.LITWALK_SPEC, vim.uv.cwd()
    local MODULE = "lib.nvim.fs.literal"
    local loaded, preload = package.loaded[MODULE], package.preload[MODULE]
    vim.env.LITWALK_SPEC = "decoy"

    local ok, err = pcall(function()
      seed(literal_dir, "literal")
      seed(decoy, "decoy")
      seed(plain, "plain")
      eq(walk(literal_dir), expected, "a folder named $NAME is walked literally")

      -- a lib.nvim from before `dir`
      local older = vim.tbl_extend("force", {}, require(MODULE))
      older.dir = nil
      package.loaded[MODULE] = older
      eq(walk(plain), plain_expected, "an older lib.nvim: vim.fs.dir")

      -- no such module at all
      package.loaded[MODULE] = nil
      package.preload[MODULE] = function()
        error("module '" .. MODULE .. "' not found")
      end
      eq(walk(plain), plain_expected, "no lib.nvim.fs.literal: vim.fs.dir")
    end)

    package.loaded[MODULE], package.preload[MODULE] = loaded, preload
    vim.env.LITWALK_SPEC = env
    assert(vim.uv.chdir(cwd))
    vim.fn.delete(base, "rf")
    assert(ok, tostring(err))
  end)
end)
