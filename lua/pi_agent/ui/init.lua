-- Minimalist adaptive UI primitives: floating menu selector, status card, and notifications.
local config = require("pi_agent.config")
local theme = require("pi_agent.theme")
local icons = require("pi_agent.icons")
local i18n = require("pi_agent.i18n")

local M = {}

local ns = vim.api.nvim_create_namespace("pi_agent_ui")

local readonly_swallow_keys = {
  "i", "I", "a", "A", "o", "O",
  "c", "C", "s", "S", "r", "R",
  "x", "X", "<Del>", "d", "D",
  "u", "U", "<C-r>", "p", "P",
  "J", "~", "=", ">", "<", ".",
}

local readonly_visual_swallow_keys = {
  "c", "C", "s", "S", "r", "R", "x", "X", "<Del>", "d", "D", "u", "U", "p", "P", "J", "~", "=", ">", "<",
}

local function protect_readonly_buffer(buf)
  local nop_opts = { buffer = buf, nowait = true, silent = true, desc = "pi-agent: Read-only buffer guard" }
  for _, k in ipairs(readonly_swallow_keys) do
    vim.keymap.set("n", k, "<Nop>", nop_opts)
  end
  for _, k in ipairs(readonly_visual_swallow_keys) do
    vim.keymap.set("x", k, "<Nop>", nop_opts)
  end
end

local function has_ui()
  return #vim.api.nvim_list_uis() > 0
end

--- Subtle single-line status echo without popup clutter.
--- @param icon_key string|nil
--- @param msg string
--- @param hl string|nil
function M.echo(icon_key, msg, hl)
  if not has_ui() then
    return
  end
  local prefix = icon_key and icons.prefix(icon_key) or ""
  vim.api.nvim_echo({ { " " .. prefix .. msg, hl or "PiAgentMuted" } }, false, {})
end

--- Clean prefixed notification.
--- @param msg string
--- @param level integer|nil
--- @param icon_key string|nil
function M.notify(msg, level, icon_key)
  local prefix = icon_key and icons.prefix(icon_key) or ""
  vim.notify("pi: " .. prefix .. msg, level or vim.log.levels.INFO)
end

