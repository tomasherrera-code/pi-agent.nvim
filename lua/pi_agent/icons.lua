-- Semantic Nerd Font icons matched to each plugin action, capability, and level.
local config = require("pi_agent.config")

local M = {}

local palette = {
  agent = "󰚩",
  completion = "󱜙",
  menu = "󰍜",
  terminal = "",
  ask = "󰭹",
  selection = "󰒅",
  send = "󰁔",
  resume = "󰦛",
  reset = "󰑓",
  model = "󰘦",
  thinking = "󰧑",
  vision = "󰋩",
  providers = "󰌆",
  auth = "󰌆",
  oauth = "󰖟",
  api_key = "󰌋",
  add = "󰐕",
  edit = "󰏫",
  refresh = "󰑐",
  default = "󰒓",
  local_ai = "󰳆",
  server = "󰒋",
  cloud = "󰅟",
  status = "󰓙",
  keyboard = "󰌌",
  lang = "󰗊",
  cancel = "󰜺",
  session = "󰆓",
  log = "󰌱",
  active = "●",
  inactive = "○",
  check = "✓",
}

local thinking_levels = {
  off = "󰤄",
  minimal = "󰌵",
  low = "󰛨",
  medium = "󰧑",
  high = "󰈸",
  xhigh = "󱐋",
}

function M.enabled()
  local ui = config.current and config.current.ui
  return not ui or ui.icons ~= false
end

--- Return the icon for `name`, or "" when icons are disabled.
--- @param name string
--- @return string
function M.get(name)
  if not M.enabled() then
    return ""
  end
  return palette[name] or ""
end

--- Return `<icon> ` when enabled and defined, else `""`.
--- @param name string
--- @return string
function M.prefix(name)
  local ic = M.get(name)
  return ic ~= "" and (ic .. " ") or ""
end

--- Return the icon matching a specific thinking intensity level.
--- @param level string|nil
--- @return string
function M.thinking_level(level)
  if not M.enabled() then
    return ""
  end
  return thinking_levels[level or "off"] or palette.thinking
end

--- Return `<thinking_icon> ` when enabled, else `""`.
--- @param level string|nil
--- @return string
function M.thinking_prefix(level)
  local ic = M.thinking_level(level)
  return ic ~= "" and (ic .. " ") or ""
end

return M
