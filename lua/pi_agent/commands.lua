-- User commands, quick action palette, buffer/selection workflows, and status card.
local config = require("pi_agent.config")
local agents = require("pi_agent.agents")
local terminal = require("pi_agent.terminal")
local input = require("pi_agent.ui.input")
local providers = require("pi_agent.providers")
local context = require("pi_agent.context")
local completion = require("pi_agent.completion")
local nes = require("pi_agent.nes")
local chat = require("pi_agent.chat")
local mcp = require("pi_agent.mcp")
local icons = require("pi_agent.icons")
local ui = require("pi_agent.ui")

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

--- Ask the agent about the current buffer (inline via pi.nvim when installed, else live TUI).
--- @param prompt string|nil
function M.ask_buffer(prompt)
  local bufnr = vim.api.nvim_get_current_buf()
  local name = vim.api.nvim_buf_get_name(bufnr)
  if name == "" then
    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    if vim.trim(table.concat(lines, "\n")) == "" then
      ui.notify("El buffer actual está vacío", vim.log.levels.WARN, "ask")
      return
    end
  end

  local filename = context.filename(bufnr)

  local function launch(text)
    if agents.has_pi_nvim() and name ~= "" then
      local pi_ctx = require("pi.context")
      local ok, pi_config = pcall(require, "pi.config")
      local cfg = ok and pi_config.get() or nil
      run_inline(bufnr, text, function()
        return pi_ctx.get_buffer_context(bufnr, cfg)
      end)
      return
    end

    local formatted, rel = context.format_buffer_prompt(bufnr, text)
    local extra = rel and { "--", "@" .. rel, text } or { "--", formatted }
    terminal.send_or_open(formatted, agents.cmd(extra), "pi · " .. filename)
  end

  if prompt and vim.trim(prompt) ~= "" then
    launch(vim.trim(prompt))
    return
  end

  input.prompt({
    icon = "ask",
    title = "Preguntar · " .. filename,
  }, launch)
end

--- Send visual selection + prompt to inline (when pi.nvim installed) or directly to the TUI.
--- Works natively without pablopunk/pi.nvim.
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

function M.continue_last_session()
  terminal.open(agents.cmd({ "--continue" }), "pi · continuar", false, { replace = true })
end

function M.cancel()
  if agents.has_pi_nvim() then
    require("pi").cancel()
  else
    ui.notify("Requiere pablopunk/pi.nvim", vim.log.levels.WARN, "cancel")
  end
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
    or "default del backend"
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
      label = "Backend activo",
      value = active and (active.name .. "  (" .. vim.fn.fnamemodify(active.path, ":~") .. ")") or "no detectado",
      value_hl = active and "PiAgentActive" or "DiagnosticWarn",
    },
    {
      icon = "completion",
      label = "Autocompletado inline",
      value = (config.current.completion.enabled and (icons.prefix("active") .. "activo") or (icons.prefix("inactive") .. "pausado"))
        .. " · "
        .. tostring(config.current.completion.provider or "auto"),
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
      label = "Modelo",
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
    title = "Estado · pi-agent",
    icon = "status",
  })
end

