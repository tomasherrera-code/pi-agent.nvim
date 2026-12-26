-- User commands, quick Action Palette, At-the-Cursor / selection workflows, and status card.
local config = require("pi_agent.config")
local agents = require("pi_agent.agents")
local terminal = require("pi_agent.terminal")
local input = require("pi_agent.ui.input")
local providers = require("pi_agent.providers")
local context = require("pi_agent.context")
local completion = require("pi_agent.completion")
local inline_edit = require("pi_agent.inline_edit")
local nes = require("pi_agent.nes")
local chat = require("pi_agent.chat")
local mcp = require("pi_agent.mcp")
local icons = require("pi_agent.icons")
local i18n = require("pi_agent.i18n")
local ui = require("pi_agent.ui")
local spinner = require("pi_agent.ui.spinner")
local typewriter = require("pi_agent.ui.typewriter")

local M = {}

local function key_hint(action)
  local k = config.current.keys
  if not k or k.enabled == false then
    return nil
  end
  local suffix = k.mappings and k.mappings[action]
  if not suffix or suffix == false then
    return nil
  end
  return (k.prefix or "<leader>a") .. suffix
end

local function run_inline(bufnr, prompt, build_context)
  local pi = require("pi")
  pi.run({
    message = prompt,
    bufnr = bufnr,
    build_context = build_context,
  })
end

--- Invoke unified "At the Cursor" prompt (virtual answer below line OR unsaved buffer edit with `u`).
--- @param prompt string|nil
function M.at_cursor(prompt)
  inline_edit.prompt(prompt and prompt ~= "" and { args = prompt } or nil)
end

--- Send visual selection + prompt to inline (when pi.nvim installed) or directly to the TUI.
--- @param target "auto"|"inline"|"tui"|nil
--- @param prompt_arg string|nil
function M.send_selection(target, prompt_arg)
  target = target or "auto"
  local bufnr = vim.api.nvim_get_current_buf()
  local use_inline = (target == "inline" or target == "auto")
    and agents.has_pi_nvim()
    and vim.api.nvim_buf_get_name(bufnr) ~= ""

  if use_inline then
    local pi_ctx = require("pi.context")
    local ok, pi_config = pcall(require, "pi.config")
    local cfg = ok and pi_config.get() or nil
    local range = pi_ctx.get_visual_selection_range()
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "nx", false)

    local filename = context.filename(bufnr)
    local label = range and string.format("%s · L%d-%d", filename, range.start, range["end"]) or filename

    local function dispatch(text)
      run_inline(bufnr, text, function()
        return pi_ctx.get_visual_context(bufnr, cfg, range)
      end)
    end

    if prompt_arg and vim.trim(prompt_arg) ~= "" then
      dispatch(vim.trim(prompt_arg))
    else
      input.prompt({ icon = "selection", title = label }, dispatch)
    end
    return
  end

  local sel = context.capture_selection(bufnr)
  if not sel then
    ui.notify("Seleccioná un bloque de código primero", vim.log.levels.WARN, "selection")
    return
  end

  local label = string.format("%s · L%d-%d", sel.filename, sel.start_line, sel.end_line)
  local function dispatch(text)
    local full = context.format_selection_prompt(bufnr, sel, text)
    terminal.send_or_open(full, agents.cmd({ "--", full }), "pi · " .. label)
  end

  if prompt_arg and vim.trim(prompt_arg) ~= "" then
    dispatch(vim.trim(prompt_arg))
  else
    input.prompt({ icon = "selection", title = label }, dispatch)
  end
end

function M.toggle_tui()
  terminal.toggle(agents.cmd(), { title = "pi" })
end

function M.open_tui(extra_args)
  terminal.open(agents.cmd(extra_args), "pi", false)
end

function M.reset_tui()
  terminal.reset()
  ui.echo("reset", "Sesión de terminal reiniciada")
end

function M.resume_session()
  terminal.open(agents.cmd({ "--resume" }), "pi · sesiones", false, { replace = true })
end

function M.cancel()
  M.abort()
end

