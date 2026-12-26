# CONTEXT — pi-agent.nvim

Living project-context document. **Any model working on this repo must read this
file first and append to the Changelog after every change.** The goal: a complete
Neovim plugin for using pi/gentle-shell agents inside Neovim, with many options,
built iteratively.

## Goal

A minimalist, colorscheme-adaptive, zero-friction Neovim plugin for agent usage
with pi/gentle-shell inside Neovim: persistent floating TUI sessions, native
buffer & visual-selection context, cached model/thinking/provider pickers with
matched semantic icons — adapting to whatever agent backends are installed.

## Current state (2026-12-26)

Working v0.7 (4-Phase Editor UX/UI Polish + 10-Language i18n + Copilot AI Suite on `main`):
1. **Phase 2 UX — Visual & Normal Keymap Discoverability (`keys.lua`, `commands.lua`)**:
   - Every `vim.keymap.set` across the plugin carries an explicit `desc`.
   - Rich Visual-mode (`mode = { "v", "x" }`) selection actions (`<prefix><Space>` Selection Menu, `<prefix>a` Edit/Ask, `<prefix>e` Explain, `<prefix>f` Refactor, `<prefix>C` Side Chat, `<prefix>v` Send to TUI, `<prefix>x` Abort, `<prefix>?` Cheatsheet) preserve `'<` and `'>`.
   - Optional `which-key.nvim` group registration (`group = "Pi Agent"`, `mode = { "n", "v", "x" }`) calls v3 `wk.add` first (zero deprecation warnings) with v2 `wk.register` fallback.
2. **Phase 3 UX — Animated Cursor/Selection Spinner (`ui/spinner.lua`)**:
   - Dedicated `pi_agent_spinner` namespace + `virt_text` rotating every `90ms` (`vim.uv.new_timer()` + `vim.schedule`), strictly cleaned up on first token, error/timeout, `:PiAbort`, or `BufDelete`/`BufWipeout`.
3. **Phase 4 UX — Progressive UTF-8 Typewriter Engine (`ui/typewriter.lua`, `inline_edit.lua`)**:
   - `12ms` timer inserting `1-3` UTF-8 characters per tick (`opts.animation.speed`) via `nvim_buf_set_text` inside a single `u` undo block (`undojoin`), smooth cursor follow (buffer-switch safe), active-line `PiAgentTypewriterLine` highlight, `<Esc>` instant flush, and `:PiAbort` safe cancellation.
4. **Phase 5 UX — Standalone Inline Ghost-Text Module (`completion/ghost_text.lua`, `ui/ghost.lua`)**:
   - Configurable via `opts.ghost_text = { enabled = true, debounce_ms = 400, keymap_accept = "<Tab>" }` (harmonized with `opts.completion`), `PiGhostText` dim italic inline `virt_text` + `virt_lines`, smart `expr = true` `<Tab>` accept/fallback, and immediate cleanup on `CursorMovedI` / `InsertLeave` / `BufLeave`.
5. **NES, `pi-(<modelo>)` Side Chat, Live Diff Hunks, MCP & 10-Language i18n** (`nes/init.lua`, `chat/init.lua`, `agent/*`, `mcp/init.lua`, `i18n.lua`).
All 24 deterministic headless integration tests in `tests/smoke.lua` pass (`SMOKE OK`), plus live NvChad verification (`LIVE_NVCHAD_UX_OK WK_NOTIFS=0`).

## Architecture

