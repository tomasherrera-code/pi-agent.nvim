# pi-agent.nvim — 4-Phase Editor UX/UI Polish (Visual Keymaps, Cursor Spinner, Typewriter & Ghost Text)
Branch: `feat/ux-polish-4phases` | Delivery strategy: `ask-on-risk`
Runner: `nvim --headless -u NONE -i NONE --cmd "set rtp^=." -c "luafile tests/smoke.lua"`

## Specs

- **S1** — Phase 1 Architectural Audit & Backward-Compatible Configuration:
  - Preserve full compatibility with existing `require("pi_agent").setup(opts)` while exposing sensible configurable defaults for `opts.spinner`, `opts.animation`, `opts.ghost_text`, and `opts.keys`.
- **S2** — Phase 2 Visual & Normal Keymap Discoverability + `which-key` Group Registration:
  - Every `vim.keymap.set` across the plugin includes a clear `desc`.
  - Visual mode (`mode = { "v", "x" }`) registers explicit group and sub-shortcuts under the configured prefix (`keys.prefix`, default `<leader>a`, configurable e.g. `<leader>p`) operating on the active visual selection without losing the `'<` / `'>` range (Quick Menu on selection, Edit/Ask on selection, Explain selection, Refactor selection, Chat on selection, Send to TUI, Abort, Cheatsheet).
  - Optional `pcall(require, "which-key")` integration registers the main group (`group = "Pi Agent"`) in both Normal (`"n"`) and Visual (`"v"`, `"x"`) modes using v3 `wk.add` first (zero deprecation warnings) with v2 `wk.register` fallback.
- **S3** — Phase 3 Cursor/Selection Loading Indicator (`lua/pi_agent/ui/spinner.lua`):
  - Dedicated namespace `pi_agent_spinner` + `nvim_buf_set_extmark` `virt_text` on the cursor line (or end of visual selection block) displaying animated frames (`⠋ Pensando...`, `⠙ Pensando...`, localized) with `PiAgentSpinner` (`DiagnosticInfo` / `Comment`).
  - `vim.uv.new_timer()` rotating frames every `80-100ms` (`90ms` default) via `vim.schedule`.
  - Strict cleanup (`timer:stop()` + `timer:close()` + `nvim_buf_clear_namespace`) immediately on first response chunk, error/timeout, user abort, or buffer close/wipeout.
- **S4** — Phase 4 Typewriter Streaming Effect (`lua/pi_agent/ui/typewriter.lua`):
  - Progressive buffer insertion queue driven by a high-frequency `vim.uv.new_timer()` (`12ms` default, `1-3` UTF-8 chars per tick configurable via `opts.animation.speed`) using `vim.api.nvim_buf_set_text` and grouped into a single `u` undo block (`undojoin`).
  - Smooth cursor follow (`nvim_win_set_cursor`) only while the target window still displays the target buffer (buffer-switch safe), plus temporary active-line highlight (`PiAgentTypewriterLine` -> `DiffAdd` / `IncSearch`) cleared upon completion.
  - Instant flush / cancellation via `<Esc>` (dumps remaining queued text immediately) and `:PiAbort` (cancels active request/animation cleanly without corrupting the buffer).
- **S5** — Phase 5 Standalone Inline Ghost-Text Completion (`lua/pi_agent/completion/ghost_text.lua`):
  - Configurable via `opts.ghost_text = { enabled = true, debounce_ms = 400, keymap_accept = "<Tab>" }` (harmonized with `opts.completion` so only one `TextChangedI` engine runs).
  - Strict `vim.uv.new_timer()` debounce on `TextChangedI`, immediate cleanup & cancellation on `CursorMovedI`, `InsertLeave`, `BufLeave`, and `BufWipeout`.
  - Background FIM request (filetype + prefix + suffix, code-only output), rendered via `nvim_buf_set_extmark` with inline `virt_text` (`PiGhostText` dim gray italic) and `virt_lines` for multiline completions.
  - Smart `expr = true` `<Tab>` acceptance: inserts suggestion via `nvim_buf_set_text` + clears extmark + returns `""` when visible; delegates to `nvim-cmp` / `blink.cmp` / native `<Tab>` otherwise.

## Tasks

- **T1** (S1, S2) — Visual & Normal keymap descriptions, visual selection sub-shortcuts (`<prefix><Space>`, `a`, `e`, `f`, `C`, `v`, `x`, `?`) preserving `'<`/`'>`, and v3-safe `which-key` group registration. — route: inline (`gentle-ai-worker` 404 unavailable) | status: done | commit: cfb1ea1
- **T2** (S1, S3) — Cursor/selection animated loading spinner (`lua/pi_agent/ui/spinner.lua`) with strict lifecycle cleanup. — route: inline | status: done | commit: cfb1ea1
- **T3** (S1, S4) — Progressive UTF-8 typewriter engine (`lua/pi_agent/ui/typewriter.lua`) with active-line highlight, smooth cursor follow, `<Esc>` instant flush, `:PiAbort`, and single-step `u` undo integration in `inline_edit.lua`. — route: inline | status: done | commit: cfb1ea1
- **T4** (S1, S5) — Standalone `lua/pi_agent/completion/ghost_text.lua` (`opts.ghost_text`, `PiGhostText` highlight, 400ms `TextChangedI` debounce, smart `<Tab>` `expr = true`, zero timer leaks) + docs (`README.md`, `doc/pi-agent.txt`, `config.lua` docstrings) & E2E verification. — route: inline | status: done | commit: cfb1ea1 (Slice 1 boundary; RED -> GREEN 24/24 checks `SMOKE OK` + live NvChad `LIVE_NVCHAD_UX_OK WK_NOTIFS=0`)

## Log

- **L1** (2026-12-26, architectural audit complete): Audited `lua/pi_agent/{init,config,keys,commands,inline_edit,theme,i18n}.lua`, `lua/pi_agent/completion/init.lua`, `lua/pi_agent/ui/{init,ghost,input}.lua`, `lua/pi_agent/context/{init,fim}.lua`, and `tests/smoke.lua` (20 existing checks). Identified that `which-key` v3 (`3.17.0` in user's NvChad) deprecates `wk.register` in favor of `wk.add` (calling `wk.add` first eliminates warnings), Check #5 reserves `" ac"` as omitted without `pi.nvim` (so `:PiAbort` binds cleanly to `<prefix>x`), and `completion/init.lua` will delegate to `completion/ghost_text.lua` so `opts.ghost_text` and `opts.completion` share one non-duplicating `TextChangedI` pipeline.
