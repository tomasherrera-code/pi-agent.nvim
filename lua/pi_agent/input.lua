-- Floating prompt input, ported from the Gentle-shell.lua reference (pink_input).
local theme = require("pi_agent.theme")

local M = {}

--- Open a centered floating prompt and call on_submit(text) on <CR>.
--- @param opts table { title = string|nil }
--- @param on_submit fun(text: string)
function M.prompt(opts, on_submit)
  theme.apply()
  opts = opts or {}
  local width = math.min(76, math.max(46, math.floor(vim.o.columns * 0.55)))
  local height = 4
  local row = math.max(1, math.floor((vim.o.lines - height) / 2) - 2)
  local col = math.floor((vim.o.columns - width) / 2)

  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "markdown"

  local title = opts.title or "pi-agent"
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = height,
    row = row,
    col = col,
    style = "minimal",
    border = "rounded",
    title = " 󰚩 " .. title .. " ",
    title_pos = "center",
    footer = " <Enter> enviar · <C-j> nueva línea · <Esc> cancelar ",
    footer_pos = "center",
  })

  vim.wo[win].wrap = true
  vim.wo[win].linebreak = true
  vim.wo[win].cursorline = true
  vim.wo[win].winhighlight = theme.winhighlight

  local closed = false
  local function close_win()
    if closed then
      return
    end
    closed = true
    vim.cmd("stopinsert")
    if vim.api.nvim_win_is_valid(win) then
      pcall(vim.api.nvim_win_close, win, true)
    end
  end

  local function submit()
    if closed then
      return
    end
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    local text = vim.trim(table.concat(lines, "\n"))
    close_win()
    if text ~= "" then
      on_submit(text)
    end
  end

  vim.keymap.set({ "i", "n" }, "<CR>", submit, { buffer = buf, nowait = true })
  vim.keymap.set("i", "<C-j>", "<CR>", { buffer = buf, nowait = true })
  vim.keymap.set({ "i", "n" }, "<C-c>", close_win, { buffer = buf, nowait = true })
  vim.keymap.set("n", "<Esc>", close_win, { buffer = buf, nowait = true })
  vim.keymap.set("n", "q", close_win, { buffer = buf, nowait = true })

  vim.cmd("startinsert")
end

return M