--- Abort any active AI generation, spinner, typewriter animation, FIM request, or chat stream cleanly.
--- @param opts table|nil `{ flush?: boolean }`
function M.abort(opts)
  spinner.stop()
  if opts and opts.flush then
    typewriter.flush()
  else
    typewriter.abort()
  end
  inline_edit.cancel(opts)
  completion.dismiss()
  nes.dismiss()
  if chat.is_busy() then
    chat.stop()
  end
  if agents.has_pi_nvim() then
    pcall(function()
      require("pi").cancel()
    end)
  end
  ui.echo("cancel", i18n.t("menu_abort"))
end

--- Capture current visual selection range (`v`..`.` or `'<`..`'>`) without losing line bounds,
--- exiting Visual mode cleanly so floating pickers can act on the exact selected block.
--- @param bufnr integer|nil
--- @return table|nil `{ line1: integer, line2: integer }`
function M.capture_visual_range(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local mode = vim.fn.mode()
  if mode == "v" or mode == "V" or mode == "\22" then
    local v_line = vim.fn.line("v")
    local c_line = vim.fn.line(".")
    local l1 = math.min(v_line, c_line)
    local l2 = math.max(v_line, c_line)
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "nx", false)
    pcall(vim.api.nvim_buf_set_mark, bufnr, "<", l1, 0, {})
    pcall(vim.api.nvim_buf_set_mark, bufnr, ">", l2, 2147483647, {})
    return { line1 = l1, line2 = l2 }
  end
  local sel = context.selection_from_marks(bufnr)
  if sel then
    return { line1 = sel.start_line, line2 = sel.end_line }
  end
  return nil
end

--- Visual-mode Quick Action Palette preserving active selection range (`'<` and `'>`).
function M.menu_visual()
  local bufnr = vim.api.nvim_get_current_buf()
  local range = M.capture_visual_range(bufnr)
  if not range then
    M.menu()
    return
  end

  local scope = string.format("L%d-%d", range.line1, range.line2)
  local items = {
    {
      id = "edit_selection",
      label = i18n.t("key_selection") .. " (" .. scope .. ")",
      icon = "selection",
      hint = key_hint("cursor"),
      hint_hl = "PiAgentKey",
      run = function()
        inline_edit.prompt({ range = 2, line1 = range.line1, line2 = range.line2 })
      end,
    },
    {
      id = "explain_selection",
      label = i18n.t("key_explain") .. " (" .. scope .. ")",
      icon = "ask",
      hint = key_hint("explain"),
      hint_hl = "PiAgentKey",
      run = function()
        inline_edit.explain_selection(range)
      end,
    },
    {
      id = "refactor_selection",
      label = i18n.t("key_refactor") .. " (" .. scope .. ")",
      icon = "edit",
      hint = key_hint("refactor"),
      hint_hl = "PiAgentKey",
      run = function()
        inline_edit.refactor_selection(range)
      end,
    },
    {
      id = "chat_selection",
      label = i18n.t("key_chat") .. " (" .. scope .. ")",
      icon = "ask",
      hint = key_hint("chat"),
      hint_hl = "PiAgentKey",
      run = function()
        local sel = context.selection_from_marks(bufnr)
        chat.open({ selection = sel })
      end,
    },
    {
      id = "send_tui",
      label = i18n.t("key_send_tui") .. " (" .. scope .. ")",
      icon = "terminal",
      hint = key_hint("send_tui"),
      hint_hl = "PiAgentKey",
      run = function()
        M.send_selection("tui")
      end,
    },
    {
      id = "cheatsheet",
      label = i18n.t("menu_cheatsheet"),
      icon = "keyboard",
      hint = "?  " .. (key_hint("cheatsheet") or ":Pi keys"),
      hint_hl = "PiAgentKey",
      run = M.cheatsheet,
    },
  }

  ui.select(items, {
    title = chat.title() .. " · " .. scope,
    icon = "selection",
    extra_keys = { ["?"] = M.cheatsheet },
  }, function(choice)
    if choice and choice.run then
      choice.run()
    end
  end)
end

function M.toggle_session()
  if agents.has_pi_nvim() then
    require("pi").toggle_session()
  else
    ui.notify("Requiere pablopunk/pi.nvim", vim.log.levels.WARN, "session")
  end
