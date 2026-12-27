# Custom Astro Commands

## keymaps (Astro)

The keys below are the defaults of `languages.astro.keys`; each can be changed or switched off, see
[configuration](../../../../../docs/configuration.md#languagesastrokeys).

Without Telescope the file searches (`<leader>aC`, `<leader>aL`, `<leader>aP`, `:AstroListComponents`) use the chooser of ui.nvim;
`:AstroFindUsage` needs Telescope and says so.

| Mode | Key combination | Description                                                          |
| ---- | --------------- | -------------------------------------------------------------------- |
| n    | <leader>aC      | Opens Telescope to search for Astro components in src/components     |
| n    | <leader>aL      | Opens Telescope to search for Astro layouts in src/layouts           |
| n    | <leader>aP      | Opens Telescope to search for Astro pages in src/pages               |
| n    | <leader>as      | Jumps to the next <script> block                                     |
| n    | <leader>ay      | Jumps to the next <style> block                                      |
| n    | <leader>at      | Jumps to the template area (after the frontmatter)                   |
| n    | <leader>af      | Jumps to the start of the frontmatter                                |
| n    | <leader>an      | Cycles to the next Astro section (script/style/frontmatter)          |
| n    | <leader>ai      | Jumps to the next import statement                                   |
| n    | <leader>aI      | Inserts an import statement for an Astro component                   |
| v    | <leader>ax      | Extracts the visual selection into a new Astro component             |
| n    | <leader>ap      | Opens the current Astro page in the browser (dev server)             |
| n    | <leader>aF      | Formats the current Astro file                                       |

---

## autocmds (AstroQoL)

| Event        | Pattern | Description                                                  |
| ------------ | ------- | ------------------------------------------------------------ |
| BufWritePre  | *.astro | Formats Astro files before saving                            |
| BufWritePre  | *.astro | Runs the LSP code action for organising imports              |
| FileType     | astro   | Sets buffer-local options (indent, tabs, commentstring)      |
| FileType     | astro   | Defines syntax highlighting for the Astro frontmatter        |

Those four are the whole group: `:autocmd AstroQoL` lists exactly them. A
`VimLeavePre` that killed the dev server and a `BufWritePost` that checked for
missing component imports used to sit here too; both moved to insights.nvim
(`devserver` / `unimported`), generalised past Astro and configured through its
own `setup()` spec.

---

## user commands

| Command             | Arguments | Description                                       |
| ------------------- | --------- | ------------------------------------------------- |
| AstroDevStart       | –         | Starts the Astro dev server in a terminal split   |
| AstroDevStop        | –         | Stops the running Astro dev server (`pkill -f "astro dev"`, in the background) |
| AstroBuild          | –         | Builds the Astro project in the background (one build at a time; the output is shown when it ends) |
| AstroBuildCancel    | –         | Cancels the running build (also the progress UI, or quitting Neovim) |
| AstroPreview        | –         | Starts the preview of the production build        |
| AstroNewComponent   | [name]    | Creates a new Astro component                     |
| AstroNewPage        | [name]    | Creates a new Astro page                          |
| AstroListComponents | –         | Lists all Astro components via Telescope          |
| AstroFindUsage      | –         | Searches for usages of the current component      |
| AstroCheckStructure | –         | Checks the project structure for missing folders  |

---

## augroup

| Name     | Description                                                  |
| -------- | ------------------------------------------------------------ |
| AstroQoL | Groups all Astro-related autocommands for the QoL features   |

---

## implicit dependencies / prerequisites

| Component       | Purpose                                  |
| --------------- | ---------------------------------------- |
| telescope.nvim  | File and usage search                    |
| conform.nvim    | Formatter integration (fallback to LSP)  |
| Astro LSP       | Code actions, formatting                 |
| astro CLI       | Dev server, build, preview (on Windows the `astro` on an absolute `PATH` entry, never one from the current folder, started without a shell) |
| pkill           | Process termination (Linux/macOS)        |
| a platform opener | Browser preview, through `lsp.core.system_open`: `lib.nvim.cross.open_default` on Windows and WSL (no shell), `vim.ui.open` elsewhere, so `<leader>ap` is not Linux/macOS-only |

---

## notes on the structure

* all keymaps are buffer-local and active only for Astro files
* no global side effects outside the Astro context
* commands are idempotent and explicitly user-triggered
* autocmds are cleanly encapsulated in their own augroup

If wanted, this can also yield:

* generated README documentation
* an automatically produced help file (:h astro-qol)
* or a machine-readable overview (e.g. JSON / a Lua table)
