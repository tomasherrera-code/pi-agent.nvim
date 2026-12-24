-- Keymaps and which-key integration, ported from the Gentle-shell.lua reference.
local config = require("pi_agent.config")
local commands = require("pi_agent.commands")
local providers = require("pi_agent.providers")

local M = {}

local function spec()
  local prefix = config.current.keys.prefix
  return {
    { prefix, group = "pi-agent", icon = { icon = "󰚩 ", hl = "PiAgentIcon" } },
  }
end

local function register_which_key()
  local ok, which_key = pcall(require, "which-key")
  if not ok then
    return
  end
  -- which-key auto-discovers desc'd maps; this only adds the group header.
  -- register()/add() accept the same spec table (v2/v3 compatible, no opts).
  if which_key.register then
    pcall(which_key.register, spec())
  elseif which_key.add then
    pcall(which_key.add, spec())
  end
end

local function map(mode, lhs, fn, desc)
  vim.keymap.set(mode, lhs, fn, { desc = "pi-agent: " .. desc, silent = true })
end

function M.setup()
  register_which_key()

  local p = config.current.keys.prefix

  -- Prefix already ends in "a" (default "<leader>a"); suffixes are single letters
  -- so the effective keys are <leader>aa, <leader>at, ... as documented.
  map("n", p .. "a", function()
    commands.ask_buffer()
  end, "Preguntar al agente (buffer)")
  map("x", p .. "a", function()
    commands.send_selection("inline")
  end, "Enviar selección (inline)")
  map("x", p .. "v", function()
    commands.send_selection("tui")
  end, "Enviar selección (TUI)")
  map({ "n", "t" }, p .. "t", commands.toggle_tui, "Alternar terminal del agente")
  map("n", p .. "r", commands.resume_session, "Reanudar sesión")
  map("n", p .. "R", commands.continue_last_session, "Continuar última sesión")
  map("n", p .. "m", providers.select_model, "Cambiar modelo")
  map("n", p .. "p", providers.manage, "Gestionar proveedores")
  map("n", p .. "h", providers.select_thinking, "Cambiar thinking")
  map("n", p .. "c", commands.cancel, "Cancelar petición")
  map("n", p .. "s", commands.toggle_session, "Alternar guardado de sesión")
  map("n", p .. "l", commands.show_log, "Ver log")
  map("n", p .. "S", commands.status, "Estado de backends y selección")
end

return M