# Glossary

The words this repository uses, explained as far as they matter here. It is not
a manual: each entry says what the term means in lsp.nvim and where to read
more. The routes are listed in [BINDINGS.md](BINDINGS.md).

- [Setup and configuration](#setup-and-configuration)
- [Servers and roots](#servers-and-roots)
- [Diagnostics, formatting and health](#diagnostics-formatting-and-health)
- [Indicators and navigation](#indicators-and-navigation)
- [Protocol and Neovim](#protocol-and-neovim)
- [Family libraries](#family-libraries)

## Setup and configuration

| Term | Meaning here | More |
| --- | --- | --- |
| **Pack** | `import = "lsp.pack"`: the lazy.nvim specs that install and configure the third-party plugins. What gets installed is set in `vim.g.lsp_nvim.pack`, separately from `opts`. | [installation.md](installation.md#with-or-without-the-pack) |
| **Integration** (adapter) | The code that wires one third-party plugin, used when that plugin is there. The core does not know these plugins. | [architecture.md](architecture.md) |
| **Preset** | `lean`, `default` or `full`: how much should run on this machine. `lean` turns down the continuous work and binds the minimal keys. Not the same as `keymaps.preset`. | [configuration.md](configuration.md#preset-one-word-for-twenty-fields) |
| **Layers** | Where an option value comes from: defaults, preset, `setup()`, project file; the later wins. Warnings name the layer. | [configuration.md](configuration.md#four-layers-and-why-they-are-in-that-order) |
| **Project file** | `.nvim-lsp.json` in a checkout: settings for this project only, limited to an allowlist of keys. | [CONFIGURATION.md](FEATURES/CONFIGURATION.md) |
| **Keymap catalogue** | The list of all actions with their keys; `keymaps.map.<action>` moves or drops one. | [BINDINGS.md](BINDINGS.md) |

## Servers and roots

| Term | Meaning here | More |
| --- | --- | --- |
| **Server registry** | Turns the names in `servers` into server modules, sets them up and enables them. A broken one is skipped with a warning. | [SERVERS.md](FEATURES/SERVERS.md#server-registry) |
| **Capabilities** | What Neovim tells a server it can do, built from the base protocol and the completion plugins. | [SERVERS.md](FEATURES/SERVERS.md#capabilities) |
| **Auto restart** | A crashed server is started again with growing delays and a limit. A deliberate stop is not a crash. | [SERVERS.md](FEATURES/SERVERS.md#automatic-restart-after-a-crash) |
| **Idle stop** | A server whose buffers have all been out of sight for a while is stopped, and started again when one is shown (lua_ls and marksman by default). | [SERVERS.md](FEATURES/SERVERS.md#idle-stop) |
| **Restart, force-restart, recover** | `restart` for a misbehaving server, `force-restart` for a wedged one, `recover` for one that is configured for the buffer but never came up. | [WORKFLOW.md](WORKFLOW.md#restart-force-restart-recover--an-escalation-ladder-not-three-synonyms) |
| **Root scope** | Global switch for how a project root is found: working directory, git root or the file's path. It reaches only a server whose root resolver reads it (today `lua_ls`). | [WORKSPACE.md](FEATURES/WORKSPACE.md) |
| **Workspace folder** | An extra project folder added to a running server without a restart (`:Lsp root add`). | [WORKSPACE.md](FEATURES/WORKSPACE.md) |
| **Env link** | A Markdown link starting with `$VAR`, `${VAR}` or `~`; lsp.nvim resolves it through its own small in-process client. | [SERVERS.md](FEATURES/SERVERS.md#per-language-and-per-server-setup) |

## Diagnostics, formatting and health

| Term | Meaning here | More |
| --- | --- | --- |
| **Publish throttle** | Limits how often a server's diagnostics are redrawn; `diagnostics.debounce_ms = 0` turns it off. | [DIAGNOSTICS.md](FEATURES/DIAGNOSTICS.md) |
| **Workspace diagnostics** | Diagnostics for files that are not open, switched globally and per project (`:Lsp workspace`). It refuses above `max_files` files (the size gate). | [DIAGNOSTICS.md](FEATURES/DIAGNOSTICS.md#workspace-diagnostics) |
| **LSP fallback** | Formatting goes to conform.nvim first and to the language server otherwise. `:Lsp format which` says which would run. | [FORMATTER.md](FEATURES/FORMATTER.md) |
| **Doctor** (`:LspDoctor`) | Per-buffer reports: expected and running servers, executables, capabilities, provider conflicts. | [DOCTOR.md](FEATURES/DOCTOR.md) |
| **Probe** | The doctor report that hands the servers broken content to see whether diagnostics come back. It is not part of `all`. | [DOCTOR.md](FEATURES/DOCTOR.md) |
| **Health check** | `:checkhealth lsp`: environment, configuration warnings, key collisions, servers and plugins. | [health.md](health.md) |

## Indicators and navigation

| Term | Meaning here | More |
| --- | --- | --- |
| **Inlay hints** | Neovim's hints inside the line, switched globally and per filetype (`:Lsp hints`). | [INDICATORS.md](FEATURES/INDICATORS.md#inlay-hints) |
| **Code-action indicator** (lightbulb) | Marks the cursor line when a code action is available; by default only `quickfix` and `source` kinds. | [INDICATORS.md](FEATURES/INDICATORS.md#code-action-indicator) |
| **Breadcrumb** | `folder > file > symbols` as chips in the winbar. Folder and file answer mouse clicks. | [INDICATORS.md](FEATURES/INDICATORS.md#lsp-breadcrumb-winbar) |
| **Implementation marker** | A count such as `2 impl` behind an interface. Off by default. | [INDICATORS.md](FEATURES/INDICATORS.md#implementation-markers) |
| **Peek** | The definition (or type, implementation, declaration) in a floating, editable window over the code. | [NAVIGATION.md](FEATURES/NAVIGATION.md#peek) |
| **Finder** | One list of references, implementations and definitions; needs fzf-lua. | [NAVIGATION.md](FEATURES/NAVIGATION.md#finder) |

## Protocol and Neovim

| Term | Meaning here | More |
| --- | --- | --- |
| **LSP** / **language server** | The protocol Neovim uses to get definitions, diagnostics, completion and more from a program per language. | [Language Server Protocol](https://microsoft.github.io/language-server-protocol/) |
| **In-process client** | A language server written in Lua that runs inside Neovim, used for gitsigns hunk actions and env links. Its name starts with `lsp.nvim`. | [NAVIGATION.md](FEATURES/NAVIGATION.md#code-actions) |
| **Mason** | mason.nvim installs servers and tools. lsp.nvim asks it to only when `mason.ensure_install` is on (off by default). | [requirements.md](requirements.md) |

## Family libraries

| Term | Meaning here | More |
| --- | --- | --- |
| **lib.nvim** | Shared base of the plugins of this family: command layer, notifications, file writes, progress. | [lib.nvim](https://github.com/WKDSteve/lib.nvim) |
| **ui.nvim** | Draws the root-scope and workspace-folder pickers, the `:Lsp doctor` report, the `:Lsp info` and type lookup viewers and the Astro prompts (`ui.kit`). | [ui.nvim](https://github.com/WKDSteve/ui.nvim) |
| **testing.nvim** | Test runner of this family; runs the specs headless. | [testing.nvim](https://github.com/WKDSteve/testing.nvim) |
