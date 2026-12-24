# pi-agent.nvim — Copilot-grade AI Suite (FIM, NES, Autonomous Agent, Multi-Model & MCP)
Branch: `feat/copilot-ai-suite` | Delivery strategy: `ask-on-risk` | Forecast: ~900 lines across 4 user-gated phases (Slice 1 = T1 Phase 1 MVP)
Runner: `nvim --headless -u NONE -i NONE --cmd "set rtp^=." -c "luafile tests/smoke.lua"`

## Specs

- **S1** — Stack & Neovim Architecture:
  - "quiero que tenga un autocompletado como la que tiene copilot"
  - "Lua idiomático usando las APIs nativas modernas de Neovim (`vim.uv` / libuv, `vim.system` para procesos asíncronos/HTTP con `curl` y streaming SSE, `vim.api.nvim_buf_set_extmark` para UI virtual, `vim.treesitter` para contexto sintáctico y `vim.diagnostic` para errores)."
  - "Minimizar dependencias externas (opcionalmente `nui.nvim` o `plenary.nvim` solo si aportan valor real, priorizando ventanas flotantes y splits nativos bien estilizados con *highlights* propios)."
  - "Proveedores de LLM: Arquitectura agnóstica mediante adaptadores (compatible con endpoints estilo OpenAI, OpenRouter, Ollama local o APIs gratuitas) leyendo claves desde variables de entorno o funciones en `setup()`."
  - Check: `plugin/pi_agent.lua` and modular `lua/pi_agent/{api,ui,context,completion,agent}/` load on Neovim >= 0.10 without external plugins; SSE line parser reassembles split TCP chunks without blocking the UI thread.
- **S2** — Fase 1 - Autocompletado Inline (FIM - Fill-In-the-Middle) con Virtual Text:
  - "Renderizado de sugerencias fantasma (*ghost text*) usando `nvim_buf_set_extmark` (`virt_text` para la línea actual y `virt_lines` para bloques multilínea)."
  - "*Debouncing* con `vim.uv.new_timer()` en `InsertCharPre` / `CursorMovedI` y cancelación inmediata de peticiones `curl` activas mediante `vim.system` (`:kill()`) cuando el usuario sigue escribiendo."
  - "Atajos ergonómicos: aceptar todo (`<Tab>` o configurable), aceptar palabra por palabra (`<C-Right>`), o descartar (`<Esc>` / `<C-e>`)."
  - "Contexto ligero: prefijo/sufijo alrededor del cursor, tipo de archivo (`filetype`) y fragmentos de buffers abiertos recientes."
  - Check: End-to-end headless test against a local loopback SSE server asserts debounce, `:kill()` cancellation on new input, streaming `virt_text` + `virt_lines` extmarks, full `<Tab>` accept (with `nvim-cmp` / `pumvisible` fallback safety), `<C-Right>` word accept, `<C-e>` / `InsertLeave` dismiss, and recent-buffer + Treesitter FIM context assembly.
- **S3** — Fase 2 - Next Edit Suggestions (NES):
  - "Detección de ediciones recientes (`TextChanged` / `BufWritePost`) para predecir la siguiente modificación lógica en otra línea del mismo buffer (ej. añadir un `import`, actualizar tipos o ajustar una llamada a función)."
  - "Mostrar un indicador visual en el margen (`sign_text` o `virt_text` en la línea destino) con vista previa del cambio propuesto y un atajo dedicado (ej. `<M-n>`) para saltar a esa línea y aplicar el cambio al instante."
- **S4** — Fase 3 - Modo Agente Autónomo y UI Moderna:
  - "Interfaz limpia en ventana lateral o flotante con soporte para menciones de contexto (`@buffer`, `@file`, `@diff`, `@diagnostics`, `@selection`)."
  - "Bucle de agente (*Agent Loop*) con *tool calling* nativo: `read_file` y `grep_search` (usando `rg` vía `vim.system`). `edit_file` mediante bloques `SEARCH/REPLACE` estrictos. `run_command` ejecutando en terminal integrada o en segundo plano con ventana de confirmación (`vim.ui.select`) antes de correr comandos destructivos."
  - "Visualización de cambios en tiempo real: Al modificar un archivo, mostrar el diff directamente en el buffer con *highlights* verdes/rojos (o efecto visual progresivo) y permitir aceptar (`:AgentAccept`) o rechazar (`:AgentReject`) cada bloque (*hunk*) o todo el archivo."
- **S5** — Fase 4 - Arquitectura Multi-Modelo, Reglas y MCP:
  - "Enrutamiento de modelos en `setup()` (ej. modelo ultrarrápido para FIM/NES y modelo de razonamiento para el Agente) + selector rápido en vivo con `vim.ui.select`."
  - "Lectura automática de instrucciones del proyecto (ej. `.nvim-ai.md` o `.cursorrules` / `AGENTS.md` en la raíz del proyecto detectada por `.git`)."
  - "Cliente ligero de MCP (Model Context Protocol) sobre `stdio` usando `vim.system` y JSON-RPC para conectar herramientas externas al agente."
