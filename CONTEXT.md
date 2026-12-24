# CONTEXT — pi-agent.nvim

Living project-context document. **Any model working on this repo must read this
file first and append to the Changelog after every change.** The goal: a complete
Neovim plugin for using pi/gentle-shell agents inside Neovim, with many options,
built iteratively.

## Goal

A complete Neovim plugin for agent usage with pi inside Neovim: TUI sessions,
inline requests, selection-to-agent, model/thinking/provider management —
adapting to whatever agent backends are installed.

## Current state (2026-06-12)

Working v0.1: full plugin scaffold ported from the `Gentle-shell.lua` reference
spec, plus backend auto-detection, persisted state, user commands, keymaps,
which-key integration, help doc, and a passing headless smoke test.

## Architecture

```
lua/pi_agent/
├── init.lua       -- M.setup(opts): config → theme → commands → keys → optional pi.nvim setup
├── config.lua     -- defaults + deep-merge setup(); single source of user options
├── agents.lua     -- backend detection (exepath probe / forced backend), CLI argv building,
│                    selection delegation (pi.nvim config when installed, else state.lua)
├── state.lua      -- provider/model/thinking persistence in stdpath("data")/pi-agent/state.json
├── theme.lua      -- pink palette + highlights (PiAgent* groups), ColorScheme/BufWinEnter autocommands
├── input.lua      -- floating prompt input (M.prompt(opts, on_submit)), ported from reference
├── terminal.lua   -- M.open(cmd, title, toggle): snacks.terminal float, else botright split + termopen
├── providers.lua  -- model list/parse/select (--list-models), thinking select, provider management
│                    (auth login, custom provider wizard, models.json editor)
├── commands.lua   -- ask_buffer / send_selection / TUI actions / status + :PiAgent* user commands
└── keys.lua       -- keymaps under configurable prefix + which-key group registration
tests/smoke.lua    -- headless load test: setup, commands, keymaps, agents.cmd(), state round-trip
~/.config/nvim/lua/plugins/custom/pi_agent.lua -- TEST HARNESS: lazy spec pointing at this repo
                                                  (dir = ~/Projects/plugin-nvim, lazy = false)
odd/tasks/pi-agent-plugin.md -- ODD specification (specs S1–S4, tasks, log)
Gentle-shell.lua   -- ORIGINAL REFERENCE (lazy.nvim spec, pink theme); do not modify, port from it
```

## Key design decisions

1. **Backend detection, not hardcoding.** `agents.detect()` probes
   `config.agents.binaries` (default: gentle-shell, pi, agy) via `vim.fn.exepath`;
   `agents.backend` config forces a specific one (name or path). This satisfies the
   "depending on what you have installed" requirement.
2. **pi.nvim is optional.** Inline features (`pi.run`, cancel, session toggle, log)
   require `pablopunk/pi.nvim`; when absent, `ask_buffer` falls back to sending
   through the TUI backend, and other actions notify instead of erroring. Setup
   configures pi.nvim (binary forced to the active backend) only when installed.
3. **State delegation.** provider/model/thinking selections live in pi.nvim's
   config when it is installed, otherwise in `stdpath("data")/pi-agent/state.json`.
4. **Reference fidelity.** theme/input/terminal/providers logic is ported nearly
   verbatim from `Gentle-shell.lua` (highlight groups renamed `GentleShell*` →
   `PiAgent*`, notify prefix → `pi-agent:`). One intentional deviation: `--thinking`
   is omitted from the CLI argv when the level is `off` (the reference always passed
   it when non-empty).
5. **Which-key integration is best-effort.** `keys.lua` tries `which-key.register()`
   then `which-key.add()`; failure is silent (plugin works without it).

## Conventions

- Code, comments, docs, commit messages: **English**. Chat with the user: Spanish.
- Every change appends an entry to the Changelog below (date, what, why, files).
- ODD spec tasks/log live in `odd/tasks/pi-agent-plugin.md`; keep its task list in
  sync when adding scope.
- Verify with the headless smoke test before committing:
  `nvim --headless -u NONE -i NONE --cmd "set rtp^=." -c "luafile tests/smoke.lua"`
- Environment facts: nvim v0.13.0; `gentle-shell`, `pi`, `agy` installed in this
  machine's PATH; snacks/pi.nvim/which-key NOT installed here (graceful paths untested
  against real snacks/pi.nvim yet).

## Ideas / backlog (for future iterations)

