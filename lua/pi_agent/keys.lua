-- Minimalist configurable keymaps with semantic icons and localized descriptions.
local config = require("pi_agent.config")
local agents = require("pi_agent.agents")
local commands = require("pi_agent.commands")
local completion = require("pi_agent.completion")
local inline_edit = require("pi_agent.inline_edit")
local chat = require("pi_agent.chat")
local providers = require("pi_agent.providers")
local icons = require("pi_agent.icons")
local i18n = require("pi_agent.i18n")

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

  bind("n", m.menu, commands.menu, "menu", i18n.t("key_menu"))
  bind({ "n", "x" }, m.chat, chat.toggle, "ask", i18n.t("key_chat"))
  bind("n", m.cursor or m.ask, function()
    inline_edit.prompt()
  end, "edit", i18n.t("key_cursor"))
  bind("x", m.cursor or m.ask, function()
    inline_edit.prompt()
  end, "selection", i18n.t("key_selection"))
  bind("x", m.send_tui, function()
    commands.send_selection("tui")
  end, "terminal", i18n.t("key_send_tui"))
  bind({ "n", "t" }, m.toggle, commands.toggle_tui, "agent", i18n.t("key_toggle"))
  bind("n", m.complete, completion.toggle, "completion", i18n.t("key_complete"))
  bind("n", m.resume, commands.resume_session, "resume", i18n.t("key_resume"))
  bind("n", m.models, function()
    providers.select_model()
  end, "model", i18n.t("key_models"))
  bind("n", m.providers, providers.manage, "providers", i18n.t("key_providers"))
  bind("n", m.thinking, function()
    providers.select_thinking()
  end, "thinking", i18n.t("key_thinking"))
  bind("n", m.cheatsheet, commands.cheatsheet, "keyboard", i18n.t("key_cheatsheet"))
  bind("n", m.lang, function()
    i18n.select_language()
  end, "lang", i18n.t("key_lang"))
  bind("n", m.status, commands.status, "status", i18n.t("key_status"))

  if agents.has_pi_nvim() or k.show_unavailable then
    bind("n", m.cancel, commands.cancel, "cancel", "Cancel request")
    bind("n", m.session, commands.toggle_session, "session", "Toggle inline session")
    bind("n", m.log, commands.show_log, "log", "Show log")
  end
end

return M