```
plugin/
└── pi_agent.lua         -- Standard Neovim runtime bootstrap guard (vim.g.loaded_pi_agent)
lua/pi_agent/
├── init.lua             -- M.setup(opts), convenience API (menu, toggle, ask, status, active_backend)
├── config.lua           -- defaults + list-safe deep_extend (api.providers, completion, theme, ui, terminal, keys)
├── icons.lua            -- semantic Nerd Font icons per action, capability, and thinking level
├── theme.lua            -- adaptive "auto" preset (incl. PiAgentGhostText -> Comment) + "rose" preset
├── api/
│   ├── init.lua         -- agnostic LLM router + async credential resolver (setup fn, env, models.json, pi auth)
│   ├── sse.lua          -- stateful TCP-chunk SSE line parser + curl -K - (stdin headers) vim.system runner
│   └── adapters/
│       ├── openai.lua   -- OpenAI-compatible Chat-FIM & native /completions SSE (OpenRouter, NVIDIA, Groq, Ollama...)
│       └── gemini.lua   -- Google Gemini :streamGenerateContent?alt=sse adapter
├── context/
│   ├── init.lua         -- buffer, visual-selection (vim.fn.getregion + marks), and LSP diagnostics builder
│   └── fim.lua          -- FIM context: prefix/suffix window, Treesitter enclosing scope, recent open buffers
├── ui/
│   ├── init.lua         -- minimalist floating menu selector + floating status card
│   ├── input.lua        -- auto-growing floating prompt with <C-p>/<C-n> history
│   └── ghost.lua        -- extmark ghost-text renderer (inline virt_text + multiline virt_lines)
├── completion/
│   └── init.lua         -- Phase 1 FIM engine: libuv debounce, :kill(), type-through shift, cmp-safe <Tab>/<C-Right>/<C-e>
├── nes/
│   └── init.lua         -- Phase 2 NES engine: edit delta tracker, margin sign + EOL preview, <M-n> jump-and-apply
├── inline_edit.lua      -- Isolated zero-friction Inline Edit (:InlineEdit / <C-i>, cursor float, SSE buffer stream, atomic undojoin)
├── chat/
│   └── init.lua         -- Side-by-side Copilot Chat vertical split beside code (:PiChat / :Pi chat / <leader>aC)
├── agent/
│   ├── init.lua         -- Phase 3 agent setup entrypoint
│   ├── diff.lua         -- Live green/red buffer hunk diff extmarks + :AgentAccept/:AgentReject (ga/gr)
│   ├── mentions.lua     -- @buffer, @selection, @diagnostics, @diff, @file:<path> context expander
│   ├── tools.lua        -- read_file, grep_search (rg), edit_file (SEARCH/REPLACE), run_command + MCP hook
│   └── loop.lua         -- Multi-turn SSE tool-calling loop (OpenAI & Gemini + inline SEARCH/REPLACE fallback)
├── mcp/
│   └── init.lua         -- Phase 4 stdio JSON-RPC 2.0 MCP client bridging external tools into agent/tools.lua
├── terminal.lua         -- persistent native float/right/bottom TUI manager + bracketed-paste send_or_open
├── agents.lua           -- TUI backend detection (gentle-shell, pi, agy) & CLI builder
├── state.lua            -- persisted selection state (stdpath("data")/pi-agent/state.json or $PI_AGENT_STATE_FILE)
├── providers.lua        -- session-cached --list-models picker, thinking picker, 2-step provider presets
├── commands.lua         -- unified :Pi command + :Pi complete + :PiCompleteToggle + legacy :PiAgent* aliases
├── keys.lua             -- configurable keymaps (<leader>ai toggles inline FIM)
└── health.lua           -- :checkhealth pi_agent (nvim >=0.10, curl, rg, FIM config, TUI backends)
tests/smoke.lua          -- 14-check headless suite (incl. loopback HTTP SSE server + curl streaming + :kill() + multiline/word accept)
odd/tasks/copilot-ai-suite.md -- 4-phase ODD roadmap (T1 done, T2 blocked awaiting user confirmation, T3-T4 pending)
```

## Key design decisions

1. **System/colorscheme adaptation first (`theme.preset = "auto"`).** `PiAgent*`
   groups link to `NormalFloat`, `FloatBorder`, `FloatTitle`, `Comment`,
   `CursorLine`, `Special`, and `DiagnosticOk`, adapting automatically to any
   dark or light theme on `ColorScheme`. `"rose"` remains available as an opt-in
   preset.
2. **Zero external UI dependencies.** Neither `snacks.nvim`, `dressing.nvim`, nor
   `pablopunk/pi.nvim` is required for floating terminals, floating menus, or
   visual-selection prompts:
   - `terminal.lua` manages a persistent buffer + `jobstart(..., { term = true })`
     process across toggles (`<leader>at`) and injects new prompts directly into
     a running session via bracketed paste (`\27[200~...\27[201~`).
   - `ui.lua` renders a centered floating selector with right-aligned virtual-text
     hints, active `●` markers, cursor pre-selection, and `1..9` quick keys.
   - `context.lua` captures visual selections natively via `vim.fn.getregion` /
     `'<`/`'>` marks and attaches `@relpath` + LSP diagnostics.
