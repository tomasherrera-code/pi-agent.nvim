-- High-frequency UTF-8-safe Typewriter Streaming Engine (`lua/pi_agent/ui/typewriter.lua`).
-- Progressively inserts streamed model code into a target buffer using `vim.uv.new_timer()`
-- (10-15ms ticks, 1-3 UTF-8 characters per tick configurable via `opts.animation.speed`)
-- and `vim.api.nvim_buf_set_text`, preserving single-step native `u` undo (`undojoin`),
-- smooth cursor tracking (buffer-switch safe), temporary active-line highlight, `<Esc>`
-- instant flush, and `:PiAbort` safe cancellation.
local config = require("pi_agent.config")

local M = {}

local uv = vim.uv or vim.loop
local ns = vim.api.nvim_create_namespace("pi_agent_typewriter")
local augroup_name = "PiAgentTypewriterCleanup"

local active = nil

local SPEED_PRESETS = {
  slow = 1,
  normal = 2,
  medium = 2,
  fast = 4,
}

local function close_timer(t)
  if not t then
    return
  end
  pcall(function()
    t:stop()
  end)
  pcall(function()
    if not t:is_closing() then
      t:close()
    end
  end)
end

--- Slice up to `n_chars` complete UTF-8 codepoints from the front of `s` so multi-byte
--- characters (accents, Nerd Font icons, CJK) are never split mid-sequence.
--- @param s string
--- @param n_chars integer
--- @return string head, string tail
local function take_utf8_chars(s, n_chars)
  if not s or s == "" or n_chars <= 0 then
    return "", s or ""
  end
  local i = 1
  local len = #s
  local count = 0
  while i <= len and count < n_chars do
    local b = s:byte(i)
    if b < 128 then
      i = i + 1
    elseif b < 224 then
      i = i + 2
    elseif b < 240 then
      i = i + 3
    else
      i = i + 4
    end
    count = count + 1
  end
  if i > len + 1 then
    i = len + 1
  end
  return s:sub(1, i - 1), s:sub(i)
end

local function resolve_chars_per_tick(acfg, queue_bytes)
  local raw_speed = acfg and acfg.speed
  local base = 2
  if type(raw_speed) == "string" then
    base = SPEED_PRESETS[raw_speed:lower()] or 2
  elseif type(raw_speed) == "number" then
    base = math.max(1, math.floor(raw_speed))
  end
  -- Gentle adaptive catch-up only on very large queued bursts (>400 bytes) so huge files stay responsive.
  if queue_bytes > 800 then
    return math.max(base, math.min(24, math.floor(queue_bytes / 60)))
  elseif queue_bytes > 400 then
    return math.max(base, base * 2)
  end
  return base
end

--- Dedicated extmark namespace (`pi_agent_typewriter`).
--- @return integer
function M.namespace()
  return ns
end

--- Whether a typewriter animation is currently active.
--- @return boolean
function M.is_active()
  return active ~= nil
end

local function restore_esc_keymap(sess)
  if not sess or not sess.esc_installed then
    return
  end
  sess.esc_installed = false
  local bufnr = sess.bufnr
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  pcall(vim.keymap.del, "n", "<Esc>", { buffer = bufnr })
  local prev = sess.prev_esc_map
  if type(prev) == "table" and next(prev) ~= nil and prev.buffer == 1 then
    local opts = {
      buffer = bufnr,
      silent = prev.silent == 1,
      nowait = prev.nowait == 1,
      expr = prev.expr == 1,
      desc = prev.desc,
    }
    if type(prev.callback) == "function" then
      pcall(vim.keymap.set, "n", "<Esc>", prev.callback, opts)
    elseif type(prev.rhs) == "string" and prev.rhs ~= "" then
      pcall(vim.keymap.set, "n", "<Esc>", prev.rhs, opts)
    end
  end
end

local function install_esc_keymap(sess)
  local bufnr = sess.bufnr
  if sess.esc_installed or not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  local existing = vim.fn.maparg("<Esc>", "n", false, true)
  if type(existing) == "table" and existing.buffer == 1 then
    sess.prev_esc_map = existing
  end
  sess.esc_installed = true
  vim.keymap.set("n", "<Esc>", function()
    M.flush()
  end, {
    buffer = bufnr,
    nowait = true,
    silent = true,
    desc = "pi-agent: Flush remaining typewriter text immediately",
  })
end