- **S6** — Execution Order & Explicit Phase 1 Gate:
  - "No escribas todo el código de golpe. Procede en este orden exacto: 1. Estructura del Plugin (`lua/<nombre_plugin>/`)... 2. Decisiones de Arquitectura en Neovim... 3. Implementación de la Fase 1 (MVP): Entrega el código completo, modular y listo para probar de la estructura base + autocompletado inline con streaming y cancelación, junto con el snippet de configuración para `lazy.nvim`."
  - "Detente al terminar la Fase 1 y espera mi confirmación antes de pasar a la Fase 2."

## Tasks

- **T1** (S1, S2, S6) — Phase 1 MVP: Modular tree (`plugin/`, `api/`, `ui/`, `context/`, `completion/`, `agent/`), SSE `curl` streaming + `:kill()` cancellation, agnostic adapters (OpenAI-compatible + Gemini + `pi auth` / env / function keys), FIM context (prefix/suffix + Treesitter + recent buffers), ghost-text extmarks (`virt_text` + `virt_lines`), cmp-safe `<Tab>` / `<C-Right>` / `<C-e>` keymaps, and loopback SSE integration tests. — route: inline (worker `gentle-ai-worker` 404 unavailable) | status: done | commit: e19c54b (Slice 1 boundary; RED -> GREEN 14/14 checks `SMOKE OK`)
- **T2** (S1, S3, S6) — Phase 2: Next Edit Suggestions (NES) edit tracker, target-line sign/virtual preview, and `<M-n>` jump-and-apply. — route: inline | status: blocked (waiting for explicit user confirmation of Phase 1 per S6)
- **T3** (S1, S4, S6) — Phase 3: Native Autonomous Agent Loop (`@` mentions, `read_file`/`grep_search`/`edit_file` SEARCH-REPLACE/`run_command` tools, live green/red buffer hunk diffs + `:AgentAccept`/`:AgentReject`). — route: inline | status: pending
- **T4** (S1, S5, S6) — Phase 4: Fast/Reasoning multi-model routing, project rules loader (`.nvim-ai.md`/`.cursorrules`/`AGENTS.md`), and `stdio` JSON-RPC MCP client. — route: inline | status: pending

## Log

- **L1** (2026-12-24, original request verbatim): "quiero que tenga un autocompletado como la que tiene copilot, y tambien ten todo esto en cuenta: Actúa como un Arquitecto de Software Senior especializado en desarrollo de plugins modernos para Neovim (Lua 5.1 / LuaJIT, Neovim API 0.10+), protocolos LSP, MCP (Model Context Protocol) y agentes de IA autónomos. ### Objetivo Quiero construir desde cero un plugin moderno para Neovim (compatible con `lazy.nvim`) que replique y supere las funcionalidades avanzadas de GitHub Copilot: autocompletado predictivo inline, Next Edit Suggestions (NES), modo agente multi-archivo con diffs visuales en tiempo real, soporte multi-modelo y extensibilidad. [...] Detente al terminar la Fase 1 y espera mi confirmación antes de pasar a la Fase 2."
- **L2** (2026-12-24, environment discovery): User's NvChad has `nvim-cmp`, `cmp_luasnip`, `nvim-treesitter`, `curl` (8.x), and `rg`; no LLM env vars exported in shell, `ollama` not installed, but `gentle-shell auth` reports `google` (`ready`, e.g. `gemini-2.5-flash-lite`) and `nvidia` (`ready`, e.g. `minimaxai/minimax-m3.1-flash`). Adapter layer will support explicit `setup()` functions/keys, standard env vars, OpenAI-compatible/Ollama/OpenRouter endpoints, Gemini SSE, and async session-cached `pi/gentle-shell auth print-api-key` fallback so FIM works out of the box.
- **L3** (2026-12-24, T1 completion & Slice 1 boundary): `gentle-ai-worker` returned 404 (`models/gemini-4-argon` unavailable), executed T1 inline with RED -> GREEN `tests/smoke.lua` (14/14 passing, including real `curl -K -` against local Python loopback SSE server, `:kill()` cancellation, multiline + word-by-word accept, and `InsertEnter` re-chaining after lazy `nvim-cmp` load). Verified in user's live NvChad (`CMP_LOADED=true TAB_OWNER=pi-agent: Accept inline completion`, `AUTO_FIM_PROVIDER=google/gemini-2.5-flash-lite`). Commit `e19c54b` marks Slice 1 boundary (exceeds ~400-line planning heuristic because it bundles the uncommitted v0.2 UI overhaul + modular subpackage migration + Phase 1 FIM engine + 400-line E2E test suite; `delivery_strategy=ask-on-risk` deferred until publish). Stopped after Phase 1 per S6 awaiting user confirmation for T2 (Phase 2: NES).