3. **Semantic icons matched to options.** `icons.lua` maps every action, model
   capability (`󰧑` reasoning, `󰋩` vision), provider type, and thinking level
   (`off`..`xhigh`) to a distinct icon, disableable globally via `ui.icons = false`.
4. **Fast cached model catalog.** `<backend> --list-models` can take ~10–15s on
   cold CLI startup; `providers.lua` caches the parsed catalog per binary for the
   session (`0ms` subsequent opens) and exposes an in-menu refresh item.
5. **Clutter-free keymaps & unified `:Pi`.** `:Pi` provides a single command with
   subcommand completion and a no-arg Action Palette while preserving all 9
   `:PiAgent*` commands. `keys.lua` skips `pi.nvim`-only shortcuts when `pi.nvim`
   is not installed.

## Conventions

- Code, comments, docs, commit messages: **English**. Chat with the user: Spanish.
- Every change appends an entry to the Changelog below (date, what, why, files).
- ODD spec tasks/log live in `odd/tasks/pi-agent-plugin.md`; keep its task list in
  sync when adding scope.
- Verify with the headless smoke test:
  `nvim --headless -u NONE -i NONE --cmd "set rtp^=." -c "luafile tests/smoke.lua"`

## Ideas / backlog (for future iterations)

- [x] Theme presets beyond pink (`auto` adaptive default + `rose` preset).
- [x] `keys` per-action overrides and disabling (`keys.mappings`).
- [x] Zero-dependency floating terminal toggle and native visual selection.
- [x] `:checkhealth pi_agent` healthcheck module.
- [ ] `:Pi sessions` — browse past sessions via native floating picker before launching `--session <id>`.
- [ ] Config validation (`vim.validate` warning on unknown user keys).
- [ ] Generate `:help tags` and add a GitHub Actions workflow running `tests/smoke.lua`.

## Changelog

- **2026-12-25 — E21/NotifyBackground Fixes, Quick-Menu Cheatsheet, 10-Language i18n & Multi-Distro Release (v0.6).**
  - Added `lua/pi_agent/i18n.lua` supporting 10 major languages (`en`, `es`, `pt`,
    `zh`, `ja`, `ko`, `fr`, `de`, `it`, `ru`) with automatic OS locale detection
    (`LANG`/`LC_ALL`/`LC_MESSAGES`), persisted live switching (`:Pi lang`,
    `<leader>aL`, `/lang`, Quick Menu).
  - Added localized Keyboard Cheatsheet right inside Quick Menu (`:Pi`, `?`,
    `:Pi keys`, `<leader>a?`).
  - Eliminated `E21: Cannot make changes, 'modifiable' is off` by swallowing
    mutating normal-mode keys on read-only floating windows (`ui/init.lua`),
    redirecting `i`/`a`/`o` from the read-only chat transcript into the composer
    input (`chat/init.lua`), and guarding `modifiable` in `completion` and `nes`.
  - Added automatic `NotifyBackground` RGB fallback in `theme.lua` so
    `transparent.nvim` + `nvim-notify` setups never emit background warnings.
  - Added `LICENSE` (MIT) and multi-distro `README.md` (LazyVim, NvChad,
    AstroNvim, Kickstart/`lazy.nvim`, AI agent adaptability, monthly update note).
  - Verified 20/20 checks passing in `tests/smoke.lua` (`SMOKE OK`).
