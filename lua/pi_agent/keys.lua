-- Minimalist configurable keymaps with semantic icons, localized descriptions,
-- rich Visual-mode (`v` / `x`) selection actions, and optional `which-key.nvim`
-- group registration (v3 `wk.add` primary, v2 `wk.register` fallback).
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
  local p = (config.current.keys and config.current.keys.prefix) or "<leader>a"
  local desc = "pi-agent: " .. icons.prefix(icon_key) .. label
  vim.keymap.set(mode, p .. suffix, fn, { desc = desc, silent = true })
end

--- Optionally register the main prefix group ("Pi Agent") in `which-key.nvim`
--- for both Normal (`"n"`) and Visual (`"v"`, `"x"`) modes without v3 warnings.
local function register_which_key_group()
  local k = config.current.keys
  if not k or k.which_key == false then
    return
  end
  local ok, wk = pcall(require, "which-key")
  if not ok or type(wk) ~= "table" then
    return
  end

  local prefix = k.prefix or "<leader>a"
  local agent_icon = icons.get("agent")

  -- Prefer which-key v3 `add` API first (calling `register` in v3 triggers a deprecation warning).
  if type(wk.add) == "function" then
    local entry = {
      prefix,
      group = "Pi Agent",
      mode = { "n", "v", "x" },
    }
    if agent_icon ~= "" then
      entry.icon = { icon = agent_icon .. " ", hl = "PiAgentIcon" }
    end
    pcall(wk.add, { entry })
  elseif type(wk.register) == "function" then
    pcall(wk.register, { [prefix] = { name = "+Pi Agent" } }, { mode = "n" })
    pcall(wk.register, { [prefix] = { name = "+Pi Agent" } }, { mode = "v" })
  end
end

function M.setup()
  local k = config.current.keys
  if not k or k.enabled == false then
    return
  end
  local m = k.mappings or {}

  -- Normal-mode mappings
  bind("n", m.menu, commands.menu, "menu", i18n.t("key_menu"))
  bind("n", m.chat, chat.toggle, "ask", i18n.t("key_chat"))
  bind("n", m.cursor or m.ask, function()
    inline_edit.prompt()
  end, "edit", i18n.t("key_cursor"))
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
  bind("n", m.abort, function()
    commands.abort()
  end, "cancel", i18n.t("key_abort"))
  bind("n", m.cheatsheet, commands.cheatsheet, "keyboard", i18n.t("key_cheatsheet"))
  bind("n", m.lang, function()
    i18n.select_language()
  end, "lang", i18n.t("key_lang"))
  bind("n", m.status, commands.status, "status", i18n.t("key_status"))

  -- Visual-mode (`v` / `x`) group & sub-shortcuts acting directly on active selection
  -- without losing the `'<` and `'>` selection range.
  local vmodes = { "v", "x" }
  bind(vmodes, m.menu, commands.menu_visual, "menu", i18n.t("key_visual_menu"))
  bind(vmodes, m.cursor or m.ask, function()
    inline_edit.prompt()
  end, "selection", i18n.t("key_selection"))
  bind(vmodes, m.explain, function()
    inline_edit.explain_selection()
  end, "ask", i18n.t("key_explain"))
  bind(vmodes, m.refactor, function()
    inline_edit.refactor_selection()
  end, "edit", i18n.t("key_refactor"))
  bind(vmodes, m.chat, chat.toggle, "ask", i18n.t("key_chat"))
  bind(vmodes, m.send_tui, function()
    commands.send_selection("tui")
  end, "terminal", i18n.t("key_send_tui"))
  bind(vmodes, m.abort, function()
    commands.abort()
  end, "cancel", i18n.t("key_abort"))
  bind(vmodes, m.cheatsheet, commands.cheatsheet, "keyboard", i18n.t("key_cheatsheet"))

  if agents.has_pi_nvim() or k.show_unavailable then
    bind("n", m.cancel, commands.cancel, "cancel", "Cancel request")
    bind("n", m.session, commands.toggle_session, "session", "Toggle inline session")
    bind("n", m.log, commands.show_log, "log", "Show log")
  end

  register_which_key_group()
  local group = vim.api.nvim_create_augroup("PiAgentWhichKey", { clear = true })
  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = "VeryLazy",
    once = true,
    callback = function()
      vim.schedule(register_which_key_group)
    end,
  })
end

return M
