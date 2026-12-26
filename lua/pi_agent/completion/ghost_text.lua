-- Standalone Inline Ghost-Text Completion Engine (`lua/pi_agent/completion/ghost_text.lua`).
-- Configurable via `opts.ghost_text = { enabled = true, debounce_ms = 400, keymap_accept = "<Tab>" }`
-- (and backward-compatible with `opts.completion`).
-- Features:
--   * Strict `vim.uv.new_timer()` debounce on `TextChangedI` with zero leaked timer handles
--   * Immediate cleanup & in-flight `:kill()` cancellation on `CursorMovedI`, `InsertLeave`, `BufLeave`, `BufWipeout`
--   * Background FIM request sending buffer `filetype`, prefix lines, and suffix lines (code-only output)
--   * Inline `virt_text` (`virt_text_pos = "inline"`) + multiline `virt_lines` rendered with `PiGhostText`
--   * Smart `expr = true` `<Tab>` acceptance delegating cleanly to `nvim-cmp`, `blink.cmp`, or literal `<Tab>`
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
local bound_accept_key = nil

local function close_timer()
  if not timer then
    return
  end
  local t = timer
  timer = nil
  pcall(function()
    t:stop()
  end)
  pcall(function()
    if not t:is_closing() then
      t:close()
    end
  end)
end

local function ensure_timer()
  if not timer or timer:is_closing() then
    timer = uv.new_timer()
  end
  return timer
end

local function is_enabled()
  local gcfg = config.current.ghost_text
  local ccfg = config.current.completion
  if gcfg and gcfg.enabled == false then
    return false
  end
  if ccfg and ccfg.enabled == false then
    return false
  end
  return true
end

local function effective_debounce_ms()
  local gcfg = config.current.ghost_text
  local ccfg = config.current.completion
  if ccfg and ccfg._user_debounce and type(ccfg.debounce_ms) == "number" then
    return ccfg.debounce_ms
  end
  if gcfg and type(gcfg.debounce_ms) == "number" then
    return gcfg.debounce_ms
  end
  if ccfg and type(ccfg.debounce_ms) == "number" then
    return ccfg.debounce_ms
  end
  return 400
end

local function effective_accept_key()
  local gcfg = config.current.ghost_text
  local km = (config.current.completion and config.current.completion.keymap) or {}
  if gcfg and gcfg._user_accept and gcfg.keymap_accept ~= nil then
    return gcfg.keymap_accept
  end
  if km.accept ~= nil then
    return km.accept
  end
  if gcfg and gcfg.keymap_accept ~= nil then
    return gcfg.keymap_accept
  end
  return "<Tab>"
end

