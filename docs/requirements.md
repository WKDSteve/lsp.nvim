# Requirements

## Required

| | |
| --- | --- |
| Neovim | **0.11+** |
| [lib.nvim](https://github.com/WKDSteve/lib.nvim) | `require("lsp")` itself fails without it (the `:Lsp` command, among other things, is built on its user-command composer). With one that has no `lib.nvim.fs.foreign_host` yet, a preview opens no file whose path is not plainly on this computer; `:checkhealth lsp` says so. The workspace diagnostics populate needs one with `lib.nvim.async.shared` |

## Optional

Each detected at runtime; what you lose without it is noted per row. The pack
installs and configures conform.nvim, lazydev.nvim, workspace-diagnostics.nvim,
trouble.nvim (with nvim-web-devicons), lensline.nvim, inc-rename.nvim and a
completion engine. fzf-lua, gitsigns.nvim, mason.nvim, ui.nvim, docmap.nvim,
gopath.nvim, hover.nvim, telescope.nvim and nvim-ts-autotag it does not, so
those are bring-your-own either way:

| | |
| --- | --- |
| [conform.nvim](https://github.com/stevearc/conform.nvim) | The formatter front end; without it formatting falls back to the LSP |
| [trouble.nvim](https://github.com/folke/trouble.nvim) | The diagnostics list |
| [lazydev.nvim](https://github.com/folke/lazydev.nvim) | Neovim-aware `lua_ls` completion |
| [workspace-diagnostics.nvim](https://github.com/artemave/workspace-diagnostics.nvim) | Diagnostics beyond the open buffers |
| [fzf-lua](https://github.com/ibhagwan/fzf-lua) | The pickers, the finder, and the diff preview in `lsa`'s code-action list; without it `lsa` is the native list |
| [gitsigns.nvim](https://github.com/lewis6991/gitsigns.nvim) | Hunk actions in the code-action list, with `code_actions.gitsigns` |
| [hover.nvim](https://github.com/WKDSteve/hover.nvim) | The border names of the signature float; without it a hover.nvim border name becomes rounded |
| [nvim-web-devicons](https://github.com/nvim-tree/nvim-web-devicons) | The file icon in the winbar breadcrumb; without it a generic file glyph |
| [lensline.nvim](https://github.com/oribarilan/lensline.nvim) | Code lenses |
| [inc-rename.nvim](https://github.com/smjonas/inc-rename.nvim) | Live-preview rename |
| [mason.nvim](https://github.com/mason-org/mason.nvim) | Server and tool installation |
| [docmap.nvim](https://github.com/WKDSteve/docmap.nvim) | Answers the call hierarchy of Lua buffers; without it there is none |
| [gopath.nvim](https://github.com/WKDSteve/gopath.nvim) | Resolves env links in Markdown; without it a simpler built-in resolver |
| [telescope.nvim](https://github.com/nvim-telescope/telescope.nvim) | The Astro file and usage searches; without it the file searches use `ui.kit`'s chooser and the usage search is not available |
| [nvim-ts-autotag](https://github.com/windwp/nvim-ts-autotag) | Tag auto-closing in Astro buffers; without it a built-in manual auto-close |
| A completion engine | nvim-cmp or [blink.cmp](https://github.com/saghen/blink.cmp), both wired if present |
| [ui.nvim](https://github.com/WKDSteve/ui.nvim) | Backs the key help of the `:LspDoctor` scratch report (without it the keys are said in a message; the reports themselves do not need it), the root-scope and workspace-folder pickers, `:Lsp info`'s viewer, `ts_type_lookup`'s viewer, and astro's scaffold prompts (`ui.kit.select`/`ui.kit.input`/`ui.kit.viewer`) — those specific commands need it if actually invoked, the rest of the plugin does not |

`:checkhealth lsp` reports which of them resolved. See [installation.md](installation.md)
for how `import = "lsp.pack"` installs and configures most of the optional
list in one step.
