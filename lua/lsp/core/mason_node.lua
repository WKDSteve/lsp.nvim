---@module 'lsp.core.mason_node'
---@brief Resolve a Mason- or npm-global-installed Node language server to a direct `node <entry>` command.
---@description
--- Fixes a hanging quit on Windows, diagnosed and confirmed by measurement.
---
--- ## The problem
---
--- Mason exposes Node servers through batch shims, and there are two layers of
--- them. `mason/bin/tailwindcss-language-server.cmd` calls
--- `mason/packages/<pkg>/node_modules/.bin/<name>.cmd`, which finally starts
--- `node <entry>`. Starting the server through that shim gives:
---
---     nvim
---      └─ cmd.exe          <- the shim
---          └─ node.exe     <- the actual server
---
--- On quit, Neovim tears down the UI, kills its children, and then waits for
--- the stdout/stderr pipes to those children to CLOSE before calling `exit()`.
--- Windows has no process groups: Neovim kills `cmd.exe`, but `node.exe`
--- inherited the same pipe and keeps it open, so the wait never ends. The
--- screen is cleared and the terminal never comes back.
---
--- Measured on this config: quitting hung indefinitely with exactly that tree
--- (tailwindcss-language-server). Killing the `node.exe` by hand let Neovim
--- exit within seconds — which is what makes this a diagnosis rather than a
--- theory.
---
--- ## The fix
---
--- Skip the shims and run `node <entry>` directly, so the server is Neovim's
--- own child and the pipe closes when it dies. The entry point is read out of
--- npm's `.bin` shim, which has a stable generated shape ending in:
---
---     "%_prog%"  "%dp0%\..\@scope\pkg\bin\name" %*
---
--- so the path after `%dp0%` is what we want, resolved against the `.bin`
--- directory.
---
--- Parsing a generated file is not elegant, but the alternative -- hardcoding
--- one entry path per server -- breaks silently on every Mason update. This
--- returns nil whenever anything is unexpected, and callers then keep their
--- previous command: a failed parse costs the fix, never the server.

local M = {}

---@return string
local function mason_root()
  return vim.fn.stdpath("data") .. "/mason"
end

--- Read the entry script out of npm's generated `.bin/<name>.cmd` shim.
---@param bin_dir string  # the package's node_modules/.bin directory
---@param name string
---@return string|nil  # absolute path to the JS entry point
local function entry_from_shim(bin_dir, name)
  local shim = bin_dir .. "/" .. name .. ".cmd"
  local ok, lines = pcall(vim.fn.readfile, shim)
  if not ok or type(lines) ~= "table" then
    return nil
  end

  for _, line in ipairs(lines) do
    -- The invocation line ends with: "%_prog%"  "%dp0%\..\<rel>" %*
    -- Long-bracket pattern on purpose: no string escapes to get wrong, and
    -- `%%` is a literal `%` to the pattern matcher either way.
    local rel = line:match([["%%dp0%%(.-)"]])
    -- A real shim first asks `IF EXIST "%dp0%\node.exe"`: with Node installed into the npm prefix
    -- (nvm-windows, fnm, a zip install) that file exists, but it is the runtime, not the entry.
    if rel and rel ~= "" and not rel:lower():match("%.exe$") then
      rel = rel:gsub("\\", "/"):gsub("^/+", "")
      local abs = vim.fs.normalize(bin_dir .. "/" .. rel, { expand_env = false })
      if (vim.uv or vim.loop).fs_stat(abs) then
        return abs
      end
    end
  end

  return nil
end

