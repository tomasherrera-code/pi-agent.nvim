# pi-agent.nvim

> Minimalist, colorscheme-adaptive AI coding suite for **Neovim 0.10+** — combining **Copilot-style Inline Ghost Text (FIM)**, **At-the-Cursor Q&A & Live Streaming Edits**, **Next Edit Suggestions (NES)**, **Side-by-Side `pi-(model)` Chat with Live Buffer Diff Hunks**, **Persistent Agent TUI**, **MCP (`stdio`)**, and **10-Language Auto-Detected i18n** with zero mandatory plugin dependencies.

---

## ✨ Key Features

- **󱜙 Inline Ghost-Text Completion (FIM)** — Streaming Server-Sent Events (`curl` + `vim.system`) rendered via `nvim_buf_set_extmark` (`virt_text` + `virt_lines`), `vim.uv` debouncing, instant `:kill()` cancellation, `0ms` type-through shifting, full `<Tab>` accept (lazy-load safe with `nvim-cmp` and `blink.cmp`), `<C-Right>` word-by-word accept, `<M-Right>` line accept, and `<C-e>` dismiss.
- **󰏫 Unified "At the Cursor" AI (`<leader>aa` / `<C-i>`)** — Invoke the AI directly where your cursor sits:
  - **Ask a question**: the answer streams as clean virtual lines **directly below your cursor line without modifying the file** (`q` or `<Esc>` dismisses).
  - **Request new code or edits**: streams pure code **directly into your buffer unsaved**, grouped into a single native **`u` (Undo)** step (`undojoin`) so you can review or revert instantly.
- **󰁔 Next Edit Suggestions — NES (`<M-n>`)** — Tracks recent buffer edits (`TextChanged` / `BufWritePost`), predicts the next logical change elsewhere in the file (imports, call sites, types) with a subtle margin sign + preview, and jumps & applies atomically on `<M-n>`.
- **󰭹 Side-by-Side `pi-(model)` Chat & Autonomous Agent (`<leader>aC` / `:PiChat`)** — Vertical split beside your open code dynamically titled after your active model (`pi-(gemini-2.5-flash)`, `pi-(kimi-k3.1-pro)`, etc.):
  - **Automatic `/` floating autocomplete**: type `/` to pick `/model`, `/thinking`, `/session` (create or resume persisted chat threads), `/lang`, or `/clear`.
  - **Automatic `@` context mentions**: `@buffer`, `@selection`, `@diagnostics`, `@diff`, and `@file:path`.
  - **Autonomous Tool Loop & Live Green/Red Diff Hunks**: `read_file`, `grep_search` (`rg`), `edit_file` (`SEARCH/REPLACE`), and `run_command` (with confirmation prompt for destructive commands). File edits render **live green/red diff hunks directly inside your code buffer** — accept or reject per hunk with `ga` / `gr` or `:AgentAccept` / `:AgentReject`.
- **󰌌 Built-in Keyboard Cheatsheet & 󰗊 10-Language Auto-Detection** — Open `<leader>a<Space>` (`:Pi`) and press `?` to inspect all shortcuts at a glance. Automatically detects your OS language (`LANG` / `LC_ALL`) across **English, Español, Português, 简体中文, 日本語, 한국어, Français, Deutsch, Italiano, and Русский**, with live switching via `:Pi lang` or `/lang`.

---

## 🚀 Why `pi-agent.nvim` Stands Out

1. **True Zero-Dependency Native UI** — Built exclusively on modern Neovim 0.10+ primitives (`vim.uv`, `vim.system`, `vim.treesitter`, `vim.diagnostic`, `nvim_open_win`, `nvim_buf_set_extmark`). No `plenary.nvim`, `nui.nvim`, `dressing.nvim`, or `snacks.nvim` required.
2. **System & Colorscheme Adaptive** — Inherits `NormalFloat`, `FloatBorder`, `FloatTitle`, `Comment`, `DiffAdd`, and `DiffDelete` automatically (dark, light, or transparent themes like `transparent.nvim` + `nvim-notify`). Includes an optional `"rose"` preset.
3. **Non-Blocking & Credential-Safe** — All network & CLI calls stream asynchronously; API headers are piped to `curl -K -` over `stdin` so secrets **never** leak into `/proc/<pid>/cmdline` (`ps aux`) or temporary files.
4. **Zero Keymap Clashes** — Automatically re-chains `<Tab>` after `InsertEnter` so lazy-loaded `nvim-cmp` and `blink.cmp` popups keep priority whenever open.