local function cleanup_session(sess, notify_complete)
  if not sess or sess.cleaned then
    return
  end
  sess.cleaned = true
  if active == sess then
    active = nil
  end
  if sess.timer then
    local t = sess.timer
    sess.timer = nil
    close_timer(t)
  end
  restore_esc_keymap(sess)
  if sess.bufnr and vim.api.nvim_buf_is_valid(sess.bufnr) then
    pcall(vim.api.nvim_buf_clear_namespace, sess.bufnr, ns, 0, -1)
  end
  pcall(vim.api.nvim_create_augroup, augroup_name, { clear = true })

  if notify_complete and type(sess.on_complete) == "function" then
    local s0 = sess.start_row0
    local e0 = sess.initialized and (sess.cur_row0 + 1) or sess.end_row0
    pcall(sess.on_complete, s0, e0)
  end
end

local function ensure_region_initialized(sess)
  if sess.initialized then
    return true
  end
  local bufnr = sess.bufnr
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) or not vim.bo[bufnr].modifiable then
    return false
  end
  local total = vim.api.nvim_buf_line_count(bufnr)
  local s0 = math.max(0, math.min(sess.start_row0, total))
  local e0 = math.max(s0, math.min(sess.end_row0, total))

  vim.api.nvim_buf_call(bufnr, function()
    -- Establish a clean single undo boundary before the first typewriter edit.
    vim.bo[bufnr].undolevels = vim.bo[bufnr].undolevels
    vim.api.nvim_buf_set_lines(bufnr, s0, e0, false, { "" })
  end)

  sess.start_row0 = s0
  sess.cur_row0 = s0
  sess.cur_col0 = 0
  sess.initialized = true
  return true
end

