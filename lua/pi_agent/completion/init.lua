-- Phase 1: Inline Fill-In-the-Middle (FIM) Ghost-Text Completion Engine.
-- Features:
--   * `vim.uv.new_timer()` debouncing without blocking the Neovim UI thread
--   * Immediate `vim.system` `:kill()` cancellation on new keystrokes or `InsertLeave`
--   * Type-through prefix advancing (0ms instant shift when typing predicted chars)
--   * Coalesced `vim.schedule` streaming updates into `ui.ghost` (`virt_text` + `virt_lines`)
--   * Conflict-free `<Tab>` chaining with `nvim-cmp`, `blink.cmp`, and native PUM
--   * Ergonomic full accept (`<Tab>`), word-by-word accept (`<C-Right>`), line accept (`<M-Right>`), and dismiss (`<C-e>`)
local config = require("pi_agent.config")
local api = require("pi_agent.api")
local fim = require("pi_agent.context.fim")
local ghost = require("pi_agent.ui.ghost")
local ui = require("pi_agent.ui")

local M = {}

local uv = vim.uv or vim.loop
local timer = nil
local req_seq = 0
local inflight = nil
local last_changedtick = {}
local prev_accept_map = nil
local did_bind_keys = false

local function ensure_timer()
  if not timer then
    timer = uv.new_timer()
  end
  return timer
end