- **2026-12-25 — Unified "At the Cursor" AI, `pi-(<modelo>)` Chat & UX Pruning (v0.5).**
  Applied user feedback from live Neovim testing plus the "At the Cursor" workflow:
  - **Unified "At the Cursor" (`lua/pi_agent/inline_edit.lua`, `<leader>aa`, `<C-i>`, `:InlineEdit`, `:Pi cursor`)**:
    Invokes AI at the cursor line or visual selection for both questions and code
    changes. Questions (`<<ANSWER>>`) render streamed `virt_lines` directly below
    the cursor line without modifying the file (`vim.bo.modified` stays false;
    `q`/`<Esc>` dismisses). Code additions (`<<INSERT>>` below non-empty Normal
    lines) and replacements (`<<REPLACE>>`) stream directly into the buffer
    unsaved, reversible in one atomic `u` undo step.
  - **Pruned redundant options (`commands.lua`, `keys.lua`, `config.lua`, `api/init.lua`, `providers.lua`, `icons.lua`)**:
    Removed `"Preguntar (archivo)"` (`ask_buffer`, `:Pi ask`, `:PiAgentAsk`),
    Multi-Model Router (`config.models`, `:Pi router`, `<leader>aM`,
    `select_role_model`, `set_role_model`, `resolve_role_provider`), and
    `"Continuar última sesión"` (`continue_last_session`, `:Pi continue`,
    `:PiAgentContinue`, `<leader>aR`). Unified active model/thinking state across
    chat, cursor, FIM, NES, and TUI.
  - **`pi-(<modelo>)` Side Chat & `/` Autocomplete (`lua/pi_agent/chat/init.lua`)**:
    Renamed side chat dynamically to `pi-(<modelo>)` (updates header & winbar live
    on model switch); added `/model`, `/thinking` (plus `/thiking` typo alias),
    `/session` (persisted chat threads in `chat_sessions.json` with new/resume
    picker), and `/clear`, driven by an automatic floating `/` (and `@`)
    autocomplete popup above the composer input.
  - Expanded `tests/smoke.lua` to 19/19 passing checks (`SMOKE OK`).
- **2026-12-24 — Phases 2, 3, and 4 + Side-by-Side Copilot Chat Mode (v0.4).**
  Completed the full 4-phase Copilot-grade AI architecture plus side-by-side
  Copilot Chat panel on branch `feat/copilot-ai-suite`:
  - **Phase 2 (`lua/pi_agent/nes/init.lua`, commit `bf02437`)**: Next Edit
    Suggestions tracking `TextChanged`/`BufWritePost` deltas, rendering target-line
    `sign_text` + EOL preview, and `<M-n>` jump-and-apply with single-step undo.
  - **Phase 3 + Copilot Chat (`lua/pi_agent/chat/init.lua`, `lua/pi_agent/agent/{diff,mentions,tools,loop,init}.lua`, commit `057570f`)**:
    Right-hand vertical split chat panel (`:PiChat` / `:Pi chat` / `<leader>aC`)
    keeping the active code window open on the left; `@buffer`, `@selection`,
    `@diagnostics`, `@diff`, and `@file:path` mentions; native multi-turn SSE
    tool calling (`read_file`, `grep_search` via `rg`, `edit_file` SEARCH/REPLACE,
    `run_command` with `ui.select` destructive-command confirmation); and live
    green/red buffer hunk diffs (`PiAgentDiffAdd` + `PiAgentDiffDelete` virtual
    lines) with `:AgentAccept` / `:AgentReject` and buffer-local `ga` / `gr`.
  - **Phase 4 (`lua/pi_agent/context/rules.lua`, `lua/pi_agent/mcp/init.lua`, `api/init.lua`, `providers.lua`)**:
    Multi-model role routing (`models.{fim,nes,chat}` + live `:Pi router` /
    `<leader>aM` selector), automatic `.nvim-ai.md` / `.cursorrules` / `AGENTS.md`
    project rules injection (`vim.fs.root` + `mtime` cache), and `stdio` JSON-RPC
    2.0 MCP client bridging external tools (`mcp__<server>__<tool>`) into the
    autonomous agent.
  - Verified with 18/18 passing checks in `tests/smoke.lua` (`SMOKE OK`) and
    against the user's live NvChad setup.
- **2026-12-24 — Isolated Zero-Friction Inline Edit (`lua/pi_agent/inline_edit.lua`).**
  Added a self-contained Inline Edit / Inline Prompt module (`:InlineEdit` + `<C-i>`
  in `n` and `v` modes) without modifying any existing modules outside a 1-line
  registration in `lua/pi_agent/init.lua`:
  - Reuses `pi_agent.api.resolve_fim_provider`, `pi_agent.api.sse.stream_request`,
    and `pi_agent.api.adapters.{openai,gemini}.extract_delta` (zero HTTP/SSE
    duplication).
  - Opens a 55x1 rounded `relative = "cursor"` prompt float starting in Insert
    mode (`<CR>` submits, `<Esc>` cancels).
  - Captures visual selection (or current line: generates when blank, edits when
    non-empty) + `filetype` + 35 lines before/after.
  - Streams pure code directly into the buffer, strips markdown fences, groups
    all streamed chunks into a single native `u` undo step (`undolevels` boundary +
    `undojoin`), and highlights modified lines with `PiAgentInlineEditHl`
    (`line_hl_group` extmarks) that auto-clear after 1.5s or on `InsertEnter`.
  - Verified via Check #15 in `tests/smoke.lua` (`SMOKE OK`, 15/15) and in live NvChad.
  Files: `lua/pi_agent/inline_edit.lua`, `lua/pi_agent/init.lua`, `tests/smoke.lua`,
  `README.md`, `doc/pi-agent.txt`, `odd/tasks/copilot-ai-suite.md`, this file.