end

function M.show_log()
  if agents.has_pi_nvim() then
    require("pi").show_log()
  else
    ui.notify("Requiere pablopunk/pi.nvim", vim.log.levels.WARN, "log")
  end
end

--- Minimalist floating status card with icons matched to every setting.
function M.status()
  local detected = agents.detect()
  local active = agents.active()
  local sel = agents.selection()
  local running = terminal.is_running()
  local model_label = (sel.model and sel.model ~= "")
      and ((sel.provider and sel.provider ~= "" and (sel.provider .. " / ") or "") .. sel.model)
    or chat.active_model_short()
  local think_lvl = (sel.thinking and sel.thinking ~= "") and sel.thinking or "off"

  local backends_str = #detected > 0
      and table.concat(vim.tbl_map(function(d)
        return d.name .. (d.forced and " *" or "")
      end, detected), ", ")
    or "ninguno"

  local integrations = {}
  if agents.has_pi_nvim() then
    table.insert(integrations, "pi.nvim")
  end
  if agents.has_snacks() then
    table.insert(integrations, "snacks.nvim")
  end

  ui.card({
    {
      icon = "agent",
      label = "Chat lateral",
      value = chat.title() .. (chat.is_open() and " (abierto)" or ""),
      value_hl = chat.is_open() and "PiAgentActive" or "NormalFloat",
    },
    {
      icon = "completion",
      label = "Autocompletado inline",
      value = (config.current.completion.enabled and (icons.prefix("active") .. "activo") or (icons.prefix("inactive") .. "pausado")),
      value_hl = config.current.completion.enabled and "PiAgentActive" or "PiAgentMuted",
    },
    {
      icon = "terminal",
      label = "Sesión TUI",
      value = (running and (icons.prefix("active") .. "activa") or (icons.prefix("inactive") .. "inactiva"))
        .. " · "
        .. (config.current.terminal.layout or "float"),
      value_hl = running and "PiAgentActive" or "PiAgentMuted",
    },
    {
      icon = "model",
      label = "Modelo activo",
      value = model_label,
    },
    {
      icon_raw = icons.thinking_level(think_lvl),
      label = "Thinking",
      value = think_lvl,
    },
    {
      icon = "providers",
      label = "Backends en PATH",
      value = backends_str,
      value_hl = "PiAgentMuted",
    },
    {
      icon = "default",
      label = "Integraciones",
      value = #integrations > 0 and table.concat(integrations, ", ") or "nativo (zero-deps)",
      value_hl = "PiAgentMuted",
    },
  }, {
    title = "Estado · " .. chat.title(),
    icon = "status",
  })
end

--- Structured keyboard cheatsheet rows localized in the active language.
--- @return table[]
function M.cheatsheet_rows()
  local p = (config.current.keys and config.current.keys.prefix) or "<leader>a"
  local cursor_key = ((config.current.inline_edit and config.current.inline_edit.keymap) or "<C-i>")
  local fim_km = (config.current.completion and config.current.completion.keymap) or {}
  local nes_km = (config.current.nes and config.current.nes.keymap) or {}

  return {
    {
      icon = "menu",
      label = i18n.t("cs_quick_menu"),
      value = (key_hint("menu") or (p .. "<Space>")) .. " · :Pi",
      value_hl = "PiAgentKey",
    },
    {
      icon = "ask",
      label = i18n.t("cs_side_chat"),
      value = (key_hint("chat") or (p .. "C")) .. " · :PiChat",
      value_hl = "PiAgentKey",
    },
    {
      icon = "edit",
      label = i18n.t("cs_at_cursor"),
      value = (key_hint("cursor") or (p .. "a")) .. " · " .. tostring(cursor_key),
      value_hl = "PiAgentKey",
    },
    {
      icon = "completion",
      label = i18n.t("cs_fim_accept"),
      value = string.format("%s · %s · %s", fim_km.accept or "<Tab>", fim_km.accept_word or "<C-Right>", fim_km.dismiss or "<C-e>"),
      value_hl = "PiAgentKey",
    },
    {
      icon = "send",
      label = i18n.t("cs_nes"),
      value = tostring(nes_km.jump_apply or "<M-n>"),
      value_hl = "PiAgentKey",
    },
    {
      icon = "check",
      label = i18n.t("cs_hunks"),
      value = "ga · gr · :AgentAccept / :AgentReject",
      value_hl = "PiAgentKey",
    },
    {
      icon = "agent",
      label = i18n.t("cs_tui"),
      value = key_hint("toggle") or (p .. "t"),
      value_hl = "PiAgentKey",
    },
    {
      icon = "completion",
      label = i18n.t("cs_fim_toggle"),
      value = key_hint("complete") or (p .. "i"),
      value_hl = "PiAgentKey",
    },
    {
      icon = "model",
      label = i18n.t("cs_model_think"),
      value = (key_hint("models") or (p .. "m")) .. " · " .. (key_hint("thinking") or (p .. "h")),
      value_hl = "PiAgentKey",
    },
    {
      icon = "cancel",
      label = i18n.t("cs_abort"),
      value = "<Esc> · " .. (key_hint("abort") or (p .. "x")) .. " · :PiAbort",
      value_hl = "PiAgentKey",
    },
    {
      icon = "lang",
      label = i18n.t("cs_chat_slash"),
      value = "/model · /thinking · /session · /lang",
      value_hl = "PiAgentActive",
    },
  }
