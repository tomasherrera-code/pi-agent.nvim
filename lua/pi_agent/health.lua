-- Native `:checkhealth pi_agent` diagnostics.
local config = require("pi_agent.config")
local agents = require("pi_agent.agents")
local terminal = require("pi_agent.terminal")

local M = {}

local h = vim.health or {}
local start = h.start or h.report_start
local ok = h.ok or h.report_ok
local warn = h.warn or h.report_warn
local info = h.info or h.report_info

function M.check()
  start("pi-agent.nvim")

  if vim.fn.has("nvim-0.10") == 1 then
    ok("Neovim >= 0.10 (" .. tostring(vim.version().major) .. "." .. tostring(vim.version().minor) .. ")")
  else
    warn("Neovim < 0.10 detected; floating window titles/footers and vim.system require 0.10+")
  end

  if vim.fn.executable("curl") == 1 then
    ok("curl found (" .. vim.fn.exepath("curl") .. ") — SSE streaming enabled")
  else
    warn("curl not found on $PATH — inline FIM SSE streaming requires curl")
  end

  if vim.fn.executable("rg") == 1 then
    ok("ripgrep (rg) found (" .. vim.fn.exepath("rg") .. ")")
  else
    info("ripgrep (rg) not found (optional until Phase 3 agent grep_search)")
  end

  local ccfg = config.current.completion or {}
  info(
    string.format(
      "Inline FIM completion: enabled=%s, provider=%s, model=%s, debounce=%dms",
      tostring(ccfg.enabled),
      tostring(ccfg.provider or "auto"),
      tostring(ccfg.model or "provider-default"),
      tonumber(ccfg.debounce_ms or 180)
    )
  )

  local detected = agents.detect()
  local active = agents.active()
  if active then
    ok("Active backend: " .. active.name .. " (" .. active.path .. ")")
    for _, b in ipairs(detected) do
      info("Detected backend: " .. b.name .. " -> " .. b.path .. (b.forced and " [forced]" or ""))
    end
  else
    warn(
      "No agent backend found on $PATH (probed: "
        .. table.concat(config.current.agents.binaries or {}, ", ")
        .. ")"
    )
  end

  local sel = agents.selection()
  local model_label = (sel.model and sel.model ~= "")
      and ((sel.provider and sel.provider ~= "" and (sel.provider .. "/") or "") .. sel.model)
    or "default"
  info(
    string.format(
      "Selection (%s): model=%s, thinking=%s",
      sel.source,
      model_label,
      tostring(sel.thinking or "off")
    )
  )

  info(
    string.format(
      "UI: theme=%s (enabled=%s), icons=%s, terminal=%s (%s), session_running=%s",
      tostring(config.current.theme.preset),
      tostring(config.current.theme.enabled),
      tostring(config.current.ui.icons),
      tostring(config.current.terminal.provider),
      tostring(config.current.terminal.layout),
      tostring(terminal.is_running())
    )
  )

  if agents.has_pi_nvim() then
    ok("Optional pablopunk/pi.nvim: installed (inline requests enabled)")
  else
    info("Optional pablopunk/pi.nvim: not installed (using native TUI buffer/selection workflows)")
  end

  if agents.has_snacks() then
    ok("Optional folke/snacks.nvim: installed")
  else
    info("Optional folke/snacks.nvim: not installed (using native persistent floating terminal)")
  end
end

return M
