-- Minimalist adaptive floating prompt input with auto-grow and prompt history.
local config = require("pi_agent.config")
local theme = require("pi_agent.theme")
local icons = require("pi_agent.icons")

local M = {}

local history = {}
local MAX_HISTORY = 30

local function push_history(text)
  for i = #history, 1, -1 do
    if history[i] == text then
      table.remove(history, i)
    end
  end
  table.insert(history, text)
  if #history > MAX_HISTORY then
    table.remove(history, 1)
  end
end

--- Open a centered floating prompt and call `on_submit(text)` on `<CR>`.
--- @param opts table|nil { title = string|nil, icon = string|nil, default = string|nil }
--- @param on_submit fun(text: string)
function M.prompt(opts, on_submit)
  opts = opts or {}
  if #vim.api.nvim_list_uis() == 0 then
    vim.ui.input({ prompt = (opts.title or "pi") .. ": ", default = opts.default or "" }, function(val)
      local text = vim.trim(val or "")
      if text ~= "" then
        on_submit(text)
      end
    end)
    return
  end

  theme.apply()
  local prev_win = vim.api.nvim_get_current_win()

  local width = math.min(74, math.max(44, math.floor(vim.o.columns * 0.54)))
  local min_h, max_h = 3, 10
  local height = min_h
  local row = math.max(1, math.floor((vim.o.lines - height) / 2) - 2)
  local col = math.max(0, math.floor((vim.o.columns - width) / 2))

  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "markdown"

  if opts.default and opts.default ~= "" then
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(opts.default, "\n", { plain = true }))
  end

  local title_icon = icons.prefix(opts.icon or "ask")
  local title = " " .. title_icon .. (opts.title or "pi") .. " "
  local footer = #history > 0 and " ⏎ enviar · C-j línea · C-p historial · Esc "
    or " ⏎ enviar · C-j línea · Esc "

  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = height,
    row = row,
    col = col,
    style = "minimal",
    border = (config.current.ui and config.current.ui.border) or "rounded",
    title = title,
    title_pos = "center",
    footer = footer,
    footer_pos = "center",
  })

  vim.wo[win].wrap = true
  vim.wo[win].linebreak = true
  vim.wo[win].cursorline = false
  local whl = theme.get_winhighlight()
  if whl ~= "" then
    vim.wo[win].winhighlight = whl
  end

  local function resize_to_content()
    if not vim.api.nvim_win_is_valid(win) or not vim.api.nvim_buf_is_valid(buf) then
      return
    end
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    local visual_rows = 0
    for _, line in ipairs(lines) do
      local w = math.max(1, vim.fn.strdisplaywidth(line))
      visual_rows = visual_rows + math.ceil(w / math.max(1, width - 2))
    end
    local new_h = math.min(max_h, math.max(min_h, visual_rows))
    if new_h ~= height then
      height = new_h
      pcall(vim.api.nvim_win_set_config, win, {
        relative = "editor",
        width = width,
        height = height,
        row = math.max(1, math.floor((vim.o.lines - height) / 2) - 2),
        col = math.max(0, math.floor((vim.o.columns - width) / 2)),
      })
    end
  end

  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
    buffer = buf,
    callback = resize_to_content,
  })

  local hist_idx = #history + 1
  local function cycle_history(delta)
    if #history == 0 then
      return
    end
    local nxt = math.max(1, math.min(#history + 1, hist_idx + delta))
    if nxt == hist_idx then
      return
    end
    hist_idx = nxt
    local val = history[hist_idx] or ""
    local new_lines = vim.split(val, "\n", { plain = true })
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, new_lines)
    resize_to_content()
    local last = #new_lines
    vim.api.nvim_win_set_cursor(win, { last, #new_lines[last] })
  end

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
    if prev_win and vim.api.nvim_win_is_valid(prev_win) then
      pcall(vim.api.nvim_set_current_win, prev_win)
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
      push_history(text)
      vim.schedule(function()
        on_submit(text)
      end)
    end
  end

  local function mopts(desc)
    return { buffer = buf, nowait = true, silent = true, desc = desc }
  end
  vim.keymap.set({ "i", "n" }, "<CR>", submit, mopts("pi-agent: Submit prompt"))
  vim.keymap.set("i", "<C-j>", "<CR>", mopts("pi-agent: Insert newline"))
  vim.keymap.set({ "i", "n" }, "<C-p>", function() cycle_history(-1) end, mopts("pi-agent: Previous prompt history"))
  vim.keymap.set({ "i", "n" }, "<C-n>", function() cycle_history(1) end, mopts("pi-agent: Next prompt history"))
  vim.keymap.set({ "i", "n" }, "<C-c>", close_win, mopts("pi-agent: Cancel prompt"))
  vim.keymap.set("n", "<Esc>", close_win, mopts("pi-agent: Close prompt"))
  vim.keymap.set("n", "q", close_win, mopts("pi-agent: Close prompt"))

  vim.cmd("startinsert")
end

return M