--- Quick Action Palette (:Pi with no arguments or <leader>a<Space>).
function M.menu()
  local sel = agents.selection()
  local model_short = (sel.model and sel.model ~= "") and sel.model or "default"
  local think_lvl = (sel.thinking and sel.thinking ~= "") and sel.thinking or "off"

  local items = {
    {
      label = chat.is_open() and "Cerrar Copilot Chat lateral" or "Abrir Copilot Chat al lado del código",
      icon = "ask",
      hint = key_hint("chat") or ":Pi chat",
      hint_hl = "PiAgentKey",
      run = chat.toggle,
    },
    {
      label = terminal.is_visible() and "Ocultar terminal" or (terminal.is_running() and "Mostrar terminal" or "Abrir terminal"),
      icon = "agent",
      hint = key_hint("toggle"),
      hint_hl = "PiAgentKey",
      run = M.toggle_tui,
    },
    {
      label = "Preguntar sobre este archivo",
      icon = "ask",
      hint = key_hint("ask"),
      hint_hl = "PiAgentKey",
      run = function() M.ask_buffer() end,
    },
    {
      label = config.current.completion.enabled and "Pausar autocompletado inline" or "Activar autocompletado inline",
      icon = "completion",
      hint = key_hint("complete"),
      hint_hl = "PiAgentKey",
      run = completion.toggle,
    },
    {
      label = "Cambiar modelo (TUI)",
      icon = "model",
      hint = model_short .. (key_hint("models") and ("  " .. key_hint("models")) or ""),
      run = function() providers.select_model() end,
    },
    {
      label = "Enrutamiento Multi-Modelo (FIM / NES / Chat)",
      icon = "model",
      hint = key_hint("router") or ":Pi router",
      hint_hl = "PiAgentKey",
      run = providers.select_role_model,
    },
    {
      label = "Nivel de thinking",
      icon_raw = icons.thinking_level(think_lvl),
      hint = think_lvl .. (key_hint("thinking") and ("  " .. key_hint("thinking")) or ""),
      run = providers.select_thinking,
    },
    {
      label = "Reanudar sesión anterior",
      icon = "resume",
      hint = key_hint("resume"),
      hint_hl = "PiAgentKey",
      run = M.resume_session,
    },
    {
      label = "Continuar última sesión",
      icon = "continue",
      hint = key_hint("continue"),
      hint_hl = "PiAgentKey",
      run = M.continue_last_session,
    },
    {
      label = "Proveedores y modelos locales",
      icon = "providers",
      hint = key_hint("providers"),
      hint_hl = "PiAgentKey",
      run = providers.manage,
    },
    {
      label = "Estado del agente",
      icon = "status",
      hint = key_hint("status"),
      hint_hl = "PiAgentKey",
      run = M.status,
    },
  }

  if terminal.is_running() then
    table.insert(items, {
      label = "Reiniciar sesión de terminal",
      icon = "reset",
      hint = ":Pi reset",
      run = M.reset_tui,
    })
  end

  ui.select(items, {
    title = "pi-agent",
    icon = "agent",
  }, function(choice)
    if choice and choice.run then
      choice.run()
    end
  end)
end

local subcommands = {
  "menu",
  "chat",
  "toggle",
  "complete",
  "nes",
  "router",
  "mcp",
  "open",
  "ask",
  "send",
  "models",
  "thinking",
  "providers",
  "resume",
  "continue",
  "status",
  "reset",
}

local function dispatch_pi(cmd)
  local raw = vim.trim(cmd.args or "")
  if cmd.range and cmd.range > 0 and (raw == "" or raw:match("^send%f[%A]")) then
    local rest = vim.trim(raw:gsub("^send%s*", ""))
    M.send_selection("auto", rest ~= "" and rest or nil)
    return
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
  elseif sub == "ask" then
    M.ask_buffer(rest ~= "" and rest or nil)
  elseif sub == "send" then
    M.send_selection("auto", rest ~= "" and rest or nil)
  elseif sub == "models" or sub == "model" then
    providers.select_model(rest == "refresh")
  elseif sub == "router" then
    providers.select_role_model()
  elseif sub == "mcp" then
    mcp.show_status()
  elseif sub == "thinking" then
    if rest ~= "" then
      agents.set_thinking(rest)
      ui.echo(nil, icons.thinking_prefix(rest) .. "Thinking: " .. rest)
    else
      providers.select_thinking()
    end
  elseif sub == "providers" or sub == "provider" then
    providers.manage()
  elseif sub == "resume" then
    M.resume_session()
  elseif sub == "continue" then
    M.continue_last_session()
  elseif sub == "status" then
    M.status()
  elseif sub == "reset" then
    M.reset_tui()
  else
    -- Forward unrecognized args directly to the agent TUI.
    M.open_tui(vim.split(raw, " ", { trimempty = true }))
  end
end

function M.setup()
  vim.api.nvim_create_user_command("Pi", dispatch_pi, {
    nargs = "*",
    range = true,
    desc = "pi-agent unified command (:Pi [toggle|ask|send|models|thinking|providers|resume|continue|status|reset])",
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
        end
        return {}
      end
      return vim.tbl_filter(function(s)
        return s:find(arg_lead, 1, true) == 1
      end, subcommands)
    end,
  })

  -- Backward-compatible :PiAgent* commands.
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

  vim.api.nvim_create_user_command("PiAgentContinue", function()
    M.continue_last_session()
  end, { desc = "Continue the last pi-agent session" })

  vim.api.nvim_create_user_command("PiAgentAsk", function(cmd)
    M.ask_buffer(cmd.args)
  end, { nargs = "?", desc = "Ask the agent about the current buffer" })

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
end

return M
