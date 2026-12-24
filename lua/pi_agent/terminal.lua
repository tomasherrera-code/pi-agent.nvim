-- Floating/bottom terminal opener, ported from the Gentle-shell.lua reference.
-- Uses snacks.nvim terminal when available, falls back to a botright split.
local config = require("pi_agent.config")
local theme = require("pi_agent.theme")

local M = {}

local function win_opts(title)
  local t = config.current.terminal
  return {
    position = "float",
    border = t.border,
    width = t.width,
    height = t.height,
    title = title and (" 󰚩 " .. title .. " ") or " 󰚩 pi-agent ",
    title_pos = "center",
    footer = " pi-agent.nvim ",
    footer_pos = "right",
    wo = {
      winhighlight = theme.winhighlight,
    },
  }
end

--- Open a terminal running cmd.
--- @param cmd string[] command argv
--- @param title string|nil float title
--- @param toggle boolean|nil toggle when snacks.terminal is used
function M.open(cmd, title, toggle)
  theme.apply()
  local ok_snacks, snacks = pcall(require, "snacks")
  if ok_snacks and snacks.terminal then
    local opts = { win = win_opts(title) }
    if toggle then
      snacks.terminal.toggle(cmd, opts)
    else
      snacks.terminal(cmd, opts)
    end
    return
  end

  vim.cmd("botright split")
  local win = vim.api.nvim_get_current_win()
  vim.wo[win].winhighlight = theme.winhighlight
  vim.fn.termopen(cmd)
  vim.cmd("startinsert")
end

return M