---

## 🤖 AI Agent & Provider Adaptability

`pi-agent.nvim` adapts dynamically to whatever AI tools and credentials exist on your machine:

- **Agent CLI Auto-Discovery**: Probes `gentle-shell`, `pi`, `agy`, or any custom agent binary on `$PATH` for persistent floating TUI sessions (`<leader>at`), while delegating inline features to `pablopunk/pi.nvim` when installed.
- **Multi-Provider HTTP/SSE Adapters**: Works out of the box with **Google Gemini**, **OpenAI**, **NVIDIA NIM**, **OpenRouter**, **Groq**, **DeepSeek**, **Ollama** (`localhost:11434`), **LM Studio** (`localhost:1234`), and any custom OpenAI-compatible proxy — reading keys from `setup()` functions, environment variables, `models.json`, or `pi` / `gentle-shell auth`.
- **Project Rules & MCP (`stdio`)**: Automatically loads `.nvim-ai.md`, `.cursorrules`, and `AGENTS.md` from your Git root and connects external **Model Context Protocol (MCP)** JSON-RPC 2.0 servers over `stdio` (`:Pi mcp`).

---

## 📦 Installation (LazyVim, NvChad, AstroNvim & `lazy.nvim`)

### Requirements
- **Neovim >= 0.10** (`0.10`, `0.11`, `0.12`, or `0.13+`)
- `curl` on `$PATH` (for SSE streaming) and `rg` (ripgrep, optional for agent `grep_search`)
- At least one LLM API key (env var, Ollama/LM Studio local server, or `pi` / `gentle-shell` binary)

### 1. LazyVim
Create `~/.config/nvim/lua/plugins/pi-agent.lua`:

```lua
return {
  "tomasherrera-code/pi-agent.nvim",
  event = "VeryLazy",
  opts = {
    -- Adapts automatically to your LazyVim colorscheme and OS language!
  },
}
```

### 2. NvChad
Create `~/.config/nvim/lua/plugins/custom/pi_agent.lua` (or add inside `lua/plugins/init.lua`):

```lua
return {
  "tomasherrera-code/pi-agent.nvim",
  lazy = false,
  opts = {},
}
```

### 3. AstroNvim (v4+)
Create `~/.config/nvim/lua/plugins/pi_agent.lua`:

```lua
---@type LazySpec
return {
  "tomasherrera-code/pi-agent.nvim",
  event = "User AstroFile",
  opts = {},
}
```

### 4. Kickstart.nvim / Standard `lazy.nvim`
Add to your `require("lazy").setup({ ... })` plugin list:

```lua
{
  "tomasherrera-code/pi-agent.nvim",
  lazy = false,
  config = function()
    require("pi_agent").setup({})
  end,
}
```

Run `:checkhealth pi_agent` after installing to verify your environment and active providers.

---

## ⌨️ Keyboard Cheatsheet & Commands

Press **`<leader>a<Space>`** (or run **`:Pi`**) to open the **Quick Menu**, then press **`?`** anytime to view the live localized **Keyboard Cheatsheet**.

