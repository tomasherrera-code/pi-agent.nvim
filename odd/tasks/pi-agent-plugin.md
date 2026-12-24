# pi-agent.nvim — complete agent plugin for Neovim

Standalone Neovim plugin for interacting with pi/gentle-shell agents (TUI, inline, selection),
adapting to whatever agent backends are installed. Reference: `Gentle-shell.lua` (lazy.nvim spec).

## Specs

- **S1** — "quiero hacer un plugin para nvim, que tenga funciones de uso de agente dependiendo que tienes instalado en tu pi o gentle-shell (o otra custom que vea)"
  → Plugin detects installed agent backends (`gentle-shell`, `pi`, `agy`, custom binaries via config) and adapts its features.
- **S2** — "quiero que tomes de referencia el archivo lua que esta ahi"
  → `Gentle-shell.lua` is the behavioral reference: pink theme, floating terminal, pink input, model/thinking/provider management, keymaps.
- **S3** — "quiero que cualquier cambio que hagas o cosas que hagas, lo agregues en un archivo markdown, asi otro modelo tiene contexto sobre este proyecto y que lo pueda ir dando varias mejoras hasta llegar al objetivo"
  → `CONTEXT.md` at repo root is the living project-context document; every change appends a changelog entry.
- **S4** — "el objetivo es que sea un plugin completo para el uso de agente con pi dentro de nvim, teniendo varias opciones"
  → Complete plugin: setup/config, TUI toggle, resume/continue sessions, ask buffer, send selection (inline + TUI), model picker, thinking level, provider management (auth login, custom models.json, edit), cancel/session/log, user commands, keymaps, which-key group, help doc.
- **S5** — "quiero que el diseño sea minimalista, que se adapte al color del sistema y que tenga iconos las cuales coincidan con sus opciones, y quiero que sea funcional y comodo."
  → Adaptive theme (`theme.preset = "auto"` linking to `NormalFloat`/`FloatBorder`/`FloatTitle`/`Comment`), semantic icons matched to every option/capability/thinking level (`icons.lua`), minimalist built-in floating menu & status card (`ui.lua`), zero-dependency persistent floating terminal with real toggle & live prompt injection (`terminal.lua`), native visual-selection & diagnostics context without requiring `pi.nvim` (`context.lua`), session-cached model picker + 2-step provider presets (`providers.lua`), unified `:Pi` command + Action Palette, clutter-free configurable keymaps, and `:checkhealth pi_agent`.

## Tasks

- **T1** (S1, S2) — Scaffold: git repo, `lua/pi_agent/` structure, feature doc. — commit: c224102
- **T2** (S1) — `config.lua` + `agents.lua` + `state.lua`: backend detection, active backend resolution, CLI arg building, persisted provider/model/thinking state. — commit: c224102
- **T3** (S2) — `theme.lua`, `input.lua`, `terminal.lua`: port pink theme, floating prompt input, terminal opener (snacks + fallback). — commit: c224102
- **T4** (S1, S4) — `providers.lua`, `commands.lua`, `keys.lua`, `init.lua`: model list/select, thinking select, provider management, user commands, keymaps, which-key spec, setup entry. — commit: c224102
- **T5** (S3, S4) — `CONTEXT.md`, `README.md`, `doc/pi-agent.txt`. — commit: c224102
- **T6** (S4) — Headless smoke test (`tests/smoke.lua`): plugin loads, setup runs, commands and keymaps registered. — commit: c224102 (verified: SMOKE OK, exit 0)
- **T7** (S5) — Minimalist adaptive UI & zero-dep functional overhaul (`icons.lua`, `theme.lua`, `ui.lua`, `input.lua`, `context.lua`, `terminal.lua`, `providers.lua`, `commands.lua`, `keys.lua`, `health.lua`, expanded `tests/smoke.lua`). — verified: SMOKE OK + real NvChad `:checkhealth pi_agent` OK

## Log

- **L1** (original request, verbatim): "holaa, quiero hacer un plugin para nvim, que tenga funciones de uso de agente dependiendo que tienes instalado en tu pi o gentle-shell (o otra custom que vea), quiero que tomes de referencia el archivo lua que esta ahi. quiero que cualquier cambio que hagas o cosas que hagas, lo agregues en un archivo markdown , asi otro modelo tiene contexto sobre este proyecto y que lo pueda ir dando varias mejoras hasta llegar al objetivo que es que sea un plugin completo para el uso de agente con pi dentro de nvim, teniendo varias opciones."
- Environment probe: nvim v0.13.0; binaries present: `gentle-shell`, `pi`, `agy` (all in `~/.local/bin` or `/usr/bin`). `pablopunk/pi.nvim` NOT installed in this environment → inline features must degrade gracefully.
- **L2** (user, verbatim): "agrega un plugin lua a mi nvim para poder testear el plugin que hicimos" → added `~/.config/nvim/lua/plugins/custom/pi_agent.lua` (NvChad/lazy spec, dir → this repo). Verification in the real config exposed a keymap bug (suffixes doubled the prefix's trailing `a`: `<leader>aaa` instead of `<leader>aa`); fixed in `keys.lua`, plus which-key v3 group-spec cleanup. S4 still holds; T4 amended. See CONTEXT.md changelog.
- **L3** (user, verbatim): "fijate el plugin que estoy creando, fijate que mejora le podes hacer y si podes hacer que todo sea mas moderno y minimalismo." + "quiero que el diseño sea minimalista, que se adapte al color del sistema y que tenga iconos las cuales coincidan con sus opciones, y quiero que sea funcional y comodo." → added S5 and T7; implemented adaptive theme, semantic icons, floating picker/card, native persistent floating terminal + live prompt injection, native visual selection, cached model list, 2-step provider presets, unified `:Pi` command + Action Palette, and `:checkhealth pi_agent`.