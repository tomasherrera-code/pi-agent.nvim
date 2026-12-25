# pi-agent.nvim

Minimalist, colorscheme-adaptive AI coding suite for Neovim. Combines
**Copilot-style inline ghost-text autocompletion (FIM)** over streaming SSE with
persistent floating TUI sessions, buffer and visual-selection prompts, cached
model & thinking pickers, and 2-step local/cloud provider setup.

Zero mandatory plugin dependencies: floating terminals, menus, visual-selection
capture, and status cards work out of the box on stock Neovim >= 0.10 while
adapting automatically to your active colorscheme.

## Highlights

- **Copilot-style Inline FIM Ghost Text (Phase 1)** — Streaming SSE suggestions
  via `curl` + `vim.system` rendered with `nvim_buf_set_extmark` (`virt_text` +
  `virt_lines`), `vim.uv.new_timer()` debouncing, instant `:kill()` cancellation,
  0ms type-through prefix shifting, `<Tab>` full accept (conflict-free with
  `nvim-cmp` / `blink.cmp`), `<C-Right>` word-by-word accept, `<M-Right>` line
  accept, and `<C-e>` dismiss.
- **At the Cursor (`<leader>aa` / `<C-i>` / `:InlineEdit` / `:Pi cursor`)** —
  Invoke the AI directly over your cursor line or visual selection to **ask
  questions OR request code changes**:
  - **Questions**: answers stream directly below the cursor line as virtual
    lines (`virt_lines`) **without modifying the file** (`q` / `<Esc>` closes).
  - **Code additions & edits**: changes stream directly into the buffer
    **unsaved** so you can review them or revert everything in one keystroke
    with **`u`** (`undojoin`).
- **Next Edit Suggestions — NES (Phase 2, `<M-n>`)** — Tracks buffer edits
  (`TextChanged` / `BufWritePost`), predicts follow-up modifications on other
  lines (call sites, imports, types) with a margin sign + EOL preview, and jumps
  + applies atomically on `<M-n>`.
- **Side-by-Side `pi-(<modelo>)` Chat & Autonomous Agent (Phase 3, `<leader>aC` / `:PiChat`)** —
  Vertical split panel beside your code named dynamically after the active model
  (`pi-(gemini-2.5-flash)`, etc.). Type `/` for an **automatic floating
  autocomplete menu** with `/model`, `/thinking` (also `/thiking`), `/session`
  (create or resume persisted chat threads), and `/clear`; type `@` for
  `@buffer`, `@selection`, `@diagnostics`, `@diff`, and `@file:path`. Edits
  render live green/red diff hunks directly in your code buffer (`:AgentAccept`
  / `:AgentReject` or `ga` / `gr`).
- **Project Rules & `stdio` MCP Client (Phase 4)** —
  Auto-loads `.nvim-ai.md` / `.cursorrules` / `AGENTS.md` from the repository
  root and connects external JSON-RPC MCP tool servers over `stdio` (`:Pi mcp`).
- **Adaptive minimalist UI** — Links to `NormalFloat`, `FloatBorder`,
  `FloatTitle`, and `Comment` so windows match any system/editor theme (dark or
  light). Optional `"rose"` preset preserves the original `Gentle-shell.lua`
  palette.
- **Semantic icons** — Every option, capability (`󰧑` reasoning, `󰋩` vision),
  and thinking intensity (`󰤄` `off` → `󱐋` `xhigh`) carries a matched Nerd Font
  icon (`ui.icons = false` disables all icons cleanly).
- **Zero-dep persistent floating TUI** — `<leader>at` toggles a floating (or
  `right` / `bottom` split) terminal using `jobstart({ term = true })`, keeping
  the session alive in the background.
- **Live TUI injection & native visual selection** — Send the current buffer or
  any visual selection (`<leader>aa` / `<leader>av` / `:'<,'>Pi send`) without
  requiring `pi.nvim`; when a TUI session is already running, prompts are
  injected directly into it via bracketed paste.
- **Instant model & action menus** — `:Pi` opens a quick Action Palette; model
  lists are cached in memory after the first fetch (`0ms` re-open) with an
  in-menu reload option.

## Requirements