- **2026-12-24 — Phase 1 MVP: Modular AI architecture & Copilot-style Inline FIM Ghost-Text Completion (v0.3).**
  Reorganized into standard Neovim plugin subpackages (`plugin/pi_agent.lua`,
  `lua/pi_agent/{api,ui,context,completion,agent}/`) and implemented Phase 1 of
  the 4-phase Copilot-grade AI roadmap on branch `feat/copilot-ai-suite`:
  - `lua/pi_agent/api/sse.lua`: non-blocking `vim.system` + `curl -sS -N --no-buffer`
    SSE streamer with stateful TCP chunk line-buffering, CRLF support, `[DONE]`
    handling, `:kill(15)` cancellation, and `curl -K -` stdin auth header delivery
    (keeps API keys out of `ps aux` and off disk).
  - `lua/pi_agent/api/adapters/{openai,gemini}.lua` & `lua/pi_agent/api/init.lua`:
    agnostic provider layer supporting OpenAI-compatible Chat-FIM & native `/completions`
    (OpenRouter, NVIDIA NIM, Groq, DeepSeek, Ollama, custom) and Google Gemini SSE,
    resolving keys asynchronously from `setup()` functions, env vars, `models.json`,
    or `<backend> auth print-api-key` (auto-resolves `google/gemini-2.5-flash-lite`
    or `nvidia` on this machine with zero config).
  - `lua/pi_agent/context/fim.lua`: collects cursor prefix/suffix, `filetype`,
    enclosing `vim.treesitter` function/class signature, nearby diagnostics, and
    recent open-buffer snippets.
  - `lua/pi_agent/ui/ghost.lua` & `lua/pi_agent/completion/init.lua`: renders
    inline `virt_text` + multiline `virt_lines` (`PiAgentGhostText`), debounces via
    `vim.uv.new_timer()`, shifts ghost text at 0ms on type-through prefix matches,
    supports `<Tab>` full accept, `<C-Right>` word-by-word accept, `<M-Right>` line
    accept, `<C-e>` dismiss, and re-chains `<Tab>` on `InsertEnter` so lazy-loaded
    `nvim-cmp` / `blink.cmp` never clobber or conflict with `<Tab>`.
  - Expanded `tests/smoke.lua` to 14 deterministic checks including a real loopback
    Python SSE HTTP server testing `curl` streaming, `:kill()` cancellation,
    multiline + word accept, and `cmp` coexistence (`SMOKE OK` + real NvChad verified).
  - Stopped at Phase 1 completion gate per user instruction; Phase 2 (NES) awaits
    confirmation in `odd/tasks/copilot-ai-suite.md`.
  Files: `plugin/pi_agent.lua`, `lua/pi_agent/{config,icons,theme,init,commands,keys,health}.lua`,
  `lua/pi_agent/api/{init,sse}.lua`, `lua/pi_agent/api/adapters/{openai,gemini}.lua`,
  `lua/pi_agent/context/{init,fim}.lua`, `lua/pi_agent/ui/{init,input,ghost}.lua`,
  `lua/pi_agent/completion/init.lua`, `lua/pi_agent/agent/init.lua`, `tests/smoke.lua`,
  `README.md`, `doc/pi-agent.txt`, `odd/tasks/copilot-ai-suite.md`, this file.