--- Build a direct `node <entry>` command for a Node server installed by Mason or by `npm install -g`.
---
--- Returns nil off Windows (the shim indirection only exists there, and the
--- pipe problem it causes is Windows-specific), when the package is not
--- installed, or when the shim does not parse.
---@param mason_pkg string   # Mason package name, e.g. "tailwindcss-language-server"
---@param bin_name string|nil  # binary inside the package; defaults to `mason_pkg`
---@return string[]|nil cmd
function M.cmd(mason_pkg, bin_name)
  if vim.fn.has("win32") ~= 1 then
    return nil
  end

  bin_name = bin_name or mason_pkg

  local entry
  local bin_dir = mason_root() .. "/packages/" .. mason_pkg .. "/node_modules/.bin"
  if (vim.uv or vim.loop).fs_stat(bin_dir) then
    entry = entry_from_shim(bin_dir, bin_name)
  end
  if not entry then
    -- Not from Mason: `npm install -g` puts `<name>` (an sh shim without an extension) and
    -- `<name>.cmd` side by side. `exepath("<name>")` and the bare name start the sh shim, which
    -- Windows cannot spawn (ENOENT); the `.cmd` is the one that parses.
    -- Not `exepath()`, which on Windows finds a `.cmd` of the current directory first: it (and its
    -- script) would run on opening a file of a cloned repository, or hide the installed one. Only
    -- a shim outside the cwd counts, also when the cwd is on `$PATH`.
    local global = require("lsp.core.safe_cmd").find(bin_name .. ".cmd")
    if global then
      local dir = vim.fs.dirname(vim.fs.normalize(global, { expand_env = false }))
      -- Compared resolved: a symlinked or junctioned directory (macOS's /var -> /private/var)
      -- must not slip past the check.
      local realpath = (vim.uv or vim.loop).fs_realpath
      local real_dir = vim.fs.normalize(realpath(dir) or dir, { expand_env = false })
      local real_cwd =
        vim.fs.normalize(realpath(vim.fn.getcwd()) or vim.fn.getcwd(), { expand_env = false })
      if real_dir:lower() ~= real_cwd:lower() then
        entry = entry_from_shim(dir, bin_name)
      end
    end
  end
  if not entry then
    return nil
  end

  return { "node", entry }
end

--- `M.cmd()` with the server's arguments appended, falling back to `fallback`
--- unchanged when the direct command cannot be built. This is the shape server
--- configs want:
---
---     cmd = mason_node.cmd_or(
---       "tailwindcss-language-server",
---       { "tailwindcss-language-server", "--stdio" },
---       { "--stdio" }
---     )
---@param mason_pkg string
---@param fallback string[]   # the command to keep when resolution fails
---@param args string[]|nil   # arguments appended to `node <entry>`
---@param bin_name string|nil
---@return string[] cmd
function M.cmd_or(mason_pkg, fallback, args, bin_name)
  local direct = M.cmd(mason_pkg, bin_name)
  if not direct then
    return fallback
  end
  for _, a in ipairs(args or {}) do
    direct[#direct + 1] = a
  end
  return direct
end

---@param path string
---@return boolean
local function is_file(path)
  local stat = (vim.uv or vim.loop).fs_stat(path)
  return stat ~= nil and stat.type == "file"
end

---@param path string
---@return string
local function normalize(path)
  -- a folder called "$NAME" keeps its name
  return vim.fs.normalize(path, { expand_env = false })
end

--- What a batch shim passes its arguments (`%*`) to, when every such line says the same and has
--- a shape npm, pnpm or Mason write: `node "<script>" %*` or `"<another shim>.cmd" %*`.
--- Anything else, also flags of its own or a `NODE_PATH` to set up, is nil: better no answer than
--- a command that differs from what the shim runs.
---@param shim string
---@return string|nil target  # absolute path
local function shim_target(shim)
  local ok, lines = pcall(vim.fn.readfile, shim)
  if not ok or type(lines) ~= "table" then
    return nil
  end

  local quoted, node_is_prog
  for _, line in ipairs(lines) do
    if line:find("NODE_PATH", 1, true) then
      return nil
    end
    node_is_prog = node_is_prog or line:find('"_prog=node"', 1, true) ~= nil
  end
  for _, line in ipairs(lines) do
    if line:find("%*", 1, true) then
      local head, target = line:match('^(.-)"([^"]*)"%s+%%%*%s*$')
      if not target or (quoted and target ~= quoted) then
        return nil
      end
      head = vim.trim(head)
      local runs_it
      if target:lower():match("%.cmd$") then
        runs_it = head == "" or head == "@" or head:sub(-1) == "&"
      else
        runs_it = head == "node"
          or head == "@node"
          or head:match('[\\/]node%.exe"$') ~= nil
          or (node_is_prog and head:sub(-#'"%_prog%"') == '"%_prog%"')
      end
      if not runs_it then
        return nil
      end
      quoted = target
    end
  end
  if not quoted then
    return nil
  end

  -- `%dp0%` / `%~dp0` is the folder of the shim; any other variable is not ours to guess
  local rel = quoted:match("^%%dp0%%(.*)$") or quoted:match("^%%~dp0(.*)$")
  if (rel or quoted):find("%", 1, true) then
    return nil
  end
  if rel then
    rel = rel:gsub("\\", "/"):gsub("^/+", "")
    return normalize(vim.fs.dirname(normalize(shim)) .. "/" .. rel)
  end
  if not (quoted:match("^%a:[/\\]") or quoted:match("^[/\\]")) then
    return nil
  end
  return normalize(quoted)
end

--- The `node.exe` a shim would use: the one beside it, else the first on PATH. Not
--- `exepath()`, which on Windows looks into the current folder first, and no relative PATH
--- entry: a `node.exe` lying in a project must not be started.
---@param shim_dir string
---@return string|nil
local function find_node(shim_dir)
  local beside = shim_dir .. "/node.exe"
  if is_file(beside) then
    return beside
  end
  for _, dir in ipairs(vim.split(vim.env.PATH or "", ";", { plain = true, trimempty = true })) do
    dir = dir:gsub('^"(.*)"$', "%1")
    if dir:match("^%a:[/\\]") or dir:match("^[/\\]") then
      local candidate = normalize(dir .. "/node.exe")
      if is_file(candidate) then
        return candidate
      end
    end
  end
  return nil
end

--- Is `path` something `node` runs?
---@param path string
---@return boolean
local function is_node_script(path)
  if not is_file(path) then
    return false
  end
  local ext = path:match("%.([^./\\]+)$")
  if ext then
    ext = ext:lower()
    return ext == "js" or ext == "cjs" or ext == "mjs"
  end
  local ok, first = pcall(vim.fn.readfile, path, "", 1)
  return ok and (first[1] or ""):match("^#!.*node") ~= nil
end

--- `node <script>` for what the batch file `shim` would run: exactly this shim is read (following
--- Mason's `bin/<name>.cmd` into the package's `.bin/<name>.cmd`), so the answer is the same
--- install the shim starts. With it no `cmd.exe` is involved, which reads every argument again.
---
--- nil when anything is not as expected; the caller then has to treat `shim` as a batch file.
---@param shim string  # absolute path of a `.cmd`
---@param depth integer|nil
---@return string[]|nil cmd  # `{ node, script }`
function M.from_shim(shim, depth)
  depth = depth or 0
  local target = shim_target(shim)
  if not target then
    return nil
  end
  if target:lower():match("%.cmd$") then
    if depth >= 2 then
      return nil
    end
    return M.from_shim(target, depth + 1)
  end
  if not is_node_script(target) then
    return nil
  end
  local node = find_node(vim.fs.dirname(normalize(shim)))
  if not node then
    return nil
  end
  return { node, target }
end

return M
