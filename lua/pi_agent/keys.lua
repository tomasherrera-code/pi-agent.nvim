-- Minimalist configurable keymaps with semantic icons in descriptions.
local config = require("pi_agent.config")
local agents = require("pi_agent.agents")
local commands = require("pi_agent.commands")
local completion = require("pi_agent.completion")
local inline_edit = require("pi_agent.inline_edit")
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
  bind({ "n", "x" }, m.chat, chat.toggle, "ask", "Chat lateral pi-(modelo)")
  bind("n", m.cursor or m.ask, function()
    inline_edit.prompt()
  end, "edit", "Agente en el cursor (preguntar o editar)")
  bind("x", m.cursor or m.ask, function()
    inline_edit.prompt()
  end, "selection", "Agente en selección (preguntar o editar)")
  bind("x", m.send_tui, function()
    commands.send_selection("tui")
  end, "terminal", "Enviar selección (TUI)")
  bind({ "n", "t" }, m.toggle, commands.toggle_tui, "agent", "Alternar terminal")
  bind("n", m.complete, completion.toggle, "completion", "Alternar autocompletado inline")
  bind("n", m.resume, commands.resume_session, "resume", "Reanudar sesión")
  bind("n", m.models, function()
    providers.select_model()
  end, "model", "Cambiar modelo")
  bind("n", m.providers, providers.manage, "providers", "Proveedores y auth")
  bind("n", m.thinking, function()
    providers.select_thinking()
  end, "thinking", "Nivel de thinking")
  bind("n", m.status, commands.status, "status", "Estado del agente")

  if agents.has_pi_nvim() or k.show_unavailable then
    bind("n", m.cancel, commands.cancel, "cancel", "Cancelar petición")
    bind("n", m.session, commands.toggle_session, "session", "Alternar sesión inline")
    bind("n", m.log, commands.show_log, "log", "Ver log")
  end
end

return M