--- Minimalist floating selector that adapts to the active colorscheme.
--- Items can be strings or tables `{ label, icon, hint, hint_hl, active }`.
--- Falls back to `vim.ui.select` in headless sessions or when `ui.picker == "system"`.
--- @param items any[]
--- @param opts table|nil
--- @param on_choice fun(item: any|nil, idx: integer|nil)
function M.select(items, opts, on_choice)
  opts = opts or {}
  if not items or #items == 0 then
    on_choice(nil, nil)
    return
  end

  local function item_label(item)
    if opts.format_item then
      return opts.format_item(item)
    end
    if type(item) == "table" then
      local mark = ""
      if item.active ~= nil then
        mark = (item.active and icons.get("active") or icons.get("inactive"))
        if mark == "" then
          mark = item.active and "*" or " "
        end
        mark = mark .. " "
      end
      local ic = ""
      if item.icon_raw then
        ic = item.icon_raw ~= "" and (item.icon_raw .. " ") or ""
      elseif item.icon then
        ic = icons.prefix(item.icon)
      end
      return mark .. ic .. tostring(item.label or "")
    end
    return tostring(item)
  end

  if not has_ui() or (config.current.ui and config.current.ui.picker == "system") then
    vim.ui.select(items, {
      prompt = opts.prompt or ((opts.title or "pi") .. ":"),
      format_item = function(item)
        local base = item_label(item)
        if type(item) == "table" and item.hint and item.hint ~= "" then
          return base .. "  (" .. item.hint .. ")"
        end
        return base
      end,
    }, on_choice)
    return
  end

  theme.apply()
  local prev_win = vim.api.nvim_get_current_win()

  local lines = {}
  local meta = {}
  local max_width = 34
  local initial_idx = opts.initial_index or 1

  for i, item in ipairs(items) do
    local text = item_label(item)
    local hint = type(item) == "table" and item.hint or nil
    local shortcut = (#items <= 9) and tostring(i) or nil
    local line = " " .. text .. " "
    lines[i] = line

    local w = vim.fn.strdisplaywidth(line)
      + (hint and (vim.fn.strdisplaywidth(hint) + 4) or 0)
      + (shortcut and 3 or 0)
    if w > max_width then
      max_width = w
    end

    if type(item) == "table" and item.active and not opts.initial_index then
      initial_idx = i
    end

    meta[i] = {
      active = type(item) == "table" and item.active or nil,
      icon_str = type(item) == "table" and (item.icon_raw or (item.icon and icons.get(item.icon))) or nil,
      hint = hint,
      hint_hl = type(item) == "table" and item.hint_hl or "PiAgentMuted",
      shortcut = shortcut,
    }
  end

  local title_raw = (opts.title or opts.prompt or "pi"):gsub(":%s*$", "")
  local title_icon = opts.icon and icons.prefix(opts.icon) or icons.prefix("agent")
  local title = " " .. title_icon .. title_raw .. " "
  local footer = opts.footer or i18n.t("footer_select")

  local width = math.min(
    math.max(max_width + 2, vim.fn.strdisplaywidth(title) + 6, vim.fn.strdisplaywidth(footer) + 4),
    math.max(38, math.floor(vim.o.columns * 0.80))
  )
  local height = math.min(#lines, math.max(1, math.floor(vim.o.lines * 0.65)))
  local row = math.max(1, math.floor((vim.o.lines - height) / 2) - 1)
  local col = math.max(0, math.floor((vim.o.columns - width) / 2))

  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].modifiable = false

  for i, m in ipairs(meta) do
    local line = lines[i]
    local row0 = i - 1
    if m.active ~= nil then
      local marker = m.active and icons.get("active") or icons.get("inactive")
      if marker ~= "" then
        local s, e = line:find(marker, 1, true)
        if s and e then
          vim.api.nvim_buf_set_extmark(buf, ns, row0, s - 1, {
            end_col = e,
            hl_group = m.active and "PiAgentActive" or "PiAgentMuted",
          })
        end
      end
    end
    if m.icon_str and m.icon_str ~= "" then
      local s, e = line:find(m.icon_str, 1, true)
      if s and e then
        vim.api.nvim_buf_set_extmark(buf, ns, row0, s - 1, {
          end_col = e,
          hl_group = "PiAgentIcon",
        })
      end
    end
    local virt = {}
    if m.hint and m.hint ~= "" then
      table.insert(virt, { m.hint .. " ", m.hint_hl })
    end
    if m.shortcut then
      table.insert(virt, { m.shortcut .. " ", "PiAgentMuted" })
    end
    if #virt > 0 then
      vim.api.nvim_buf_set_extmark(buf, ns, row0, 0, {
        virt_text = virt,
        virt_text_pos = "right_align",
      })
    end
  end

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

  vim.wo[win].cursorline = true
  vim.wo[win].wrap = false
  local whl = theme.get_winhighlight()
  if whl ~= "" then
    vim.wo[win].winhighlight = whl
  end
  vim.api.nvim_win_set_cursor(win, { math.min(#lines, math.max(1, initial_idx)), 1 })

  local done = false
  local function finish(idx)
    if done then
      return
    end
    done = true
    if vim.api.nvim_win_is_valid(win) then
      pcall(vim.api.nvim_win_close, win, true)
    end
    if prev_win and vim.api.nvim_win_is_valid(prev_win) then
      pcall(vim.api.nvim_set_current_win, prev_win)
    end
    vim.schedule(function()
      if idx and items[idx] ~= nil then
        on_choice(items[idx], idx)
      else
        on_choice(nil, nil)
      end
    end)
  end

  local function move(delta)
    if not vim.api.nvim_win_is_valid(win) then
      return
    end
    local cur = vim.api.nvim_win_get_cursor(win)[1]
    local nxt = ((cur - 1 + delta) % #lines) + 1
    vim.api.nvim_win_set_cursor(win, { nxt, 1 })
  end

  local function mopts(desc)
    return { buffer = buf, nowait = true, silent = true, desc = desc }
  end
  protect_readonly_buffer(buf)
  vim.keymap.set("n", "j", function() move(1) end, mopts("pi-agent: Next menu item"))
  vim.keymap.set("n", "<Down>", function() move(1) end, mopts("pi-agent: Next menu item"))
  vim.keymap.set("n", "<C-n>", function() move(1) end, mopts("pi-agent: Next menu item"))
  vim.keymap.set("n", "k", function() move(-1) end, mopts("pi-agent: Previous menu item"))
  vim.keymap.set("n", "<Up>", function() move(-1) end, mopts("pi-agent: Previous menu item"))
  vim.keymap.set("n", "<C-p>", function() move(-1) end, mopts("pi-agent: Previous menu item"))
  vim.keymap.set("n", "<CR>", function()
    local cur = vim.api.nvim_win_get_cursor(win)[1]
    finish(cur)
  end, mopts("pi-agent: Select menu item"))
  vim.keymap.set("n", "<Space>", function()
    local cur = vim.api.nvim_win_get_cursor(win)[1]
    finish(cur)
  end, mopts("pi-agent: Select menu item"))
  vim.keymap.set("n", "q", function() finish(nil) end, mopts("pi-agent: Close menu"))
  vim.keymap.set("n", "<Esc>", function() finish(nil) end, mopts("pi-agent: Close menu"))
  vim.keymap.set("n", "<C-c>", function() finish(nil) end, mopts("pi-agent: Close menu"))

  if #lines <= 9 then
    for i = 1, #lines do
      vim.keymap.set("n", tostring(i), function()
        finish(i)
      end, mopts("pi-agent: Select item " .. tostring(i)))
    end
  end

  for k, handler in pairs(opts.extra_keys or {}) do
    vim.keymap.set("n", k, function()
      if done then
        return
      end
      done = true
      if vim.api.nvim_win_is_valid(win) then
        pcall(vim.api.nvim_win_close, win, true)
      end
      if prev_win and vim.api.nvim_win_is_valid(prev_win) then
        pcall(vim.api.nvim_set_current_win, prev_win)
      end
      vim.schedule(handler)
    end, mopts("pi-agent: Menu shortcut " .. tostring(k)))
  end
end

--- Minimalist dismissible floating card for status/summaries.
--- @param rows table[]
--- @param opts table|nil
function M.card(rows, opts)
  opts = opts or {}
  local lines = {}
  local max_w = 38

  for i, r in ipairs(rows) do
    local ic = r.icon_raw and (r.icon_raw ~= "" and (r.icon_raw .. " ") or "")
      or (r.icon and icons.prefix(r.icon) or "")
    local left = " " .. ic .. r.label
    lines[i] = left
    local w = vim.fn.strdisplaywidth(left) + vim.fn.strdisplaywidth(tostring(r.value or "")) + 6
    if w > max_w then
      max_w = w
    end
  end

  if not has_ui() then
    local plain = {}
    for i, r in ipairs(rows) do
      plain[i] = lines[i] .. ": " .. tostring(r.value or "")
    end
    vim.notify(table.concat(plain, "\n"), vim.log.levels.INFO)
    return
  end

  theme.apply()
  local title_ic = icons.prefix(opts.icon or "status")
  local title = " " .. title_ic .. (opts.title or "pi-agent") .. " "
  local footer = opts.footer or i18n.t("footer_card")
  local width = math.min(max_w + 2, math.max(40, math.floor(vim.o.columns * 0.72)))
  local height = #lines
  local row = math.max(1, math.floor((vim.o.lines - height) / 2) - 1)
  local col = math.max(0, math.floor((vim.o.columns - width) / 2))

  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].modifiable = false

  for i, r in ipairs(rows) do
    local line = lines[i]
    local ic_str = r.icon_raw or (r.icon and icons.get(r.icon)) or ""
    if ic_str ~= "" then
      local s, e = line:find(ic_str, 1, true)
      if s and e then
        vim.api.nvim_buf_set_extmark(buf, ns, i - 1, s - 1, {
          end_col = e,
          hl_group = "PiAgentIcon",
        })
      end
    end
    if r.value then
      vim.api.nvim_buf_set_extmark(buf, ns, i - 1, 0, {
        virt_text = { { tostring(r.value) .. " ", r.value_hl or "NormalFloat" } },
        virt_text_pos = "right_align",
      })
    end
  end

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
  vim.wo[win].wrap = false
  vim.wo[win].cursorline = false
  local whl = theme.get_winhighlight()
  if whl ~= "" then
    vim.wo[win].winhighlight = whl
  end

  local function close()
    if vim.api.nvim_win_is_valid(win) then
      pcall(vim.api.nvim_win_close, win, true)
    end
  end

  local card_close_opts = { buffer = buf, nowait = true, silent = true, desc = "pi-agent: Close card" }
  protect_readonly_buffer(buf)
  for _, k in ipairs({ "q", "<Esc>", "<CR>", "<Space>", "<C-c>" }) do
    vim.keymap.set("n", k, close, card_close_opts)
  end
  vim.api.nvim_create_autocmd("BufLeave", {
    buffer = buf,
    once = true,
    callback = close,
  })
end

return M
