-- Adaptive minimalist floating-window theme.
-- Default preset ("auto") links to standard Neovim highlight groups so floats
-- blend naturally with any system/editor colorscheme (dark or light).
-- Optional preset ("rose") preserves the Gentle-shell pink aesthetic.
local config = require("pi_agent.config")

local M = {}

local rose_palette = {
  bg = "#100A0F",
  selection_bg = "#24111B",
  border = "#F095C8",
  active_pink = "#FFB1DD",
  soft_rose = "#C48FA8",
  text = "#F6EFF3",
  ok = "#9FE8C3",
}

M.winhighlight = table.concat({
  "Normal:PiAgentFloatNormal",
  "NormalFloat:PiAgentFloatNormal",
  "FloatBorder:PiAgentFloatBorder",
  "FloatTitle:PiAgentFloatTitle",
  "FloatFooter:PiAgentFloatFooter",
  "CursorLine:PiAgentCursorLine",
}, ",")

function M.get_winhighlight()
  if not config.current.theme.enabled then
    return ""
  end
  return M.winhighlight
end

local function apply_auto()
  local ok_c, comment_hl = pcall(vim.api.nvim_get_hl, 0, { name = "Comment", link = false })
  local ghost_fg = (ok_c and comment_hl and comment_hl.fg) or "#7f848e"

  vim.api.nvim_set_hl(0, "PiAgentFloatNormal", { link = "NormalFloat" })
  vim.api.nvim_set_hl(0, "PiAgentFloatBorder", { link = "FloatBorder" })
  vim.api.nvim_set_hl(0, "PiAgentFloatTitle", { link = "FloatTitle" })
  vim.api.nvim_set_hl(0, "PiAgentFloatFooter", { link = "Comment" })
  vim.api.nvim_set_hl(0, "PiAgentCursorLine", { link = "CursorLine" })
  vim.api.nvim_set_hl(0, "PiAgentIcon", { link = "Special" })
  vim.api.nvim_set_hl(0, "PiAgentActive", { link = "DiagnosticOk" })
  vim.api.nvim_set_hl(0, "PiAgentMuted", { link = "Comment" })
  vim.api.nvim_set_hl(0, "PiAgentKey", { link = "Identifier" })
  vim.api.nvim_set_hl(0, "PiGhostText", { fg = ghost_fg, italic = true })
  vim.api.nvim_set_hl(0, "PiAgentGhostText", { link = "PiGhostText" })
  vim.api.nvim_set_hl(0, "PiAgentSpinner", { link = "DiagnosticInfo" })
  vim.api.nvim_set_hl(0, "PiAgentTypewriterLine", { link = "DiffAdd" })
  vim.api.nvim_set_hl(0, "PiAgentNesSign", { link = "DiagnosticHint" })
  vim.api.nvim_set_hl(0, "PiAgentNesVirt", { link = "DiagnosticHint" })
end

local function apply_rose()
  vim.api.nvim_set_hl(0, "PiAgentFloatNormal", { bg = rose_palette.bg, fg = rose_palette.text })
  vim.api.nvim_set_hl(0, "PiAgentFloatBorder", { bg = rose_palette.bg, fg = rose_palette.border })
  vim.api.nvim_set_hl(0, "PiAgentFloatTitle", { bg = rose_palette.bg, fg = rose_palette.active_pink, bold = true })
  vim.api.nvim_set_hl(0, "PiAgentFloatFooter", { bg = rose_palette.bg, fg = rose_palette.soft_rose })
  vim.api.nvim_set_hl(0, "PiAgentCursorLine", { bg = rose_palette.selection_bg })
  vim.api.nvim_set_hl(0, "PiAgentIcon", { fg = rose_palette.border })
  vim.api.nvim_set_hl(0, "PiAgentActive", { fg = rose_palette.ok, bold = true })
  vim.api.nvim_set_hl(0, "PiAgentMuted", { fg = rose_palette.soft_rose })
  vim.api.nvim_set_hl(0, "PiAgentKey", { fg = rose_palette.active_pink })
  vim.api.nvim_set_hl(0, "PiGhostText", { fg = "#8C6378", italic = true })
  vim.api.nvim_set_hl(0, "PiAgentGhostText", { link = "PiGhostText" })
  vim.api.nvim_set_hl(0, "PiAgentSpinner", { fg = rose_palette.soft_rose, italic = true })
  vim.api.nvim_set_hl(0, "PiAgentTypewriterLine", { bg = rose_palette.selection_bg })
  vim.api.nvim_set_hl(0, "PiAgentNesSign", { fg = rose_palette.active_pink, bold = true })
  vim.api.nvim_set_hl(0, "PiAgentNesVirt", { fg = rose_palette.soft_rose, italic = true })
end

function M.apply()
  -- Ensure nvim-notify always has a valid RGB NotifyBackground even when
  -- transparency plugins (e.g. transparent.nvim) clear Normal's background.
  local ok_nb, nb = pcall(vim.api.nvim_get_hl, 0, { name = "NotifyBackground", link = false })
  if not ok_nb or not nb or nb.bg == nil then
    local fallback_bg = (vim.o.background == "light") and "#ffffff" or "#000000"
    vim.api.nvim_set_hl(0, "NotifyBackground", { bg = fallback_bg })
  end

  if not config.current.theme.enabled then
    return
  end
  if config.current.theme.preset == "rose" then
    apply_rose()
  else
    apply_auto()
  end
end

function M.setup()
  M.apply()
  if not config.current.theme.enabled then
    return
  end
  local group = vim.api.nvim_create_augroup("PiAgentTheme", { clear = true })
  vim.api.nvim_create_autocmd({ "ColorScheme", "VimEnter" }, {
    group = group,
    callback = function()
      vim.schedule(M.apply)
    end,
  })
  vim.api.nvim_create_autocmd("BufWinEnter", {
    group = group,
    pattern = "pi-session://*",
    callback = function(ev)
      local win = vim.fn.bufwinid(ev.buf)
      if win ~= -1 and vim.api.nvim_win_is_valid(win) then
        vim.wo[win].winhighlight = M.get_winhighlight()
      end
    end,
  })
end

return M