end

--- Display the floating Keyboard Cheatsheet card.
function M.cheatsheet()
  ui.card(M.cheatsheet_rows(), {
    title = i18n.t("cheatsheet_title"),
    icon = "keyboard",
  })
end

--- Build localized Quick Action Palette items.
--- @return table[]
function M.menu_items()
  local sel = agents.selection()
  local model_short = chat.active_model_short()
  local think_lvl = (sel.thinking and sel.thinking ~= "") and sel.thinking or "off"
  local chat_name = chat.title()

  local tui_label = terminal.is_visible() and i18n.t("menu_tui_hide")
    or (terminal.is_running() and i18n.t("menu_tui_show") or i18n.t("menu_tui_open"))

  local items = {
    {
      id = "chat",
      label = chat.is_open() and i18n.t("menu_chat_close", chat_name) or i18n.t("menu_chat_open", chat_name),
      icon = "ask",
      hint = key_hint("chat") or ":Pi chat",
      hint_hl = "PiAgentKey",
      run = chat.toggle,
    },
    {
      id = "cursor",
      label = i18n.t("menu_cursor"),
      icon = "edit",
      hint = (key_hint("cursor") or "<C-i>"),
      hint_hl = "PiAgentKey",
      run = function()
        inline_edit.prompt()
      end,
    },
    {
      id = "tui",
      label = tui_label,
      icon = "agent",
      hint = key_hint("toggle"),
      hint_hl = "PiAgentKey",
      run = M.toggle_tui,
    },
    {
      id = "fim",
      label = config.current.completion.enabled and i18n.t("menu_fim_pause") or i18n.t("menu_fim_enable"),
      icon = "completion",
      hint = key_hint("complete"),
      hint_hl = "PiAgentKey",
      run = completion.toggle,
    },
    {
      id = "models",
      label = i18n.t("menu_model"),
      icon = "model",
      hint = model_short .. (key_hint("models") and ("  " .. key_hint("models")) or ""),
      run = function()
        providers.select_model()
      end,
    },
    {
      id = "thinking",
      label = i18n.t("menu_thinking"),
      icon_raw = icons.thinking_level(think_lvl),
      hint = think_lvl .. (key_hint("thinking") and ("  " .. key_hint("thinking")) or ""),
      run = function()
        providers.select_thinking()
      end,
    },
    {
      id = "resume",
      label = i18n.t("menu_resume"),
      icon = "resume",
      hint = key_hint("resume"),
      hint_hl = "PiAgentKey",
      run = M.resume_session,
    },
    {
      id = "providers",
      label = i18n.t("menu_providers"),
      icon = "providers",
      hint = key_hint("providers"),
      hint_hl = "PiAgentKey",
      run = providers.manage,
    },
    {
      id = "cheatsheet",
      label = i18n.t("menu_cheatsheet"),
      icon = "keyboard",
      hint = "?  " .. (key_hint("cheatsheet") or ":Pi keys"),
      hint_hl = "PiAgentKey",
      run = M.cheatsheet,
    },
    {
      id = "lang",
      label = i18n.t("menu_lang"),
      icon = "lang",
      hint = i18n.current_label() .. "  " .. (key_hint("lang") or ":Pi lang"),
      run = function()
        i18n.select_language()
      end,
    },
    {
      id = "status",
      label = i18n.t("menu_status"),
      icon = "status",
      hint = key_hint("status"),
      hint_hl = "PiAgentKey",
      run = M.status,
    },
  }

  if terminal.is_running() then
    table.insert(items, {
      id = "reset_tui",
      label = i18n.t("menu_reset_tui"),
      icon = "reset",
      hint = ":Pi reset",
      run = M.reset_tui,
    })
  end

  return items
