-- Central user configuration for pi-agent.nvim.
local M = {}

M.defaults = {
  -- "auto" detects the OS language (LANG/LC_ALL) across en, es, pt, zh, ja, ko, fr, de, it, ru.
  lang = "auto",
  agents = {
    -- Executable names probed (in order) to find agent TUI backends.
    binaries = { "gentle-shell", "pi", "agy" },
    -- Force a backend: "gentle-shell", "pi", "agy", or an absolute/expanded path. nil = auto.
    backend = nil,
    -- Extra arguments appended to every TUI command.
    extra_args = {},
    -- Path to the models.json used for custom providers. nil = resolve from GENTLE_SHELL_HOME.
    models_json = nil,
  },
  -- Agnostic LLM HTTP/SSE provider definitions used by inline FIM (and upcoming NES / Agent phases).
  -- `api_key` accepts an env-var name, "$ENV_VAR", literal string, or `function() return ... end`.
  api = {
    providers = {
      google = {
        api_type = "gemini",
        base_url = "https://generativelanguage.googleapis.com/v1beta",
        model = "gemini-2.5-flash-lite",
        api_key_env = { "GEMINI_API_KEY", "GOOGLE_API_KEY" },
        pi_auth_provider = "google",
      },
      nvidia = {
        api_type = "openai",
        base_url = "https://integrate.api.nvidia.com/v1",
        model = "minimaxai/minimax-m3.1-flash",
        api_key_env = { "NVIDIA_API_KEY" },
        pi_auth_provider = "nvidia",
      },
      openrouter = {
        api_type = "openai",
        base_url = "https://openrouter.ai/api/v1",
        model = "qwen/qwen-2.5-coder-32b-instruct",
        api_key_env = { "OPENROUTER_API_KEY" },
        pi_auth_provider = "openrouter",
      },
      openai = {
        api_type = "openai",
        base_url = "https://api.openai.com/v1",
        model = "gpt-4o-mini",
        api_key_env = { "OPENAI_API_KEY" },
        pi_auth_provider = "openai",
      },
      groq = {
        api_type = "openai",
        base_url = "https://api.groq.com/openai/v1",
        model = "qwen-2.5-coder-32b",
        api_key_env = { "GROQ_API_KEY" },
        pi_auth_provider = "groq",
      },
      deepseek = {
        api_type = "openai",
        base_url = "https://api.deepseek.com/v1",
        model = "deepseek-chat",
        api_key_env = { "DEEPSEEK_API_KEY" },
        pi_auth_provider = "deepseek",
      },
      ollama = {
        api_type = "openai",
        base_url = "http://localhost:11434/v1",
        model = "qwen2.5-coder:7b",
        api_key = "ollama",
        allow_unauthenticated = true,
      },
    },
  },
  -- Phase 1 / Phase 5: Copilot-style Inline FIM Ghost-Text Autocompletion.
  -- Configurable either via `opts.ghost_text` (concise form) or `opts.completion` (advanced form).
  ---@class PiAgentGhostTextConfig
  ---@field enabled? boolean Enable background inline ghost-text predictions (default: true)
  ---@field debounce_ms? integer TextChangedI debounce interval in milliseconds (default: 400)
  ---@field keymap_accept? string|false Insert-mode expr keymap to accept active ghost text (default: "<Tab>")
  ghost_text = {
    enabled = true,
    debounce_ms = 400,
    keymap_accept = "<Tab>",
  },
  -- Cursor & visual-selection virtual-text loading indicator (`lua/pi_agent/ui/spinner.lua`).
  ---@class PiAgentSpinnerConfig
  ---@field enabled? boolean Show animated virtual-text spinner while waiting for first token (default: true)
  ---@field interval_ms? integer Frame rotation interval in milliseconds, 80-100ms recommended (default: 90)
  ---@field frames? string[] Custom spinner frames
  ---@field hl_group? string Highlight group for spinner virtual text (default: "PiAgentSpinner")
  ---@field text? string|nil Custom label override; nil uses active i18n ("Pensando..." / "Thinking...")
  spinner = {
    enabled = true,
    interval_ms = 90,
    frames = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" },
    hl_group = "PiAgentSpinner",
    text = nil,
  },
  -- Progressive buffer streaming animation (`lua/pi_agent/ui/typewriter.lua`).
  ---@class PiAgentAnimationConfig
  ---@field enabled? boolean Enable smooth typewriter character streaming in code buffers (default: true)
  ---@field tick_ms? integer High-frequency timer interval in ms, 10-15ms recommended (default: 12)
  ---@field speed? integer|"slow"|"normal"|"fast" UTF-8 characters inserted per tick (default: 2)
  ---@field follow_cursor? boolean Smoothly move cursor along typed lines when window is visible (default: true)
  ---@field hl_group? string Temporary highlight on the line currently being typed (default: "PiAgentTypewriterLine")
  animation = {
    enabled = true,
    tick_ms = 12,
    speed = 2,
    follow_cursor = true,
    hl_group = "PiAgentTypewriterLine",
  },
  completion = {
    enabled = true,
    auto_trigger = true,
    debounce_ms = 180,
    -- "auto" probes env vars -> models.json -> pi/gentle-shell auth (`google` / `nvidia` / etc.)
    provider = "auto",
    -- Override the provider's default FIM model when non-nil.
    model = nil,
    max_tokens = 160,
    timeout_ms = 15000,
    max_prefix_lines = 75,
    max_suffix_lines = 35,
    max_recent_buffers = 3,
    recent_buffer_lines = 20,
    debug = false,
    disabled_filetypes = {
      "TelescopePrompt",
      "neo-tree",
      "NvimTree",
      "lazy",
      "mason",
      "help",
      "qf",
    },
    keymap = {
      accept = "<Tab>",
      accept_word = "<C-Right>",
      accept_line = "<M-Right>",
      dismiss = "<C-e>",
      trigger = "<M-\\>",
      -- Yield `<Tab>` to `nvim-cmp` / `blink.cmp` / PUM when a completion popup is open.
      prioritize_ghost = false,
    },
  },
  -- Phase 2: Next Edit Suggestions (NES).
  nes = {
    enabled = true,
    auto_trigger = true,
    debounce_ms = 550,
    window_lines = 90,
    keymap = {
      jump_apply = "<M-n>",
      dismiss = "<M-e>",
    },
  },
  -- Phase 3: Autonomous Agent & Side-by-Side Copilot Chat Panel.
  agent = {
    -- "destructive" prompts before mutating/dangerous shell commands; "always" prompts every command.
    confirm_commands = "destructive",
    max_iterations = 8,
    max_tokens = 2048,
  },
  chat = {
    width = 0.42,
    input_height = 4,
    enable_tools = true,
  },
  -- Phase 4: Project Rules and MCP stdio servers.
  rules = {
    enabled = true,
    files = { ".nvim-ai.md", ".cursorrules", "AGENTS.md" },
    max_bytes = 16384,
  },
  mcp = {
    servers = {},
  },
  -- Optional pablopunk/pi.nvim integration.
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
  theme = {
    enabled = true,
    -- "auto" links highlights to the active colorscheme/system palette; "rose" applies dark pink.
    preset = "auto",
  },
  ui = {
    icons = true,
    picker = "float",
    border = "rounded",
  },
  context = {
    diagnostics = true,
  },
  terminal = {
    provider = "native",
    layout = "float",
    width = 0.86,
    height = 0.84,
    split_width = 0.42,
    split_height = 0.35,
    border = "rounded",
    reuse_session = true,
  },
  keys = {
    enabled = true,
    prefix = "<leader>a",
    -- Register group header ("Pi Agent") in Normal & Visual modes when which-key.nvim is installed.
    which_key = true,
    show_unavailable = false,
    mappings = {
      menu = "<Space>",
      chat = "C",
      cursor = "a",
      explain = "e",
      refactor = "f",
      send_tui = "v",
      abort = "x",
      toggle = "t",
      complete = "i",
      resume = "r",
      models = "m",
      providers = "p",
      thinking = "h",
      cheatsheet = "?",
      lang = "L",
      status = "S",
      cancel = "c",
      session = "s",
      log = "l",
    },
  },
}

