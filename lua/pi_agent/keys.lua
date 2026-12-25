-- Minimalist configurable keymaps with semantic icons in descriptions.
-- Dead pi.nvim-exclusive shortcuts are omitted automatically when pi.nvim is not
-- installed so which-key stays clean and every listed shortcut works.
local config = require("pi_agent.config")
local agents = require("pi_agent.agents")
local commands = require("pi_agent.commands")
local completion = require("pi_agent.completion")
local chat = require("pi_agent.chat")
local providers = require("pi_agent.providers")
local icons = require("pi_agent.icons")

local M = {}

local function bind(mode, suffix, fn, icon_key, label)
  if not suffix or suffix == false or suffix == "" then
    return
  end
  local p = config.current.keys.prefix or "<leader>a"
  local desc = "pi-agent: " .. icons.prefix(icon_key) .. label
  vim.keymap.set(mode, p .. suffix, fn, { desc = desc, silent = true })
end

function M.setup()
  local k = config.current.keys
  if not k or k.enabled == false then
    return
  end
  local m = k.mappings or {}

  bind("n", m.menu, commands.menu, "menu", "Menú rápido")
  bind({ "n", "x" }, m.chat, chat.toggle, "ask", "Copilot Chat lateral")
  bind("n", m.ask, function()
    commands.ask_buffer()
  end, "ask", "Preguntar (archivo)")
  bind("x", m.ask, function()
    commands.send_selection("auto")
  end, "selection", "Enviar selección")
  bind("x", m.send_tui, function()
    commands.send_selection("tui")
  end, "terminal", "Enviar selección (TUI)")
  bind({ "n", "t" }, m.toggle, commands.toggle_tui, "agent", "Alternar terminal")
  bind("n", m.complete, completion.toggle, "completion", "Alternar autocompletado inline")
  bind("n", m.resume, commands.resume_session, "resume", "Reanudar sesión")
  bind("n", m.continue, commands.continue_last_session, "continue", "Continuar última sesión")
  bind("n", m.models, function()
    providers.select_model()
  end, "model", "Cambiar modelo")
  bind("n", m.router, providers.select_role_model, "model", "Router Multi-Modelo (FIM/NES/Chat)")
  bind("n", m.providers, providers.manage, "providers", "Proveedores y auth")
  bind("n", m.thinking, providers.select_thinking, "thinking", "Nivel de thinking")
  bind("n", m.status, commands.status, "status", "Estado del agente")

  if agents.has_pi_nvim() or k.show_unavailable then
    bind("n", m.cancel, commands.cancel, "cancel", "Cancelar petición")
    bind("n", m.session, commands.toggle_session, "session", "Alternar sesión inline")
    bind("n", m.log, commands.show_log, "log", "Ver log")
  end
end

return M
