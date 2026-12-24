-- User commands and the ask/selection actions, ported from the Gentle-shell.lua reference.
local agents = require("pi_agent.agents")
local terminal = require("pi_agent.terminal")
local input = require("pi_agent.input")
local providers = require("pi_agent.providers")

local M = {}

local function notify_no_pi_nvim()
  vim.notify(
    "pi-agent: esta función requiere el plugin pablopunk/pi.nvim (no instalado)",
    vim.log.levels.ERROR
  )
end

local function require_file_buffer()
  local bufnr = vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_get_name(bufnr):find("%S") then
    vim.notify("pi-agent: requiere un buffer asociado a un archivo", vim.log.levels.ERROR)
    return nil
  end
  return bufnr
end

local function buffer_filename(bufnr)
  return vim.fn.fnamemodify(vim.api.nvim_buf_get_name(bufnr), ":t")
end

--- Run an inline pi.run request when pi.nvim is available.
local function run_inline(bufnr, prompt, build_context)
  if not agents.has_pi_nvim() then
    notify_no_pi_nvim()
    return
  end
  local pi = require("pi")
  pi.run({
    message = prompt,
    bufnr = bufnr,
    build_context = build_context,
  })
end

--- Ask the agent about the current buffer (inline via pi.nvim, TUI fallback).
function M.ask_buffer(prompt)
  local bufnr = require_file_buffer()
  if not bufnr then
    return
  end
  local filename = buffer_filename(bufnr)

  local function launch(text)
    if agents.has_pi_nvim() then
      local context = require("pi.context")
      local ok, pi_config = pcall(require, "pi.config")
      local cfg = ok and pi_config.get() or nil
      run_inline(bufnr, text, function()
        return context.get_buffer_context(bufnr, cfg)
      end)
    else
      -- Fallback: send through the TUI backend with a file reference.
      local full = text .. "\n\nContexto: archivo " .. vim.api.nvim_buf_get_name(bufnr)
      terminal.open(agents.cmd({ "--", full }), "pi-agent · " .. filename, false)
    end
  end

  if prompt and prompt ~= "" then
    launch(prompt)
    return
  end

  input.prompt({ title = "Preguntar (" .. filename .. ")" }, launch)
end

--- Send the visual selection plus a prompt (inline or TUI).
function M.send_selection(target)
  if not agents.has_pi_nvim() then
    notify_no_pi_nvim()
    return
  end
  local bufnr = require_file_buffer()
  if not bufnr then
    return
  end

  local context = require("pi.context")
  local ok, pi_config = pcall(require, "pi.config")
  local cfg = ok and pi_config.get() or nil

  local range = context.get_visual_selection_range()
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "n", false)

  local filename = buffer_filename(bufnr)
  local range_label = range and string.format("%s L%d:%d", filename, range.start, range["end"]) or filename
  local suffix = target == "tui" and " · TUI" or " · inline"

  input.prompt({ title = "Selección (" .. range_label .. ")" .. suffix }, function(prompt)
    if target == "tui" then
      local visual_ctx = context.get_visual_context(bufnr, cfg, range)
      local full_message = prompt .. "\n\nContexto:\n" .. visual_ctx
      terminal.open(agents.cmd({ "--", full_message }), "pi-agent · " .. range_label, false)
    else
      run_inline(bufnr, prompt, function()
        return context.get_visual_context(bufnr, cfg, range)
      end)
    end
  end)
end

function M.toggle_tui()
  terminal.open(agents.cmd(), "pi-agent", true)
end

function M.resume_session()
  terminal.open(agents.cmd({ "--resume" }), "Reanudar sesión", false)
end

function M.continue_last_session()
  terminal.open(agents.cmd({ "--continue" }), "Continuar última sesión", false)
end

function M.cancel()
  if agents.has_pi_nvim() then
    require("pi").cancel()
  else
    vim.notify("pi-agent: sin petición activa (pi.nvim no instalado)", vim.log.levels.WARN)
  end
end

function M.toggle_session()
  if agents.has_pi_nvim() then
    require("pi").toggle_session()
  else
    vim.notify("pi-agent: pi.nvim no instalado", vim.log.levels.WARN)
  end
end

function M.show_log()
  if agents.has_pi_nvim() then
    require("pi").show_log()
  else
    vim.notify("pi-agent: pi.nvim no instalado", vim.log.levels.WARN)
  end
end

function M.status()
  local detected = agents.detect()
  local active = agents.active()
  local sel = agents.selection()
  local lines = {
    "Backends detectados: " .. (#detected > 0 and table.concat(vim.tbl_map(function(d)
      return d.name .. (d.forced and " (forced)" or "")
    end, detected), ", ") or "ninguno"),
    "Backend activo: " .. (active and (active.name .. " -> " .. active.path) or "ninguno"),
    "pi.nvim instalado: " .. (agents.has_pi_nvim() and "sí" or "no"),
    "Modelo: " .. tostring(sel.provider or "?") .. "/" .. tostring(sel.model or "default"),
    "Thinking: " .. tostring(sel.thinking or "off"),
    "Estado desde: " .. sel.source,
  }
  vim.notify(table.concat(lines, "\n"), vim.log.levels.INFO, { title = "pi-agent status", width = 80 })
end

function M.setup()
  vim.api.nvim_create_user_command("PiAgent", function(cmd)
    local extra = {}
    if cmd.args and cmd.args ~= "" then
      extra = vim.split(cmd.args, " ", { trimempty = true })
    end
    terminal.open(agents.cmd(extra), "pi-agent", false)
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
end

return M