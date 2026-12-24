-- pi-agent.nvim — agent integration for Neovim.
-- Detects installed agent backends (gentle-shell, pi, agy, custom) and wires
-- TUI sessions, inline requests, model/thinking/provider management, and keymaps.
local config = require("pi_agent.config")
local agents = require("pi_agent.agents")

local M = {}

--- Setup the plugin.
--- @param opts table|nil user overrides, deep-merged over defaults (see config.lua)
function M.setup(opts)
  config.setup(opts)

  require("pi_agent.theme").setup()
  require("pi_agent.commands").setup()
  require("pi_agent.keys").setup()

  -- Optional inline integration: configure pablopunk/pi.nvim when installed.
  if config.current.pi_nvim.enabled and agents.has_pi_nvim() then
    local pi_opts = vim.deepcopy(config.current.pi_nvim.opts)
    if not pi_opts.binary or pi_opts.binary == "" then
      pi_opts.binary = agents.binary()
    end
    local ok, pi = pcall(require, "pi")
    if ok and pi.setup then
      pi.setup(pi_opts)
    end
  end
end

--- Convenience accessor for the active backend (name/path) or nil.
function M.active_backend()
  return agents.active()
end

return M