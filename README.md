# pi-agent.nvim

Agent integration for Neovim: talk to [pi](https://pi.dev) / gentle-shell (or any
custom agent binary you have installed) from inside Neovim — TUI sessions, inline
requests, selection-to-agent, model/thinking/provider management.

It **adapts to what is installed**: it probes for agent backends (`gentle-shell`,
`pi`, `agy`, or custom binaries you configure) and uses `pablopunk/pi.nvim` for
inline features when that plugin is present, degrading gracefully when it is not.

Reference behavior ported from `Gentle-shell.lua` (pink theme, floating terminal,
floating prompt input).

## Requirements

- Neovim >= 0.10 (uses `vim.system`, floating window titles/footers)
- At least one agent backend on `$PATH`: `gentle-shell`, `pi`, `agy`, or a custom binary
- Optional: [folke/snacks.nvim](https://github.com/folke/snacks.nvim) (floating terminals)
- Optional: [pablopunk/pi.nvim](https://github.com/pablopunk/pi.nvim) (inline `pi.run` features)
- Optional: [folke/which-key.nvim](https://github.com/folke/which-key.nvim) (keymap hints)

## Install (lazy.nvim, local)

```lua
{
  dir = "~/Projects/plugin-nvim", -- point this at a clone of this repo
  name = "pi-agent.nvim",
  config = function()
    require("pi_agent").setup({})
  end,
}
```

With snacks.nvim / pi.nvim / which-key.nvim installed, features light up automatically.

## Configuration

```lua
require("pi_agent").setup({
  agents = {
    binaries = { "gentle-shell", "pi", "agy" }, -- probed in order
    backend = nil,        -- force one: "pi", "agy", "/path/to/bin"
    extra_args = {},      -- appended to every TUI command
    models_json = nil,    -- custom models.json path (default: $GENTLE_SHELL_HOME or ~/.gentle-shell/agent)
  },
  pi_nvim = {
    enabled = true,       -- configure pablopunk/pi.nvim when installed
    opts = {              -- forwarded to require("pi").setup()
      thinking = "off",
      skills = true,
      extensions = true,
      session = true,
      context = { diagnostics = { enabled = true } },
    },
  },
  theme = { enabled = true },
  terminal = { width = 0.86, height = 0.84, border = "rounded" },
  keys = { prefix = "<leader>a" },
})
```

## Commands

| Command | Action |
| --- | --- |
| `:PiAgent [args]` | Open the agent TUI (extra args passed to the backend) |
| `:PiAgentToggle` | Toggle the agent TUI |
| `:PiAgentResume` | Resume a session (backend picker) |
| `:PiAgentContinue` | Continue the last session |
| `:PiAgentAsk [prompt]` | Ask about the current buffer (inline if pi.nvim, else TUI) |
| `:PiAgentModels` | Pick the active model (from `<backend> --list-models`) |
| `:PiAgentThinking` | Pick the thinking level |
| `:PiAgentProviders` | Auth login / add custom provider / edit models.json |
| `:PiAgentStatus` | Show detected backends, active backend, and selection |

## Keymaps (default prefix `<leader>a`)

| Key | Mode | Action |
| --- | --- | --- |
| `aa` | n | Ask the agent about the buffer |
| `aa` | x | Send selection + prompt (inline, needs pi.nvim) |
| `av` | x | Send selection + prompt (TUI, needs pi.nvim) |
| `at` | n/t | Toggle the agent TUI |
| `ar` / `aR` | n | Resume / continue last session |
| `am` | n | Change model |
| `ap` | n | Manage providers / external models |
| `ah` | n | Change thinking level |
| `ac` | n | Cancel request (pi.nvim) |
| `as` | n | Toggle session saving (pi.nvim) |
| `al` | n | Show log (pi.nvim) |
| `aS` | n | Status: backends + selection |

## Development

```sh
nvim --headless -u NONE -i NONE --cmd "set rtp^=." -c "luafile tests/smoke.lua"
```

Project context for AI-assisted development lives in `CONTEXT.md`; the ODD
specification lives in `odd/tasks/pi-agent-plugin.md`.