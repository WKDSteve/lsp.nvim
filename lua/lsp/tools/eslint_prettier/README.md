# lsp.tools.eslint_prettier

Main entry for eslint/prettier tooling. Exposes `setup()` and `attach()`
(the latter registers autocmds/user commands). Works cross-platform and
resolves mason-installed binaries automatically.

## Windows: how the tools are started

npm and Mason install these tools as `.cmd` shims. Windows runs a `.cmd` through
`cmd.exe`, which reads the arguments again, so a file or folder name with `&`,
`%` or `(` would be read as part of a command. The tools are therefore started as
`node <script>`, read out of exactly the shim that would have run.

Where the shim cannot be resolved that way (a wrapper of its own, pnpm's
`NODE_PATH` shims), the `.cmd` is started only if
`lib.nvim.cross.batch_argv` finds nothing in the program path and the file name
that `cmd.exe` would read. Otherwise nothing is started and an error names the
word, for example `prettier not started: cmd.exe would read argument 2 ...`.
Rename the file or folder, or install the tool so that its shim is npm's own.
With a lib.nvim that has no `cross.batch_argv` yet, no `.cmd` is started at all.

The formatters conform.nvim runs are held to the same rules, its own definitions
(`stylua`, `jq`, ...) included: `lsp.formatter.conform.setup()` wraps
`conform.runner.build_cmd`. A formatter is started only when it is on an
absolute `PATH` entry or given as a full path (which is how conform names a
project's `node_modules/.bin`), never from the current folder. A formatter whose
`args` are one string (conform's `shellcheck`, `snakefmt`) runs through `'shell'`
with the file name unquoted in the line: it is started only for a path of
letters, digits, blanks and `_ . - : / \ + ~`.
