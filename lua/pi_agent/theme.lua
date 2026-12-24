-- Pink floating-window theme, ported from the Gentle-shell.lua reference.
local config = require("pi_agent.config")

local M = {}

local palette = {
  bg = "#100A0F",
  title_bg = "#2A1523",
  selection_bg = "#28121E",
  border = "#F095C8",
  active_pink = "#FFB1DD",
  soft_rose = "#D7A0B8",
  text = "#F6EFF3",
}

M.winhighlight = table.concat({
  "Normal:PiAgentFloatNormal",
  "NormalFloat:PiAgentFloatNormal",
  "FloatBorder:PiAgentFloatBorder",
  "FloatTitle:PiAgentFloatTitle",
  "FloatFooter:PiAgentFloatFooter",
  "CursorLine:PiAgentCursorLine",
}, ",")

function M.apply()
  vim.api.nvim_set_hl(0, "PiAgentFloatNormal", { bg = palette.bg, fg = palette.text })
  vim.api.nvim_set_hl(0, "PiAgentFloatBorder", { bg = palette.bg, fg = palette.border })
  vim.api.nvim_set_hl(0, "PiAgentFloatTitle", { bg = palette.title_bg, fg = palette.active_pink, bold = true })
  vim.api.nvim_set_hl(0, "PiAgentFloatFooter", { bg = palette.bg, fg = palette.soft_rose, italic = true })
  vim.api.nvim_set_hl(0, "PiAgentCursorLine", { bg = palette.selection_bg })
  vim.api.nvim_set_hl(0, "PiAgentIcon", { fg = palette.border })
end

function M.setup()
  if not config.current.theme.enabled then
    return
  end
  M.apply()
  local group = vim.api.nvim_create_augroup("PiAgentTheme", { clear = true })
  vim.api.nvim_create_autocmd("ColorScheme", {
    group = group,
    callback = M.apply,
  })
  vim.api.nvim_create_autocmd("BufWinEnter", {
    group = group,
    pattern = "pi-session://*",
    callback = function(ev)
      local win = vim.fn.bufwinid(ev.buf)
      if win ~= -1 and vim.api.nvim_win_is_valid(win) then
        vim.wo[win].winhighlight = M.winhighlight
      end
    end,
  })
end

return M