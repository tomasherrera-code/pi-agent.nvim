-- Central user configuration for pi-agent.nvim.
local M = {}

M.defaults = {
  agents = {
    -- Executable names probed (in order) to find agent backends.
    binaries = { "gentle-shell", "pi", "agy" },
    -- Force a backend: "gentle-shell", "pi", "agy", or an absolute/expanded path. nil = auto.
    backend = nil,
    -- Extra arguments appended to every TUI command.
    extra_args = {},
    -- Path to the models.json used for custom providers. nil = resolve from GENTLE_SHELL_HOME.
    models_json = nil,
  },
  -- Inline (pi.run) features require pablopunk/pi.nvim. When present, its setup() is
  -- called with these opts (binary defaults to the active backend).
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
  },
  terminal = {
    width = 0.86,
    height = 0.84,
    border = "rounded",
  },
  keys = {
    prefix = "<leader>a",
  },
}

M.current = vim.deepcopy(M.defaults)

local function deep_extend(dst, src)
  for k, v in pairs(src or {}) do
    if type(v) == "table" and type(dst[k]) == "table" then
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