M.current = vim.deepcopy(M.defaults)

local function is_list(t)
  if vim.islist then
    return vim.islist(t)
  end
  return vim.tbl_islist(t)
end

local function deep_extend(dst, src)
  for k, v in pairs(src or {}) do
    if type(v) == "table" and type(dst[k]) == "table" and not is_list(v) and not is_list(dst[k]) then
      deep_extend(dst[k], v)
    else
      dst[k] = v
    end
  end
  return dst
end

function M.setup(opts)
  opts = opts or {}
  M.current = deep_extend(vim.deepcopy(M.defaults), opts)

  -- Harmonize `opts.ghost_text` <-> `opts.completion` so users can configure either cleanly.
  if type(opts.ghost_text) == "table" then
    if opts.ghost_text.enabled ~= nil then
      M.current.completion.enabled = opts.ghost_text.enabled
    end
    if opts.ghost_text.debounce_ms ~= nil then
      M.current.completion.debounce_ms = opts.ghost_text.debounce_ms
    end
    if opts.ghost_text.keymap_accept ~= nil then
      M.current.completion.keymap.accept = opts.ghost_text.keymap_accept
      M.current.ghost_text._user_accept = true
    end
  end
  if type(opts.completion) == "table" then
    if opts.completion.enabled ~= nil and (not opts.ghost_text or opts.ghost_text.enabled == nil) then
      M.current.ghost_text.enabled = opts.completion.enabled
    end
    if opts.completion.debounce_ms ~= nil then
      M.current.completion._user_debounce = true
      if not opts.ghost_text or opts.ghost_text.debounce_ms == nil then
        M.current.ghost_text.debounce_ms = opts.completion.debounce_ms
      end
    end
    if type(opts.completion.keymap) == "table" and opts.completion.keymap.accept ~= nil then
      if not opts.ghost_text or opts.ghost_text.keymap_accept == nil then
        M.current.ghost_text.keymap_accept = opts.completion.keymap.accept
      end
    end
  end

  return M.current
end

return M