| Shortcut | Mode | Action |
| --- | --- | --- |
| `<leader>a<Space>` / `:Pi` | `n` | `󰍜` Open Quick Menu (includes Cheatsheet & Language Switcher) |
| `<leader>aC` / `:PiChat` | `n`, `x` | `󰭹` Toggle **`pi-(model)`** side-by-side chat beside your code |
| `<leader>aa` / `<C-i>` / `:InlineEdit` | `n`, `v` | `󰏫` **At the Cursor**: virtual answer below line OR unsaved edit (`u` undo) |
| `<Tab>` / `<C-Right>` / `<C-e>` | `i` | `󱜙` Accept full ghost text / next word / dismiss |
| `<M-n>` / `:Pi nes` | `n`, `i` | `󰁔` Jump & apply Next Edit Suggestion (NES) |
| `ga` / `gr` | `n` | `✓` Accept / `󰜺` Reject green/red agent diff hunk under cursor |
| `<leader>at` / `:Pi toggle` | `n`, `t` | `󰚩` Toggle persistent floating agent TUI |
| `<leader>ai` / `:Pi complete` | `n` | `󱜙` Toggle inline FIM ghost-text completion |
| `<leader>am` / `<leader>ah` | `n` | `󰘦` Change unified model / `󰧑` Thinking level |
| `<leader>ap` / `:Pi providers` | `n` | `󰌆` OAuth/API-key auth, 2-step Ollama/LM Studio setup, `models.json` |
| `<leader>a?` / `:Pi keys` | `n` | `󰌌` Open Keyboard Cheatsheet |
| `<leader>aL` / `:Pi lang` | `n` | `󰗊` Switch UI language (`auto`, `en`, `es`, `pt`, `zh`, `ja`, `ko`, `fr`, `de`, `it`, `ru`) |
| `<leader>aS` / `:Pi status` | `n` | `󰓙` Floating status card |

### Inside `pi-(model)` Side Chat
Type **`/`** in the chat message box to open the floating command menu:
- `/model` — Switch active model (updates `pi-(model)` title live)
- `/thinking` — Switch reasoning depth (`off`, `minimal`, `low`, `medium`, `high`, `xhigh`)
- `/session` — Create a clean chat session or resume any saved conversation
- `/lang` — Switch UI language live
- `/clear` — Clear current messages

---

## ⚙️ Full Configuration (Defaults)

```lua
require("pi_agent").setup({
  lang = "auto", -- "auto" (OS locale) | "en" | "es" | "pt" | "zh" | "ja" | "ko" | "fr" | "de" | "it" | "ru"
  theme = {
    enabled = true,
    preset = "auto", -- "auto" (adapts to your colorscheme) | "rose"
  },
  ui = {
    icons = true,
    picker = "float", -- "float" | "system"
    border = "rounded",
  },
  completion = {
    enabled = true,
    auto_trigger = true,
    debounce_ms = 180,
    provider = "auto", -- "auto" | "google" | "openai" | "openrouter" | "nvidia" | "groq" | "deepseek" | "ollama"
    model = nil,
    keymap = {
      accept = "<Tab>",
      accept_word = "<C-Right>",
      accept_line = "<M-Right>",
      dismiss = "<C-e>",
      trigger = "<M-\\>",
    },
  },
  nes = {
    enabled = true,
    debounce_ms = 550,
    keymap = { jump_apply = "<M-n>", dismiss = "<M-e>" },
  },
  inline_edit = {
    enabled = true,
    keymap = "<C-i>",
  },
  chat = {
    width = 0.42,
    input_height = 4,
    enable_tools = true,
  },
  terminal = {
    provider = "native", -- "native" | "snacks"
    layout = "float",    -- "float" | "right" | "bottom"
    reuse_session = true,
  },
  mcp = {
    servers = {
      -- filesystem = { command = { "npx", "-y", "@modelcontextprotocol/server-filesystem", "." } },
    },
  },
})
```

---

## 💖 Support & Monthly Updates / Apoyo y Actualizaciones Mensuales

- **ES:** Si este plugin te suma en tu flujo diario y la comunidad sigue apoyando el proyecto (dejando una estrella ⭐ en GitHub, compartiéndolo y reportando ideas o issues), **voy a estar publicando actualizaciones con mejoras y nuevas funcionalidades cada fin de mes**.
- **EN:** If this plugin improves your daily Neovim workflow and continues receiving community support (GitHub stars ⭐, feedback, and issues), **new updates, refinements, and features will be released at the end of every month**.

---

## 🧪 Development & Headless Test Suite

```sh
nvim --headless -u NONE -i NONE --cmd "set rtp^=." -c "luafile tests/smoke.lua"
```

## 📄 License

[MIT](./LICENSE)