local function sanitize_completion(raw, line_suffix)
  if not raw or raw == "" then
    return ""
  end
  local s = raw
  if s:sub(1, 3) == "```" then
    s = s:gsub("^```[%w_%-]*\r?\n", "")
    s = s:gsub("\r?\n```%s*$", "")
  end
  s = s:gsub("\r\n", "\n")
  if line_suffix and line_suffix ~= "" and not s:find("\n", 1, true) then
    local trimmed_suf = vim.trim(line_suffix)
    if trimmed_suf ~= "" and #s > #trimmed_suf and s:sub(-#trimmed_suf) == trimmed_suf then
      s = s:sub(1, #s - #trimmed_suf)
    end
  end
  return s
end

local function buffer_eligible(bufnr)
  if not is_enabled() then
    return false
  end
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then
    return false
  end
  if vim.bo[bufnr].buftype ~= "" or not vim.bo[bufnr].modifiable then
    return false
  end
  local ft = vim.bo[bufnr].filetype or ""
  local ccfg = config.current.completion or {}
  local disabled = ccfg.disabled_filetypes or {}
  if disabled[ft] == true or vim.tbl_contains(disabled, ft) then
    return false
  end
  return true
end

--- Whether an external completion popup (`nvim-cmp`, `blink.cmp`, or native PUM) is open.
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

--- Whether an SSE FIM request is currently active.
--- @return boolean
function M.is_inflight()
  return inflight ~= nil
end

--- Stop debounce timer and kill any active `curl` SSE stream immediately.
function M.cancel()
  if timer and not timer:is_closing() then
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

--- Cancel active stream and clear rendered ghost text immediately.
function M.dismiss()
  M.cancel()
  ghost.clear()
end

--- Close libuv timer handle completely (on plugin teardown or `VimLeavePre`).
function M.teardown()
  M.dismiss()
  close_timer()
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
  if vim.api.nvim_win_get_buf(0) == buf then
    pcall(vim.api.nvim_win_set_cursor, 0, { new_row, new_col })
  end
  last_changedtick[buf] = vim.api.nvim_buf_get_changedtick(buf)
  return new_row, new_col
end

--- Accept the entire active ghost-text suggestion into the buffer.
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

--- Trigger a background FIM ghost-text request (debounced by default, immediate when `opts.immediate = true`).
--- @param opts table|nil `{ immediate?: boolean, force?: boolean }`
function M.trigger(opts)
  opts = opts or {}
  local buf = vim.api.nvim_get_current_buf()
  if not opts.force and not buffer_eligible(buf) then
    return
  end

  local pos = vim.api.nvim_win_get_cursor(0)
  local row, col = pos[1], pos[2]

  -- Zero-latency type-through: shift existing ghost text if the user typed its exact prefix.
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
    ensure_timer():start(effective_debounce_ms(), 0, vim.schedule_wrap(run_request))
  end
end

function M.toggle()
  local next_state = not is_enabled()
  if config.current.ghost_text then
    config.current.ghost_text.enabled = next_state
  end
  if config.current.completion then
    config.current.completion.enabled = next_state
  end
  if not next_state then
    M.dismiss()
    ui.echo("cancel", "Autocompletado inline: desactivado")
  else
    ui.echo("check", "Autocompletado inline: activado", "PiAgentActive")
  end
end

function M.enable()
  if config.current.ghost_text then
    config.current.ghost_text.enabled = true
  end
  if config.current.completion then
    config.current.completion.enabled = true
  end
  ui.echo("check", "Autocompletado inline: activado", "PiAgentActive")
end

function M.disable()
  if config.current.ghost_text then
    config.current.ghost_text.enabled = false
  end
  if config.current.completion then
    config.current.completion.enabled = false
  end
  M.dismiss()
  ui.echo("cancel", "Autocompletado inline: desactivado")
end

local function ensure_accept_chain()
  local accept_key = effective_accept_key()
  if not accept_key or accept_key == false or accept_key == "" then
    return
  end

  local current = vim.fn.maparg(accept_key, "i", false, true)
  if type(current) == "table" and current.desc == "pi-agent: Accept inline completion" and bound_accept_key == accept_key then
    return
  end
  if type(current) == "table" and next(current) ~= nil and current.desc ~= "pi-agent: Accept inline completion" then
    prev_accept_map = current
  end
  bound_accept_key = accept_key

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
end

function M.setup()
  vim.api.nvim_set_hl(0, "PiGhostText", { link = "Comment", default = true })
  vim.api.nvim_set_hl(0, "PiAgentGhostText", { link = "PiGhostText", default = true })

  setup_keymaps()

  local group = vim.api.nvim_create_augroup("PiAgentInlineCompletion", { clear = true })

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
      if not (config.current.completion and config.current.completion.auto_trigger ~= false) then
        return
      end
      if not is_enabled() then
        return
      end
      M.trigger()
    end,
  })

  vim.api.nvim_create_autocmd("CursorMovedI", {
    group = group,
    callback = function(ev)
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

  vim.api.nvim_create_autocmd({ "InsertLeave", "BufLeave", "BufWipeout" }, {
    group = group,
    callback = function()
      M.dismiss()
    end,
  })

  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    once = true,
    callback = function()
      M.teardown()
    end,
  })
end

return M