local function update_active_line_visuals(sess)
  local bufnr = sess.bufnr
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  local acfg = (config.current and config.current.animation) or {}
  local hl = sess.hl_group or acfg.hl_group or "PiAgentTypewriterLine"
  vim.api.nvim_set_hl(0, "PiAgentTypewriterLine", { link = "DiffAdd", default = true })

  pcall(vim.api.nvim_buf_clear_namespace, bufnr, ns, 0, -1)
  local total = vim.api.nvim_buf_line_count(bufnr)
  local safe_row0 = math.max(0, math.min(sess.cur_row0, math.max(0, total - 1)))
  pcall(vim.api.nvim_buf_set_extmark, bufnr, ns, safe_row0, 0, {
    line_hl_group = hl,
    priority = 220,
  })

  -- Follow cursor smoothly ONLY if the target window is still valid and still showing `bufnr`.
  if acfg.follow_cursor ~= false and sess.winid and vim.api.nvim_win_is_valid(sess.winid) then
    if vim.api.nvim_win_get_buf(sess.winid) == bufnr then
      local line_txt = vim.api.nvim_buf_get_lines(bufnr, safe_row0, safe_row0 + 1, false)[1] or ""
      local safe_col = math.max(0, math.min(sess.cur_col0, #line_txt))
      pcall(vim.api.nvim_win_set_cursor, sess.winid, { safe_row0 + 1, safe_col })
    end
  end
end

local function write_chunk(sess, chunk)
  if not chunk or chunk == "" then
    return true
  end
  if not ensure_region_initialized(sess) then
    return false
  end
  local bufnr = sess.bufnr
  local parts = vim.split(chunk, "\n", { plain = true })

  local ok = pcall(vim.api.nvim_buf_call, bufnr, function()
    pcall(vim.cmd, "silent! undojoin")
    vim.api.nvim_buf_set_text(bufnr, sess.cur_row0, sess.cur_col0, sess.cur_row0, sess.cur_col0, parts)
  end)
  if not ok then
    return false
  end

  if #parts == 1 then
    sess.cur_col0 = sess.cur_col0 + #parts[1]
  else
    sess.cur_row0 = sess.cur_row0 + #parts - 1
    sess.cur_col0 = #parts[#parts]
  end
  sess.typed_text = sess.typed_text .. chunk
  return true
end

local function reconcile_final_if_needed(sess)
  if not sess.reconcile_text then
    return
  end
  local want = sess.reconcile_text
  sess.reconcile_text = nil
  if want == sess.typed_text then
    return
  end
  local bufnr = sess.bufnr
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) or not vim.bo[bufnr].modifiable then
    return
  end
  if not ensure_region_initialized(sess) then
    return
  end
  local lines = vim.split(want, "\n", { plain = true })
  pcall(vim.api.nvim_buf_call, bufnr, function()
    pcall(vim.cmd, "silent! undojoin")
    vim.api.nvim_buf_set_lines(bufnr, sess.start_row0, sess.cur_row0 + 1, false, lines)
  end)
  sess.cur_row0 = sess.start_row0 + #lines - 1
  sess.cur_col0 = #lines[#lines]
  sess.typed_text = want
end

local function step_tick(sess)
  if active ~= sess or sess.cleaned then
    return
  end
  local bufnr = sess.bufnr
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) or not vim.bo[bufnr].modifiable then
    cleanup_session(sess, false)
    return
  end

  if sess.queue ~= "" then
    local acfg = (config.current and config.current.animation) or {}
    local n_chars = resolve_chars_per_tick(acfg, #sess.queue)
    local head, tail = take_utf8_chars(sess.queue, n_chars)
    sess.queue = tail
    if not write_chunk(sess, head) then
      cleanup_session(sess, false)
      return
    end
    update_active_line_visuals(sess)
  end

  if sess.queue == "" and sess.stream_done then
    reconcile_final_if_needed(sess)
    cleanup_session(sess, true)
  end
end

local function ensure_timer_running(sess)
  if sess.cleaned or sess.timer then
    return
  end
  local acfg = (config.current and config.current.animation) or {}
  local tick_ms = math.max(5, tonumber(acfg.tick_ms) or 12)
  local timer = uv.new_timer()
  sess.timer = timer
  timer:start(tick_ms, tick_ms, function()
    vim.schedule(function()
      if sess.timer ~= timer then
        return
      end
      step_tick(sess)
    end)
  end)
end

--- Flush all remaining queued text into the buffer immediately (`<Esc>` instant jump).
--- @return boolean flushed
function M.flush()
  local sess = active
  if not sess or sess.cleaned then
    return false
  end
  local bufnr = sess.bufnr
  if bufnr and vim.api.nvim_buf_is_valid(bufnr) and vim.bo[bufnr].modifiable then
    if sess.queue ~= "" then
      local rest = sess.queue
      sess.queue = ""
      write_chunk(sess, rest)
    end
    reconcile_final_if_needed(sess)
    update_active_line_visuals(sess)
  end
  cleanup_session(sess, true)
  return true
end

--- Abort the active typewriter animation cleanly (`:PiAbort`) without corrupting the buffer.
--- @param opts table|nil `{ flush?: boolean }`
--- @return boolean aborted
function M.abort(opts)
  local sess = active
  if not sess or sess.cleaned then
    return false
  end
  if opts and opts.flush then
    return M.flush()
  end
  sess.queue = ""
  sess.reconcile_text = nil
  cleanup_session(sess, false)
  return true
end

--- Start a new progressive typewriter session on `opts.bufnr` covering `[start_row0, end_row0)`.
--- @param opts { bufnr: integer, winid?: integer, start_row0: integer, end_row0: integer, hl_group?: string, on_complete?: fun(start_row0: integer, end_row0: integer) }
--- @return table session
function M.start(opts)
  if active then
    M.abort()
  end

  local sess = {
    bufnr = opts.bufnr,
    winid = opts.winid or vim.api.nvim_get_current_win(),
    start_row0 = opts.start_row0 or 0,
    end_row0 = opts.end_row0 or (opts.start_row0 or 0),
    cur_row0 = opts.start_row0 or 0,
    cur_col0 = 0,
    hl_group = opts.hl_group,
    on_complete = opts.on_complete,
    queue = "",
    accepted_target = "",
    typed_text = "",
    reconcile_text = nil,
    initialized = false,
    stream_done = false,
    cleaned = false,
    timer = nil,
    esc_installed = false,
    prev_esc_map = nil,
  }

  active = sess
  install_esc_keymap(sess)

  local group = vim.api.nvim_create_augroup(augroup_name, { clear = true })
  if sess.bufnr and vim.api.nvim_buf_is_valid(sess.bufnr) then
    vim.api.nvim_create_autocmd({ "BufDelete", "BufWipeout" }, {
      group = group,
      buffer = sess.bufnr,
      once = true,
      callback = function()
        cleanup_session(sess, false)
      end,
    })
  end
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    once = true,
    callback = function()
      cleanup_session(sess, false)
    end,
  })

  function sess:push(delta)
    if self.cleaned or not delta or delta == "" then
      return
    end
    self.accepted_target = self.accepted_target .. delta
    self.queue = self.queue .. delta
    ensure_timer_running(self)
  end

  function sess:set_target(full_text)
    if self.cleaned or not full_text then
      return
    end
    local prev = self.accepted_target
    if full_text == prev then
      return
    end
    if full_text:sub(1, #prev) == prev then
      local suffix = full_text:sub(#prev + 1)
      self:push(suffix)
    else
      -- Non-monotonic adjustment (e.g. final fence trim): schedule clean reconciliation on finish.
      self.accepted_target = full_text
      self.reconcile_text = full_text
      ensure_timer_running(self)
    end
  end

  function sess:finish(final_text)
    if self.cleaned then
      return
    end
    if final_text ~= nil then
      self:set_target(final_text)
    end
    self.stream_done = true
    if self.queue == "" then
      reconcile_final_if_needed(self)
      cleanup_session(self, true)
    else
      ensure_timer_running(self)
    end
  end

  return sess
end

return M