- **2026-12-24 — Minimalist, colorscheme-adaptive UI & zero-dep functional overhaul (v0.2).**
  Redesigned UI and core workflows so the plugin adapts to the active colorscheme,
  uses semantic icons matched to every option, and feels fast and comfortable
  without requiring `snacks.nvim` or `pi.nvim`:
  - Added `lua/pi_agent/icons.lua` (matched icons for actions, model capabilities,
    provider presets, and all 6 thinking levels; respects `ui.icons = false`).
  - Rewrote `lua/pi_agent/theme.lua` with `preset = "auto"` as default (links
    `PiAgent*` highlights to `NormalFloat`, `FloatBorder`, `FloatTitle`, `Comment`,
    `Special`, `DiagnosticOk`) while preserving `preset = "rose"`.
  - Added `lua/pi_agent/ui.lua` providing a built-in minimalist floating selector
    (active `●` markers, right-aligned virtual-text hints/shortcuts, `1-9` quick
    pick, `/` search) and a dismissible floating status card.
  - Upgraded `lua/pi_agent/input.lua` with auto-growing height (3–10 lines),
    `<C-p>`/`<C-n>` prompt history, no noisy `cursorline`, and focus restoration.
  - Replaced `termopen` split fallback in `lua/pi_agent/terminal.lua` with a
    zero-dependency persistent `float`/`right`/`bottom` terminal manager using
    `jobstart(..., { term = true })`, `VimResized` recentering, and live prompt
    injection (`send_or_open` with bracketed paste).
  - Added `lua/pi_agent/context.lua` for native visual-selection capture
    (`vim.fn.getregion` + marks), `@relpath` file attachment, and LSP diagnostics.
  - Upgraded `lua/pi_agent/providers.lua` with session model caching (`0ms`
    subsequent opens + reload option) and 2-step Ollama/LM Studio/OpenRouter
    presets replacing the 6-step nested input chain.
  - Added unified `:Pi` command (Action Palette + Tab completion + visual range
    support) in `lua/pi_agent/commands.lua` while keeping all 9 `:PiAgent*`
    commands; updated `lua/pi_agent/keys.lua` with per-key config and automatic
    omission of dead `pi.nvim` maps when absent; fixed `--provider` without
    `--model` CLI bug in `lua/pi_agent/agents.lua` and list-merging in `config.lua`;
    added `lua/pi_agent/health.lua` (`:checkhealth pi_agent`); isolated state in
    `state.lua` / `tests/smoke.lua` (10/10 checks passing + verified in real NvChad).
  Why: user requested a minimalist design that adapts to system colors, icons
  matching each option, and a functional, comfortable experience.
  Files: `lua/pi_agent/{config,icons,theme,ui,input,context,terminal,agents,state,providers,commands,keys,health,init}.lua`,
  `tests/smoke.lua`, `README.md`, `doc/pi-agent.txt`, `odd/tasks/pi-agent-plugin.md`, this file.
- **2026-12-26 — v0.7 4-Phase Editor UX/UI Polish (Visual Keymaps, Spinner, Typewriter & Ghost Text).**
  Added `lua/pi_agent/ui/spinner.lua` (`pi_agent_spinner` extmark + 90ms timer + strict cleanup),
  `lua/pi_agent/ui/typewriter.lua` (UTF-8-safe 12ms `nvim_buf_set_text` queue, cursor tracking,
  active-line highlight, `<Esc>` instant flush, `:PiAbort` safe abort, single-step `u` undo),
  `lua/pi_agent/completion/ghost_text.lua` (`opts.ghost_text`, `PiGhostText` dim italic, 400ms
  `TextChangedI` debounce, smart `expr = true` `<Tab>`), complete `desc` coverage across all
  `vim.keymap.set`, Visual-mode (`v`/`x`) selection actions preserving `'<`/`'>`, and v3-safe
  `which-key` group registration (`wk.add` primary, `WK_NOTIFS=0`). Verified 24/24 `SMOKE OK`.
- **2026-06-12 — which-key warning: diagnosed, explicit group registration removed.**
  Removed explicit which-key `register`/`add` group header from `keys.lua` so
  which-key auto-discovers `"pi-agent: ..."` descriptions cleanly. Files:
  `lua/pi_agent/keys.lua`, this file.
- **2026-06-12 — Verification status for the keymap fix (da7de5a).**
  Inline verification passed across repo smoke and real user NvChad config.
  Files: this file.
- **2026-06-12 — Test harness in user's nvim + keymap fix.**
  Added `~/.config/nvim/lua/plugins/custom/pi_agent.lua` and fixed single-letter
  keymap suffixes under `<leader>a`. Files: `lua/pi_agent/keys.lua`, this file.
- **2026-06-12 — Initial scaffold and port (v0.1).**
  Initial port of `Gentle-shell.lua` into modular `pi-agent.nvim`.
