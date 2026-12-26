-- Animated cursor / visual-selection loading indicator using Neovim extmarks.
-- Rotates Braille spinner frames every 80-100ms via `vim.uv.new_timer()` + `vim.schedule`,
-- and enforces strict cleanup on first response chunk, error/timeout, user abort, or buffer close.
local config = require("pi_agent.config")
local i18n = require("pi_agent.i18n")

local M = {}

local uv = vim.uv or vim.loop
local ns = vim.api.nvim_create_namespace("pi_agent_spinner")
local augroup_name = "PiAgentSpinnerCleanup"

local DEFAULT_FRAMES = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" }

local state = {
  timer = nil,
  bufnr = nil,
  row0 = 0,
  frame_idx = 1,
  frames = DEFAULT_FRAMES,
  text = nil,
  hl_group = "PiAgentSpinner",
  mark_id = nil,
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

--- Dedicated extmark namespace (`pi_agent_spinner`).
--- @return integer
function M.namespace()
  return ns
end

--- Whether the cursor loading spinner is currently active.
--- @return boolean
function M.is_active()
  return state.timer ~= nil and state.bufnr ~= nil and vim.api.nvim_buf_is_valid(state.bufnr)
end

local function render_frame()
  local bufnr = state.bufnr
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then
    M.stop()
    return
  end

  local total = vim.api.nvim_buf_line_count(bufnr)
  if total <= 0 then
    M.stop()
    return
  end
  local safe_row0 = math.max(0, math.min(state.row0, total - 1))
  local frame = state.frames[state.frame_idx] or DEFAULT_FRAMES[1]
  local label = state.text or i18n.t("spinner_thinking")
  local display = string.format("  %s %s", frame, label)

  local ok, id = pcall(vim.api.nvim_buf_set_extmark, bufnr, ns, safe_row0, 0, {
    id = state.mark_id,
    virt_text = { { display, state.hl_group } },
    virt_text_pos = "eol",
    hl_mode = "combine",
    priority = 300,
  })
  if ok then
    state.mark_id = id
  else
    M.stop()
  end
end

--- Stop the timer, close libuv handle, and clear all spinner extmarks immediately.
--- @param bufnr integer|nil
function M.stop(bufnr)
  if state.timer then
    local t = state.timer
    state.timer = nil
    close_timer(t)
  end

  if state.bufnr and vim.api.nvim_buf_is_valid(state.bufnr) then
    pcall(vim.api.nvim_buf_clear_namespace, state.bufnr, ns, 0, -1)
  end
  if bufnr and bufnr ~= state.bufnr and vim.api.nvim_buf_is_valid(bufnr) then
    pcall(vim.api.nvim_buf_clear_namespace, bufnr, ns, 0, -1)
  end

  state.bufnr = nil
  state.mark_id = nil
  state.frame_idx = 1
  pcall(vim.api.nvim_create_augroup, augroup_name, { clear = true })
end

--- Start the animated virtual-text spinner at `line_1idx` (cursor line or end of visual selection).
--- @param bufnr integer
--- @param line_1idx integer 1-indexed buffer line
--- @param opts table|nil `{ interval_ms?: integer, text?: string, hl_group?: string, frames?: string[] }`
function M.start(bufnr, line_1idx, opts)
  M.stop()
  opts = opts or {}

  local scfg = (config.current and config.current.spinner) or {}
  if scfg.enabled == false and opts.force ~= true then
    return
  end
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end

  vim.api.nvim_set_hl(0, "PiAgentSpinner", { link = "DiagnosticInfo", default = true })

  local total = math.max(1, vim.api.nvim_buf_line_count(bufnr))
  local clamped_line = math.max(1, math.min(tonumber(line_1idx) or 1, total))
  local interval = math.max(40, tonumber(opts.interval_ms or scfg.interval_ms) or 90)
  local frames = opts.frames or scfg.frames or DEFAULT_FRAMES
  if type(frames) ~= "table" or #frames == 0 then
    frames = DEFAULT_FRAMES
  end

  state.bufnr = bufnr
  state.row0 = clamped_line - 1
  state.frame_idx = 1
  state.frames = frames
  state.text = opts.text or scfg.text or i18n.t("spinner_thinking")
  state.hl_group = opts.hl_group or scfg.hl_group or "PiAgentSpinner"
  state.mark_id = nil

  render_frame()

  local group = vim.api.nvim_create_augroup(augroup_name, { clear = true })
  vim.api.nvim_create_autocmd({ "BufDelete", "BufWipeout" }, {
    group = group,
    buffer = bufnr,
    once = true,
    callback = function()
      M.stop(bufnr)
    end,
  })
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    once = true,
    callback = function()
      M.stop()
    end,
  })

  local timer = uv.new_timer()
  state.timer = timer
  timer:start(interval, interval, function()
    vim.schedule(function()
      if state.timer ~= timer then
        return
      end
      if not state.bufnr or not vim.api.nvim_buf_is_valid(state.bufnr) then
        M.stop()
        return
      end
      state.frame_idx = (state.frame_idx % #state.frames) + 1
      render_frame()
    end)
  end)
end

return M
