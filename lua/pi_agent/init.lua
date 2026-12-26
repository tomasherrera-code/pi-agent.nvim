-- pi-agent.nvim — minimalist, colorscheme-adaptive AI suite for Neovim.
-- Phase 1: Copilot-style inline FIM ghost-text completion + persistent floating TUI,
-- native buffer/visual-selection context, model/thinking/provider pickers, and unified `:Pi`.
local config = require("pi_agent.config")
local agents = require("pi_agent.agents")

local M = {}

--- Setup the plugin.
--- @param opts table|nil user overrides, deep-merged over defaults (see config.lua)
function M.setup(opts)
  vim.g.pi_agent_did_setup = true
  config.setup(opts)

  require("pi_agent.theme").setup()
  require("pi_agent.completion").setup()
  require("pi_agent.nes").setup()
  require("pi_agent.mcp").setup()
  require("pi_agent.agent").setup()
  require("pi_agent.chat").setup()
  require("pi_agent.inline_edit").setup(config.current.inline_edit)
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

--- Convenience accessor for the active TUI backend ({ name, path, forced }) or nil.
function M.active_backend()
  return agents.active()
end

function M.menu()
  require("pi_agent.commands").menu()
end

function M.toggle()
  require("pi_agent.commands").toggle_tui()
end

function M.at_cursor(prompt)
  require("pi_agent.commands").at_cursor(prompt)
end

function M.status()
  require("pi_agent.commands").status()
end

function M.abort(opts)
  require("pi_agent.commands").abort(opts)
end

return M