- [ ] Test against real snacks.nvim terminal (float toggle behavior) and real pi.nvim inline flow.
- [ ] `:PiAgentSessions` — browse past sessions (`--resume` picker) via vim.ui.select.
- [ ] Config validation (warn on unknown option keys).
- [ ] Theme presets beyond pink (palette table → config option).
- [ ] Optional nvim-notify / fancy notification integration.
- [ ] `keys` per-action overrides (currently only prefix is configurable).
- [ ] Generate `:help tags` and add a CI workflow running the smoke test.

## Changelog

- **2026-06-12 — which-key warning: diagnosed, explicit group registration removed.**
  User saw "There were issues reported with your which-key mappings" in their
  interactive NvChad session (which-key v3.17.0). Could NOT reproduce in any
  headless environment: `:checkhealth which-key` on the real config reports
  "No issues reported" (only informational mini.icons warning); no warning with
  or without pi-agent; minimal repro of both the current and the pre-fix spec
  forms registers clean (no `wk.mappings.notifs`); UIEnter/VeryLazy interactive
  simulation also clean. Removed the explicit which-key `register`/`add` group
  header from keys.lua (purely cosmetic — maps carry "pi-agent: ..." descs that
  which-key auto-discovers) so pi-agent cannot be the source. Re-verified:
  SMOKE OK; real config 9/9 commands, n-mode aa/at/aS + v-mode aa/av present,
  old aaa/aat gone. OPEN ITEM: if the warning persists after a full nvim
  restart, it is NOT pi-agent — obtain the culprit via
  `:lua print(vim.inspect(require('which-key.mappings').notifs))` or the
  "Checking for issues with your mappings" section of `:checkhealth which-key`.
  Files: lua/pi_agent/keys.lua, this file.
- **2026-06-12 — Verification status for the keymap fix (da7de5a).**
  Independent verifier (gentle-ai-verify) UNAVAILABLE: its configured model
  `models/gemini-4-argon` returns provider 404 ("no longer available to new
  users"); per rules it was not retried. Inline evidence instead (all pass):
  repo smoke SMOKE OK exit 0; real-config probe: 9/9 :PiAgent* commands,
  n-mode " aa"/" at"/" aS" present, old " aaa"/" aat" gone, v-mode " aa"/" av"
  present; README/help tables match; which-key startup warning gone.
  Classification corrected on rubric review: item 3 does not apply (keymaps are
  new code from this session with no external consumer; the rubric excludes
  requested changes and additions; docs already described the new behavior) →
  Risk: none, for which inline verification is the applicable standard. Fix the
  gentle-ai subagent model config (gemini-4-argon → an available model) before
  relying on independent verification again. Files: this file.
- **2026-06-12 — Test harness in user's nvim + keymap fix.**
  Added `~/.config/nvim/lua/plugins/custom/pi_agent.lua` (NvChad + lazy.nvim config,
  `dir` points at this repo, eager load) so the plugin can be tested interactively.
  Verified in the real config: 9 commands + 11 normal-mode keymaps registered.
  Found and fixed a real bug: prefix default is `<leader>a` and keys.lua appended
  two-letter suffixes, producing `<leader>aaa`/`<leader>aat` instead of the documented
  `<leader>aa`/`<leader>at`. Suffixes are now single letters (code matches README/help).
  Also simplified which-key group registration (removed v2-style `mode` field and opts
  table) which was causing "issues reported with your which-key mappings" warnings under
  NvChad's which-key v3. Repo smoke test re-run: SMOKE OK. Debugging note: Lua patterns
  use `-` as a lazy quantifier, so `desc:match('^pi-agent:')` silently fails to match the
  literal string; use `pi%-agent` or `string.find(desc, 'pi-agent:', true)` in tests.
  Why: user asked to install the plugin into their nvim for testing; verification exposed
  the keymap/documentation mismatch. Files: lua/pi_agent/keys.lua, this file.
- **2026-06-12 — Initial scaffold and port (v0.1).**
  Created git repo; ported `Gentle-shell.lua` reference into a standalone plugin:
  `lua/pi_agent/{init,config,agents,state,theme,input,terminal,providers,commands,keys}.lua`;
  added `tests/smoke.lua` (passing: SMOKE OK, exit 0), `README.md`, `doc/pi-agent.txt`,
  `.gitignore`, ODD feature doc `odd/tasks/pi-agent-plugin.md`, and this CONTEXT.md.
  New: backend auto-detection (gentle-shell/pi/agy/custom), persisted state fallback
  when pi.nvim is absent, 9 `:PiAgent*` commands, 13 keymaps under `<leader>a`.
  Why: user requested a complete agent plugin with a Markdown context document for
  cross-model continuity. Files: all (see Architecture).