local function sanitize_completion(raw, line_suffix)
  if not raw or raw == "" then
    return ""
  end
  local s = raw
  -- Strip accidental markdown code fences if a chat model emits them.
  if s:sub(1, 3) == "```" then
    s = s:gsub("^```[%w_%-]*\r?\n", "")
    s = s:gsub("\r?\n```%s*$", "")
  end
  s = s:gsub("\r\n", "\n")
  -- Deduplicate trivial single-line trailing overlap with existing suffix on cursor line.
  if line_suffix and line_suffix ~= "" and not s:find("\n", 1, true) then
    local trimmed_suf = vim.trim(line_suffix)
    if trimmed_suf ~= "" and #s > #trimmed_suf and s:sub(-#trimmed_suf) == trimmed_suf then
      s = s:sub(1, #s - #trimmed_suf)
    end
  end
  return s
end

local function buffer_eligible(bufnr)
  local ccfg = config.current.completion
  if not ccfg or not ccfg.enabled then
    return false
  end
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then
    return false
  end
  if vim.bo[bufnr].buftype ~= "" or not vim.bo[bufnr].modifiable then
    return false
  end
  local ft = vim.bo[bufnr].filetype or ""
  local disabled = ccfg.disabled_filetypes or {}
  if disabled[ft] == true or vim.tbl_contains(disabled, ft) then
    return false
  end
  return true
end

--- Whether an external completion menu (`nvim-cmp`, `blink.cmp`, or native PUM) is open.
--- @return boolean
function M.should_yield_to_menu()
  local km = config.current.completion and config.current.completion.keymap
  if km and km.prioritize_ghost then
    return false
  end
  if vim.fn.pumvisible() == 1 then
    return true
  end
  if package.loaded["cmp"] then
    local ok, cmp = pcall(require, "cmp")
    if ok and type(cmp) == "table" and type(cmp.visible) == "function" then
      local vis_ok, vis = pcall(cmp.visible)
      if vis_ok and vis then
        return true
      end
    end
  end
  if package.loaded["blink.cmp"] then
    local ok, blink = pcall(require, "blink.cmp")
    if ok and type(blink) == "table" and type(blink.is_visible) == "function" then
      local vis_ok, vis = pcall(blink.is_visible)
      if vis_ok and vis then
        return true
      end
    end
  end
  return false
end

--- Whether an SSE completion request is currently active.
--- @return boolean
function M.is_inflight()
  return inflight ~= nil
end

--- Stop debounce timer and kill any active `curl` SSE stream immediately.
function M.cancel()
  if timer then
    pcall(function()
      timer:stop()
    end)
  end
  req_seq = req_seq + 1
  if inflight then
    local cur = inflight
    inflight = nil
    pcall(cur.cancel)
  end
end

--- Cancel active stream and clear rendered ghost text while staying in current mode.
function M.dismiss()
  M.cancel()
  ghost.clear()
end

local function insert_at_cursor(buf, row, col, chunk)
  if not vim.api.nvim_buf_is_valid(buf) or not vim.bo[buf].modifiable then
    return row, col
  end
  local parts = vim.split(chunk, "\n", { plain = true })
  vim.api.nvim_buf_set_text(buf, row - 1, col, row - 1, col, parts)
  local new_row, new_col
  if #parts == 1 then
    new_row = row
    new_col = col + #parts[1]
  else
    new_row = row + #parts - 1
    new_col = #parts[#parts]
  end
  vim.api.nvim_win_set_cursor(0, { new_row, new_col })
  last_changedtick[buf] = vim.api.nvim_buf_get_changedtick(buf)
  return new_row, new_col
end

--- Accept the entire active ghost-text suggestion.
--- @return boolean accepted
function M.accept()
  local cur = ghost.current()
  if not cur or cur.buf ~= vim.api.nvim_get_current_buf() then
    return false
  end
  M.cancel()
  ghost.clear(cur.buf)
  insert_at_cursor(cur.buf, cur.row, cur.col, cur.text)
  return true
end

local function next_word_token(text)
  if not text or text == "" then
    return nil
  end
  local nl = text:match("^(\n[ \t]*)")
  if nl then
    return nl
  end
  local word = text:match("^([ \t]*[%w_]+)")
  if word then
    return word
  end
  local sym = text:match("^([ \t]*[^%w_%s]+)")
  if sym then
    return sym
  end
  return text:sub(1, 1)
end

--- Accept only the next word/token of the active ghost suggestion (`<C-Right>`).
--- @return boolean accepted
function M.accept_word()
  local cur = ghost.current()
  if not cur or cur.buf ~= vim.api.nvim_get_current_buf() then
    return false
  end
  local token = next_word_token(cur.text)
  if not token or token == "" then
    return false
  end
  local rem = cur.text:sub(#token + 1)
  ghost.clear(cur.buf)
  local new_row, new_col = insert_at_cursor(cur.buf, cur.row, cur.col, token)
  if rem ~= "" then
    ghost.render(cur.buf, new_row, new_col, rem)
  else
    M.cancel()
  end
  return true
end

--- Accept the current/next line of a multiline ghost suggestion (`<M-Right>`).
--- @return boolean accepted
function M.accept_line()
  local cur = ghost.current()
  if not cur or cur.buf ~= vim.api.nvim_get_current_buf() then
    return false
  end
  local nl = cur.text:find("\n", 1, true)
  if not nl then
    return M.accept()
  end
  local chunk = cur.text:sub(1, nl)
  local rem = cur.text:sub(nl + 1)
  ghost.clear(cur.buf)
  local new_row, new_col = insert_at_cursor(cur.buf, cur.row, cur.col, chunk)
  if rem ~= "" then
    ghost.render(cur.buf, new_row, new_col, rem)
  else
    M.cancel()
  end
  return true
end

--- Trigger a FIM completion request (debounced by default, or immediate when `opts.immediate = true`).
--- @param opts table|nil { immediate?: boolean, force?: boolean }
function M.trigger(opts)
  opts = opts or {}
  local buf = vim.api.nvim_get_current_buf()
  if not opts.force and not buffer_eligible(buf) then
    return
  end

  local pos = vim.api.nvim_win_get_cursor(0)
  local row, col = pos[1], pos[2]

  -- Type-through optimization: if the user just typed the exact prefix of the active
  -- ghost suggestion on the same line, shift the ghost text at 0ms without re-fetching!
  if not opts.immediate and not opts.force then
    local existing = ghost.current()
    if existing and existing.buf == buf and existing.row == row and col > existing.col then
      local delta_len = col - existing.col
      local cur_line = vim.api.nvim_buf_get_lines(buf, row - 1, row, false)[1] or ""
      local typed = cur_line:sub(existing.col + 1, col)
      if typed ~= "" and existing.text:sub(1, delta_len) == typed then
        local shifted = existing.text:sub(delta_len + 1)
        if shifted ~= "" then
          ghost.render(buf, row, col, shifted)
          return
        end
      end
    end
  end

  M.cancel()
  ghost.clear(buf)

  local function run_request()
    if not vim.api.nvim_buf_is_valid(buf) or buf ~= vim.api.nvim_get_current_buf() then
      return
    end
    local cur_pos = vim.api.nvim_win_get_cursor(0)
    if cur_pos[1] ~= row or cur_pos[2] ~= col then
      return
    end
    if not opts.force and M.should_yield_to_menu() then
      return
    end

    local line_txt = vim.api.nvim_buf_get_lines(buf, row - 1, row, false)[1] or ""
    local min_chars = (config.current.completion and config.current.completion.min_Trigger_chars) or 1
    if not opts.force and not opts.immediate and #vim.trim(line_txt) < min_chars and row == 1 then
      return
    end

    req_seq = req_seq + 1
    local my_seq = req_seq
    local ctx = fim.collect(buf, row, col)
    local latest_acc = ""
    local render_scheduled = false
    local stream_handle = nil

    inflight = {
      cancel = function()
        if stream_handle then
          stream_handle.cancel()
        end
      end,
    }

    local function flush_render()
      render_scheduled = false
      if my_seq ~= req_seq or not vim.api.nvim_buf_is_valid(buf) then
        return
      end
      if buf ~= vim.api.nvim_get_current_buf() then
        ghost.clear(buf)
        return
      end
      local now_pos = vim.api.nvim_win_get_cursor(0)
      if now_pos[1] ~= row or now_pos[2] ~= col then
        return
      end
      local cleaned = sanitize_completion(latest_acc, ctx.line_suffix)
      if cleaned ~= "" then
        ghost.render(buf, row, col, cleaned)
      end
    end

    stream_handle = api.stream_fim(ctx, {
      on_delta = function(_, acc)
        if my_seq ~= req_seq then
          return
        end
        latest_acc = acc
        if not render_scheduled then
          render_scheduled = true
          vim.schedule(flush_render)
        end
      end,
      on_done = function(acc)
        vim.schedule(function()
          if my_seq ~= req_seq then
            return
          end
          inflight = nil
          latest_acc = acc or latest_acc
          flush_render()
        end)
      end,
      on_error = function(err)
        vim.schedule(function()
          if my_seq ~= req_seq then
            return
          end
          inflight = nil
          if config.current.completion and config.current.completion.debug then
            ui.notify("FIM error: " .. tostring(err), vim.log.levels.DEBUG)
          end
        end)
      end,
    })
  end

  if opts.immediate then
    run_request()
  else
    local debounce_ms = (config.current.completion and config.current.completion.debounce_ms) or 180
    ensure_timer():start(debounce_ms, 0, vim.schedule_wrap(run_request))
  end
end

function M.toggle()
  config.current.completion.enabled = not config.current.completion.enabled
  if not config.current.completion.enabled then
    M.dismiss()
    ui.echo("cancel", "Autocompletado inline: desactivado")
  else
    ui.echo("check", "Autocompletado inline: activado", "PiAgentActive")
  end
end

function M.enable()
  config.current.completion.enabled = true
  ui.echo("check", "Autocompletado inline: activado", "PiAgentActive")
end

function M.disable()
  config.current.completion.enabled = false
  M.dismiss()
  ui.echo("cancel", "Autocompletado inline: desactivado")
end

local function ensure_accept_chain()
  local km = (config.current.completion and config.current.completion.keymap) or {}
  local accept_key = km.accept
  if not accept_key or accept_key == false then
    return
  end
  local current = vim.fn.maparg(accept_key, "i", false, true)
  if type(current) == "table" and current.desc == "pi-agent: Accept inline completion" then
    return
  end
  if type(current) == "table" and next(current) ~= nil then
    prev_accept_map = current
  end

  vim.keymap.set("i", accept_key, function()
    local buf = vim.api.nvim_get_current_buf()
    if not M.should_yield_to_menu() and ghost.has_suggestion(buf) then
      vim.schedule(function()
        M.accept()
      end)
      return ""
    end
    if prev_accept_map then
      if prev_accept_map.callback then
        if prev_accept_map.expr == 1 then
          local res = prev_accept_map.callback() or ""
          if prev_accept_map.replace_keycodes == 1 then
            return vim.api.nvim_replace_termcodes(res, true, true, true)
          end
          return res
        end
        vim.schedule(prev_accept_map.callback)
        return ""
      elseif prev_accept_map.rhs and prev_accept_map.rhs ~= "" then
        return vim.api.nvim_replace_termcodes(prev_accept_map.rhs, true, true, true)
      end
    end
    return vim.api.nvim_replace_termcodes(accept_key, true, true, true)
  end, {
    expr = true,
    replace_keycodes = false,
    silent = true,
    desc = "pi-agent: Accept inline completion",
  })
end

local function setup_keymaps()
  local km = (config.current.completion and config.current.completion.keymap) or {}
  ensure_accept_chain()

  if km.accept_word and km.accept_word ~= false then
    vim.keymap.set("i", km.accept_word, function()
      if ghost.has_suggestion(vim.api.nvim_get_current_buf()) then
        vim.schedule(function()
          M.accept_word()
        end)
        return ""
      end
      return vim.api.nvim_replace_termcodes(km.accept_word, true, true, true)
    end, { expr = true, replace_keycodes = false, silent = true, desc = "pi-agent: Accept next word" })
  end

  if km.accept_line and km.accept_line ~= false then
    vim.keymap.set("i", km.accept_line, function()
      if ghost.has_suggestion(vim.api.nvim_get_current_buf()) then
        vim.schedule(function()
          M.accept_line()
        end)
        return ""
      end
      return vim.api.nvim_replace_termcodes(km.accept_line, true, true, true)
    end, { expr = true, replace_keycodes = false, silent = true, desc = "pi-agent: Accept next line" })
  end

  if km.dismiss and km.dismiss ~= false then
    vim.keymap.set("i", km.dismiss, function()
      if ghost.has_suggestion(vim.api.nvim_get_current_buf()) or M.is_inflight() then
        vim.schedule(M.dismiss)
        return ""
      end
      return vim.api.nvim_replace_termcodes(km.dismiss, true, true, true)
    end, { expr = true, replace_keycodes = false, silent = true, desc = "pi-agent: Dismiss inline completion" })
  end

  if km.trigger and km.trigger ~= false then
    vim.keymap.set("i", km.trigger, function()
      M.trigger({ immediate = true, force = true })
    end, { silent = true, desc = "pi-agent: Trigger inline completion" })
  end

  did_bind_keys = true
end

function M.setup()
  setup_keymaps()

  local group = vim.api.nvim_create_augroup("PiAgentInlineCompletion", { clear = true })

  -- Re-chain <Tab> if a lazy-loaded completion plugin (e.g. nvim-cmp on InsertEnter)
  -- overwrote <Tab> after pi-agent.setup() ran.
  vim.api.nvim_create_autocmd("InsertEnter", {
    group = group,
    callback = function()
      vim.schedule(ensure_accept_chain)
    end,
  })

  vim.api.nvim_create_autocmd("TextChangedI", {
    group = group,
    callback = function(ev)
      last_changedtick[ev.buf] = vim.api.nvim_buf_get_changedtick(ev.buf)
      if not (config.current.completion and config.current.completion.auto_trigger) then
        return
      end
      M.trigger()
    end,
  })

  vim.api.nvim_create_autocmd("CursorMovedI", {
    group = group,
    callback = function(ev)
      -- Only dismiss when the cursor moved WITHOUT a buffer edit (e.g. arrow keys).
      local tick = vim.api.nvim_buf_get_changedtick(ev.buf)
      if last_changedtick[ev.buf] == tick then
        local cur = ghost.current()
        if cur and cur.buf == ev.buf then
          local pos = vim.api.nvim_win_get_cursor(0)
          if pos[1] ~= cur.row or pos[2] ~= cur.col then
            M.dismiss()
          end
        end
      end
    end,
  })

  vim.api.nvim_create_autocmd({ "InsertLeave", "BufLeave" }, {
    group = group,
    callback = function()
      M.dismiss()
    end,
  })
end

return M