end

--- Quick Action Palette (:Pi with no arguments or <leader>a<Space>).
function M.menu()
  ui.select(M.menu_items(), {
    title = chat.title(),
    icon = "agent",
    extra_keys = {
      ["?"] = M.cheatsheet,
    },
  }, function(choice)
    if choice and choice.run then
      choice.run()
    end
  end)
end

local subcommands = {
  "menu",
  "chat",
  "cursor",
  "abort",
  "keys",
  "lang",
  "toggle",
  "complete",
  "nes",
  "mcp",
  "open",
  "send",
  "models",
  "thinking",
  "providers",
  "resume",
  "status",
  "reset",
}

local function dispatch_pi(cmd)
  local raw = vim.trim(cmd.args or "")
  if cmd.range and cmd.range > 0 then
    if raw == "" or raw:match("^cursor%f[%A]") then
      local rest = vim.trim(raw:gsub("^cursor%s*", ""))
      inline_edit.prompt({
        args = rest ~= "" and rest or nil,
        range = cmd.range,
        line1 = cmd.line1,
        line2 = cmd.line2,
      })
      return
    elseif raw:match("^send%f[%A]") then
      local rest = vim.trim(raw:gsub("^send%s*", ""))
      M.send_selection("auto", rest ~= "" and rest or nil)
      return
    end
  end

  if raw == "" or raw == "menu" then
    M.menu()
    return
  end

  local sub, rest = raw:match("^(%S+)%s*(.*)$")
  rest = vim.trim(rest or "")

  if sub == "toggle" then
    M.toggle_tui()
  elseif sub == "chat" then
    if rest == "open" then
      chat.open()
    elseif rest == "close" then
      chat.close()
    elseif rest == "reset" then
      chat.reset()
    elseif rest == "stop" then
      chat.stop()
    elseif rest ~= "" then
      chat.open({ focus = false })
      chat.send(rest)
    else
      chat.toggle()
    end
  elseif sub == "cursor" or sub == "write" or sub == "edit" then
    inline_edit.prompt(rest ~= "" and { args = rest } or nil)
  elseif sub == "abort" or sub == "stop" or sub == "cancel" then
    M.abort({ flush = (rest == "flush") })
  elseif sub == "keys" or sub == "cheatsheet" or sub == "help" then
    M.cheatsheet()
  elseif sub == "lang" or sub == "language" or sub == "idioma" then
    if rest ~= "" then
      if i18n.set_lang(rest) then
        ui.echo("check", i18n.t("lang_updated", i18n.current_label()), "PiAgentActive")
      else
        i18n.select_language()
      end
    else
      i18n.select_language()
    end
  elseif sub == "complete" or sub == "fim" then
    if rest == "on" then
      completion.enable()
    elseif rest == "off" then
      completion.disable()
    elseif rest == "trigger" then
      completion.trigger({ immediate = true, force = true })
    else
      completion.toggle()
    end
  elseif sub == "nes" then
    if rest == "apply" then
      nes.jump_and_apply()
    elseif rest == "dismiss" then
      nes.dismiss()
    elseif rest == "trigger" then
      nes.trigger({ immediate = true, force = true })
    else
      nes.toggle()
    end
  elseif sub == "open" then
    local extra = rest ~= "" and vim.split(rest, " ", { trimempty = true }) or nil
    M.open_tui(extra)
  elseif sub == "send" then
    M.send_selection("auto", rest ~= "" and rest or nil)
  elseif sub == "models" or sub == "model" then
    providers.select_model(rest == "refresh")
  elseif sub == "mcp" then
    mcp.show_status()
  elseif sub == "thinking" then
    if rest ~= "" then
      agents.set_thinking(rest)
      chat.refresh_header()
      ui.echo(nil, icons.thinking_prefix(rest) .. "Thinking: " .. rest)
    else
      providers.select_thinking()
    end
  elseif sub == "providers" or sub == "provider" then
    providers.manage()
  elseif sub == "resume" then
    M.resume_session()
  elseif sub == "status" then
    M.status()
  elseif sub == "reset" then
    M.reset_tui()
  else
    M.open_tui(vim.split(raw, " ", { trimempty = true }))
  end