- Neovim >= 0.10
- At least one agent binary on `$PATH`: `gentle-shell`, `pi`, `agy`, or custom
- Optional: Nerd Font (when `ui.icons = true`)
- Optional: [pablopunk/pi.nvim](https://github.com/pablopunk/pi.nvim) (inline `pi.run` edits)
- Optional: [folke/snacks.nvim](https://github.com/folke/snacks.nvim) (when `terminal.provider = "snacks"`)
- Optional: [folke/which-key.nvim](https://github.com/folke/which-key.nvim) (auto-discovers shortcut labels & icons)

## Install (lazy.nvim)

```lua
{
  dir = "~/Projects/plugin-nvim",
  name = "pi-agent.nvim",
  lazy = false,
  config = function()
    require("pi_agent").setup({})
  end,
}
```

## Configuration

All fields shown with their defaults:

```lua
require("pi_agent").setup({
  agents = {
    binaries = { "gentle-shell", "pi", "agy" },
    backend = nil,         -- force one: "pi", "agy", "/path/to/bin"
    extra_args = {},       -- appended to every TUI command
    models_json = nil,     -- custom models.json path
  },
  completion = {
    enabled = true,
    auto_trigger = true,
    debounce_ms = 180,
    provider = "auto",     -- "auto" | "google" | "nvidia" | "openrouter" | "openai" | "groq" | "ollama"
    model = nil,           -- override provider default model
    max_tokens = 160,
    keymap = {
      accept = "<Tab>",
      accept_word = "<C-Right>",
      accept_line = "<M-Right>",
      dismiss = "<C-e>",
      trigger = "<M-\\>",
      prioritize_ghost = false,
    },
  },
  theme = {
    enabled = true,
    preset = "auto",       -- "auto" (adapts to system/colorscheme) | "rose"
  },
  ui = {
    icons = true,          -- semantic Nerd Font icons per option
    picker = "float",      -- "float" (built-in minimalist menu) | "system" (vim.ui.select)
    border = "rounded",
  },
  context = {
    diagnostics = true,    -- attach buffer/range LSP diagnostics when present
  },
  terminal = {
    provider = "native",   -- "native" | "snacks"
    layout = "float",      -- "float" | "right" | "bottom"
    width = 0.86,
    height = 0.84,
    split_width = 0.42,
    split_height = 0.35,
    border = "rounded",
    reuse_session = true,  -- inject prompts into running TUI session
  },
  keys = {
    enabled = true,
    prefix = "<leader>a",
    show_unavailable = false,
    mappings = {           -- set any key to false to disable it
      menu = "<Space>",
      ask = "a",
      send_tui = "v",
      toggle = "t",
      resume = "r",
      continue = "R",
      models = "m",
      providers = "p",
      thinking = "h",
      status = "S",
      cancel = "c",        -- registered only when pi.nvim is installed
      session = "s",       -- registered only when pi.nvim is installed
      log = "l",           -- registered only when pi.nvim is installed
    },
  },
  pi_nvim = {
    enabled = true,
    opts = {
      thinking = "off",
      skills = true,
      extensions = true,
      session = true,
      context = { diagnostics = { enabled = true } },
    },
  },
})
```

## Commands

Unified `:Pi` command (with `<Tab>` completion and visual range support):

| Command | Action |
| --- | --- |
| `:Pi` | Open the quick Action Palette |
| `:Pi chat [open\|close\|reset\|prompt]` | Toggle side-by-side `pi-(<modelo>)` chat beside your code (`:PiChat`, `<leader>aC`) |
| `:Pi cursor [prompt]` / `:InlineEdit [prompt]` | **At the Cursor**: virtual answer below line or unsaved buffer edit (`u` to undo) |
| `:AgentAccept [all]` / `:AgentReject [all]` | Accept or reject visual green/red diff hunks (`ga` / `gr` in buffer) |
| `:Pi nes [toggle\|trigger\|apply\|dismiss]` | Next Edit Suggestions (`<M-n>` jump & apply) |
| `:Pi mcp` | Show connected `stdio` MCP servers and tool counts |
| `:Pi toggle` | Show / hide the persistent agent TUI |
| `:'<,'>Pi [send] [prompt]` | Send visual selection + prompt to TUI |
| `:Pi models [refresh]` | Pick active unified model (cached; `refresh` reloads) |
| `:Pi thinking [level]` | Pick or set thinking level (`off`..`xhigh`) |
| `:Pi providers` | OAuth/API-key login, 2-step Ollama/LM Studio preset, or edit `models.json` |
| `:Pi resume` | Resume a TUI session |
| `:Pi status` | Show floating status card |
| `:Pi reset` | Restart the persistent TUI process |
| `:checkhealth pi_agent` | Run native Neovim diagnostics |

Legacy commands (`:PiAgent`, `:PiAgentToggle`, `:PiAgentModels`,
`:PiAgentThinking`, `:PiAgentProviders`, `:PiAgentResume`, `:PiAgentStatus`)
remain available as aliases.

## Keymaps (default prefix `<leader>a`)

| Key | Mode | Action |
| --- | --- | --- |
| `<Space>` | n | `󰍜` Quick Action Palette |
| `C` | n / x | `󰭹` Toggle `pi-(<modelo>)` side chat (`/model`, `/thinking`, `/session`) |
| `a` | n / x | `󰏫` **At the Cursor**: ask question (virtual answer) or edit/insert code (`u` undo) |
| `<C-i>` | n / v | `󰏫` **At the Cursor** shortcut (`inline_edit.keymap`) |
| `t` | n / t | `󰚩` Toggle agent terminal |
| `i` | n | `󱜙` Toggle inline FIM ghost-text completion |
| `<M-n>` | n / i | `󰁔` Jump & apply Next Edit Suggestion (NES) |
| `v` | x | `` Send selection to TUI |
| `m` | n | `󰘦` Change unified active model |
| `h` | n | `󰧑` Thinking level |
| `p` | n | `󰌆` Providers & local models |
| `r` | n | `󰦛` Resume session |
| `S` | n | `󰓙` Agent status card |
| `c` / `s` / `l` | n | Cancel / toggle session / log *(registered only when `pi.nvim` is installed)* |

## Development

```sh
nvim --headless -u NONE -i NONE --cmd "set rtp^=." -c "luafile tests/smoke.lua"
```

Project context lives in `CONTEXT.md`; the ODD specification lives in
`odd/tasks/pi-agent-plugin.md`.
