-- Central user configuration for pi-agent.nvim.
local M = {}

M.defaults = {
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
  -- Phase 1: Copilot-style Inline FIM Ghost-Text Autocompletion.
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
  -- Phase 4: Multi-Model Role Routing, Project Rules, and MCP stdio servers.
  models = {
    fim = { provider = nil, model = nil },  -- ultrafast inline completion model
    nes = { provider = nil, model = nil },  -- fast Next Edit Suggestion model
    chat = { provider = nil, model = nil }, -- reasoning model for Copilot Chat & Agent loop
  },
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
    show_unavailable = false,
    mappings = {
      menu = "<Space>",
      chat = "C",
      ask = "a",
      send_tui = "v",
      toggle = "t",
      complete = "i",
      resume = "r",
      continue = "R",
      models = "m",
      router = "M",
      providers = "p",
      thinking = "h",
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
  M.current = deep_extend(vim.deepcopy(M.defaults), opts)
  return M.current
end

return M
