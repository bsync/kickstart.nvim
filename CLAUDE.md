# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

This is a personal Neovim configuration built on top of [LazyVim](https://github.com/LazyVim/LazyVim). It is loaded from `~/.config/nvim` when `nvim` starts — there is no build step. Changes take effect on the next `nvim` launch (or after `:Lazy reload`).

## Architecture

Boot order is dictated by LazyVim's conventions, not by file names:

1. `init.lua` calls `require("config.lazy")`.
2. `lua/config/lazy.lua` bootstraps `lazy.nvim`, then loads two specs in order:
   - `{ "LazyVim/LazyVim", import = "lazyvim.plugins" }` — the full LazyVim plugin set.
   - `{ import = "plugins" }` — every `*.lua` file under `lua/plugins/`, which **overrides or extends** the LazyVim defaults using lazy.nvim's spec-merging rules.
3. LazyVim auto-loads `lua/config/options.lua` before plugins, and `lua/config/keymaps.lua` + `lua/config/autocmds.lua` on the `VeryLazy` event. Do not `require` these manually.
4. `after/ftplugin/<ft>.lua` runs per-buffer for that filetype (e.g. `python.lua` adds a breakpoint mapping only in Python buffers).

When adding a plugin or changing behavior, decide which layer you're touching:
- New/overridden plugin spec → new file in `lua/plugins/` returning a table. Files there are auto-imported; there is no central registry to update.
- Global option / leader / vim.g variable → `lua/config/options.lua`.
- Global keymap → `lua/config/keymaps.lua`.
- Filetype-specific behavior → `after/ftplugin/<ft>.lua`.

`lua/plugins/example.lua` is an inert reference file (`if true then return {} end`) — leave it as documentation of common spec patterns; do not add live config there.

## Conventions that differ from vanilla LazyVim

- **Leader key is `;`** (`vim.g.mapleader = ";"`, also as localleader). Any new mapping should assume this. The default `<leader>,` binding is deleted in `keymaps.lua`.
- **`vim.g.autoformat = false`** — LazyVim's format-on-save is globally off. `conform.nvim` is configured with `format_on_save = false` to match. Formatting is manual (`<leader>cf` / `:Format`). Preserve this unless the user asks otherwise.
- **Formatters** (conform.nvim in `lua/plugins/conform.lua`): lua → stylua, python → black, sh → shfmt. Lua style is enforced by `stylua.toml` (2-space indent, 120-column width).
- **Python type checker is `basedpyright`**, not pyright. It is selected by `vim.g.lazyvim_python_lsp = "basedpyright"` in `options.lua`; the `lang.python` extra (enabled in `lazyvim.json`) reads that variable and sets `enabled = false` on the other Python servers (pyright, ruff_lsp), keeping `ruff` alongside for linting. basedpyright's own settings (workspace root, `typeCheckingMode`, diagnostic overrides) live in `lua/plugins/lsp.lua`. There is no LSP server list in this config other than that file — servers come from whatever mason has installed, which `mason-lspconfig`'s `automatic_enable` turns on. So disabling a server outside the extra's set means an explicit `<server> = { enabled = false }` entry, not just removing a spec.
- **Two servers implementing the same capability can attach to one buffer and duplicate results.** `automatic_enable` starts *every* installed mason package that nothing excludes, so `gr` (`vim.lsp.buf.references`, mapped in LazyVim `plugins/lsp/init.lua`) concatenates all attached clients with no dedup — two `referencesProvider` servers mean every reference is listed twice. `ts_ls` is explicitly disabled in `lsp.lua` for exactly this reason (vtsls supersedes it). Python escapes this only because LazyVim's own python extra hard-disables the losing server; check for a second attached client before debugging anything else.
- **WSL markdown preview**: `options.lua` defines `OpenMarkdownPreview` which shells out to `/mnt/c/.../chrome.exe` on WSL and `xdg-open` elsewhere; `markdown.lua` sets port 1702. This is WSL-aware by design.
- **Explorer is `mini.files`**, not neo-tree or snacks.explorer. `<leader>e` opens it at cwd; `-` opens it at the current buffer's parent. `mini.lua` sets `use_as_default_explorer = true` and overrides `snacks.nvim` with `explorer.replace_netrw = false` so that editing a directory (e.g. `:e .`) hands off to mini.files instead of snacks. An autocmd closes the window on `BufWipeout` to avoid a stuck buffer.

## The `<leader>g` (git) namespace

Reorganized so each git plugin owns one sub-prefix. There is **no `<leader>gh` "hunks" group** — `git.lua` strips it from which-key's spec and replaces LazyVim's whole gitsigns `on_attach` (chaining it would leave the old buffer-local `<leader>gh*` maps in place, and buffer-local maps can't be cleanly deleted afterwards). So:

- **`<leader>gs*` = gitsigns.** Buffer-local actions in `git.lua`'s `on_attach` (`gss`/`gsr` stage/reset hunk, `gsS`/`gsR` buffer, `gsu` undo stage, `gsp`/`gsP` inline/float preview, `gsb`/`gsB` blame, `gsd`/`gsD` diff this); global ones in `git.lua`'s `keys` (`gsq` quickfix all hunks; `gsi`/`gsI` point the gutter base at the trunk / `integration` merge-base via the `gitsigns_base_merge_base(branch)` helper at the top of the file — add another standard branch by adding a key that calls it; passing `nil` means the trunk; `gsc` previous commit; `gsU` upstream as pushed, i.e. unpushed changes; `gsx` back to the index). Adding a gitsigns binding means picking a sub-key here, not a new top-level `<leader>g` key.
- **Trunk = `main` or `master`, resolved per keypress** by `default_branch()` at the top of `git.lua`: `origin/HEAD` if set (`git remote set-head origin -a` fixes a clone missing it), else the first of `main`, `master` that exists as a remote or local ref. `gsi` and `gdi` use it; nothing hardcodes either name.
- **`<leader>gd*` = diffview** (which-key group "diff view"): `gdi`/`gdI` vs the `origin/<trunk>` / `origin/integration` merge-base (three-dot, including uncommitted work; `gdi` falls back to the local trunk when there is no `origin/<trunk>`; `gdI` uses the remote ref so a stale local `integration` can't pull merged-in commits into the diff — `git fetch` first), `gdx` working tree only, `gdD` close. Nothing diffview sits on a top-level `<leader>g` key.
- The snacks pickers on `<leader>gd`, `<leader>gD`, and `<leader>gs` are disabled in `git.lua`; git status lives on `<leader>fG` instead. `<leader>gD` stays disabled rather than reverting to snacks' "Git Diff (origin)" — the point of the sub-prefixes is to keep the top-level namespace to one key per plugin. LazyVim's remaining single-key `<leader>g` bindings (`gg` lazygit, `gb` blame line, `gf` file history, `gl`/`gL` log, `gB` browse, `gi`/`gI`/`gP` GitHub issues & all PRs) are untouched; snacks' `gp` (open PRs) is disabled so the key can step hunks across files.
- Hunk motions: `]h`/`[h` and `]c`/`[c` both step hunks (falling back to vim's diff motions in a diff window), `]H`/`[H` jump to first/last, `]C`/`[C` step with a floating preview. `git.lua` unbinds `]c`/`[c` from treesitter-textobjects class navigation to make that possible.
- **`<leader>gn`/`<leader>gp` step hunks across files**: the next (previous) hunk in this file, else the first (last) hunk of the next (previous) changed file in path order, wrapping. "Changed" is against the gutter base, read from gitsigns' global `config.base` (set by `gsi`/`gsI`/`gsU`/`gsc` and by `gdi`/`gdI`, which point it at the merge-base they diff against; `gsx` and `gdx` reset it; unset = the index), plus untracked files; deleted files are skipped. `nav_hunk_across_files` at the top of `git.lua`. `]h`/`[h` step within the file.

## AI plugin stack (heads-up for conflicts)

`lua/plugins/opencode.lua` and `lua/plugins/ai.lua` register the **two** AI integrations side by side:
- `nickjvandyke/opencode.nvim` (in `opencode.lua`) — runs the OpenCode v2 TUI inside a `snacks.terminal` float.
- `coder/claudecode.nvim` (in `ai.lua`) — Claude Code bridge. `ai.lua` returns an empty spec unless `NVIM_AI=claude`, so the plugin is not even installed in the default (opencode) mode.

They share the `<leader>a*` namespace. The launcher (`<leader>at`), "send code" (`<leader>aa`), and switch-session (`<leader>ar`) bindings are **claimed conditionally at startup** via `has_claude = (vim.env.NVIM_AI == "claude") and vim.fn.executable("claude") == 1`: when true, `ai.lua` maps them to Claude Code (`ClaudeCode` / `ClaudeCodeSend`+`ClaudeCodeTreeAdd` / `ClaudeCode --resume`) and loads `claudecode.nvim`; otherwise `opencode.lua` maps them to opencode (`snacks.terminal.toggle(...)` / `ask("@this: ")` / focus the TUI and run `/sessions`). Set `NVIM_AI=claude` to force the Claude side (costs money); opencode is the default. Each file computes `local has_claude = ...` at the top and gates those keys behind it, so exactly one plugin ever owns them — do not add `<leader>at`/`<leader>aa`/`<leader>ar` unconditionally in either file. Claude's diff-accept lives on `<leader>aA` (accept) / `<leader>ad` (deny). When editing bindings here, check both blocks.

**OpenCode v2 notes** (`lua/plugins/opencode.lua`):
- The plugin is pinned to `version = "main"` because upstream ships v2 support on `main` while the released tags are still v1. `lazy-lock.json` pins commit `4851ae5` (v2 API); if the on-disk checkout is older than the lock, run `:Lazy sync`.
- OpenCode v2 has **no `--port` flag** — the CLI starts/attaches to a background service that registers itself in the state dir (`~/.local/state/opencode/service.json`), and the plugin discovers that registration automatically. `opencode --port` exits non-zero in v2, so never reintroduce it.
- v2 removed `require("opencode").toggle()` and `require("opencode").select_session()`; the plugin also dropped the `submit` option on `ask()` and the `server.stop`/`server.toggle` options. `<leader>at` therefore drives `snacks.terminal` directly.
- The TUI command is `opencode --continue`, not bare `opencode`: `ask()` prompts the most recently updated session for the cwd via the server API, and bare `opencode` always creates a fresh TUI session. `--continue` attaches the TUI to that same session. A `User` autocmd on `OpencodeEvent:session.execution.started` also shows (or opens) the TUI when a prompt starts executing.
- `<leader>ar` focuses that same TUI and sends `/sessions` into it (via `nvim_chan_send`), which opens OpenCode v2's own session picker. v2 has **no `/resume`** — that was v1; the v2 equivalents are `/sessions`, Ctrl+X then L, and Ctrl+O for sessions plus projects.
- **`<leader>aS` is not a session picker.** `require("opencode").select()` is v2's prompt/command palette: a `snacks.picker` over the configured prompts (`diagnostics`, `explain`, `implement`, `review`, …) plus the server's registered commands, executed against the most recently updated session for the cwd (`Server:resolve_session()`). It talks to the server directly — no TUI needed — and it replaced v1's `select_session()`, so it does not supersede `<leader>ar`. The two complement each other: `<leader>ar` picks *which session*, `<leader>aS` picks *what to run in it*.
- **One TUI only.** Snacks identifies a terminal by `cmd` + `cwd` + `count`, so `opencode.lua` pins both (`cwd = LazyVim.root.get()`, `count = 1`) in `terminal_opts()`. Dropping either field makes every buffer switch or count prefix spawn another OpenCode TUI.
- `<leader>at` is mapped in **terminal mode as well as normal mode**, so the float can be toggled from inside the TUI itself (upstream's `floaterm.lua` does the same for `<leader>tt`/`<leader>tn`/`<leader>tp`). The cost is a leader-timeout delay on a leading `;` typed into a terminal, and `;a…` is intercepted rather than passed through to the shell.

`lua/plugins/copilot.lua` wires `Exafunction/windsurf.vim` (Codeium) with insert-mode accept/cycle mappings (`<C-g>`, `<C-;>`, `<C-,>`, `<C-x>`).

## Common commands inside Neovim

- `:Lazy` — plugin manager UI (sync / update / clean).
- `:Lazy sync` — install + update + clean in one go after editing a plugin spec.
- `:Mason` — manage external tools (LSPs, formatters, linters).
- `:checkhealth` — diagnose plugin/runtime issues.
- `:Format` (conform.nvim) — format the current buffer on demand.

## Committed vs. ignored

`lazy-lock.json` **is** committed — it pins plugin commits for reproducible installs, so include it when a plugin change moves the lockfile. `.gitignore` excludes scratch files (`tt.*`, `foo.*`, `*.log`, `.tests`, `.repro`, `data`, `doc/tags`).

Because the lockfile is regenerated on every `:Lazy sync`, it conflicts on nearly every merge/rebase. `.gitattributes` marks it `merge=ours` so git auto-resolves it to the current branch's version (on a rebase, that's the base) instead of stopping. The resolution is never authoritative — whichever side wins, `:Lazy sync` reconciles it against the specs on next launch, and `git checkout <sha> -- lazy-lock.json` + `:Lazy restore` still rolls back to any past pinned set. The driver itself lives in local config, not the repo, so **a fresh clone must run `git config merge.ours.driver true`** — without it git silently falls back to a normal text merge and conflicts as before (no error, so it fails quietly). One side effect: a commit that touches *only* the lockfile (like `f6e7311 plugin lock updates`) resolves to an empty patch during a rebase and gets dropped.