end

function M.setup()
  vim.api.nvim_create_user_command("Pi", dispatch_pi, {
    nargs = "*",
    range = true,
    desc = "pi-agent unified command (:Pi [chat|cursor|toggle|complete|nes|models|thinking|providers|resume|status|mcp])",
    complete = function(arg_lead, cmd_line)
      local parts = vim.split(cmd_line, "%s+", { trimempty = true })
      local typing_sub = (#parts == 1 and cmd_line:match("%s$")) or (#parts == 2 and not cmd_line:match("%s$"))
      if not typing_sub then
        if parts[2] == "thinking" then
          return vim.tbl_filter(function(l)
            return l:find(arg_lead, 1, true) == 1
          end, { "off", "minimal", "low", "medium", "high", "xhigh" })
        elseif parts[2] == "complete" then
          return vim.tbl_filter(function(l)
            return l:find(arg_lead, 1, true) == 1
          end, { "toggle", "on", "off", "trigger" })
        elseif parts[2] == "lang" then
          local codes = { "auto" }
          for _, l in ipairs(i18n.languages()) do
            table.insert(codes, l.code)
          end
          return vim.tbl_filter(function(c)
            return c:find(arg_lead, 1, true) == 1
          end, codes)
        end
        return {}
      end
      return vim.tbl_filter(function(s)
        return s:find(arg_lead, 1, true) == 1
      end, subcommands)
    end,
  })

  vim.api.nvim_create_user_command("PiAgent", function(cmd)
    local extra = (cmd.args and cmd.args ~= "") and vim.split(cmd.args, " ", { trimempty = true }) or {}
    M.open_tui(extra)
  end, { nargs = "*", desc = "Open the pi-agent TUI (extra args passed to the backend)" })

  vim.api.nvim_create_user_command("PiAgentToggle", function()
    M.toggle_tui()
  end, { desc = "Toggle the pi-agent TUI" })

  vim.api.nvim_create_user_command("PiAgentResume", function()
    M.resume_session()
  end, { desc = "Resume a pi-agent session" })

  vim.api.nvim_create_user_command("PiAgentModels", function()
    providers.select_model()
  end, { desc = "Select the active model" })

  vim.api.nvim_create_user_command("PiAgentThinking", function()
    providers.select_thinking()
  end, { desc = "Select the thinking level" })

  vim.api.nvim_create_user_command("PiAgentProviders", function()
    providers.manage()
  end, { desc = "Manage providers and external models" })

  vim.api.nvim_create_user_command("PiAgentStatus", function()
    M.status()
  end, { desc = "Show detected backends and active selection" })

  vim.api.nvim_create_user_command("PiCompleteToggle", function()
    completion.toggle()
  end, { desc = "Toggle Copilot-style inline ghost-text completion" })

  vim.api.nvim_create_user_command("PiAbort", function(cmd)
    local arg = vim.trim(cmd.args or "")
    M.abort({ flush = (arg == "flush") })
  end, {
    nargs = "?",
    complete = function()
      return { "flush" }
    end,
    desc = "Abort active AI request/spinner/typewriter cleanly (or `:PiAbort flush` to dump queued text)",
  })
end

return M
