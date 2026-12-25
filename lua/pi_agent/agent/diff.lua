-- Real-time visual green/red hunk diff renderer in live code buffers.
-- Anchors agent modifications with extmarks (`PiAgentDiffAdd` green added lines +
-- `PiAgentDiffDelete` red virtual deleted lines above) and exposes `:AgentAccept`
-- and `:AgentReject` (per-hunk at cursor or whole buffer, plus buffer-local `ga`/`gr`).
local icons = require("pi_agent.icons")
local ui = require("pi_agent.ui")

local M = {}

local ns = vim.api.nvim_create_namespace("pi_agent_hunk_diff")
local pending = {} -- bufnr -> list of { id, mark_id, old_lines, new_count }
local next_hunk_id = 1
local local_maps_installed = {}

function M.namespace()
  return ns
end

function M.pending_count(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  return #(pending[bufnr] or {})
end

local function ensure_highlights()
  vim.api.nvim_set_hl(0, "PiAgentDiffAdd", { link = "DiffAdd", default = true })
  vim.api.nvim_set_hl(0, "PiAgentDiffDelete", { link = "DiffDelete", default = true })
  vim.api.nvim_set_hl(0, "PiAgentDiffHint", { link = "DiagnosticInfo", default = true })
end

local function refresh_buffer_decorations(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    pending[bufnr] = nil
    local_maps_installed[bufnr] = nil
    return
  end

  local list = pending[bufnr] or {}
  -- Read current anchor row of each hunk before redrawing decorations.
  local positions = {}
  for _, h in ipairs(list) do
    local pos = h.mark_id and vim.api.nvim_buf_get_extmark_by_id(bufnr, ns, h.mark_id, {}) or nil
    positions[h.id] = (pos and pos[1]) or h.fallback_row0 or 0
  end

  vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)
  if #list == 0 then
    if local_maps_installed[bufnr] then
      pcall(vim.keymap.del, "n", "ga", { buffer = bufnr })
      pcall(vim.keymap.del, "n", "gr", { buffer = bufnr })
      local_maps_installed[bufnr] = nil
    end
    return
  end

  ensure_highlights()
  local total = vim.api.nvim_buf_line_count(bufnr)

  for _, h in ipairs(list) do
    local row0 = math.max(0, math.min(positions[h.id] or 0, math.max(0, total - 1)))
    h.fallback_row0 = row0

    local vlines = {}
    for _, old in ipairs(h.old_lines or {}) do
      table.insert(vlines, { { "- " .. old, "PiAgentDiffDelete" } })
    end

    local hint = string.format(
      " %s:AgentAccept (ga) · %s:AgentReject (gr) ",
      icons.prefix("check"),
      icons.prefix("cancel")
    )

    local anchor_opts = {
      virt_text = { { hint, "PiAgentDiffHint" } },
      virt_text_pos = "right_align",
      priority = 220,
    }
    if #vlines > 0 then
      anchor_opts.virt_lines = vlines
      anchor_opts.virt_lines_above = true
    end
    if h.new_count > 0 then
      anchor_opts.line_hl_group = "PiAgentDiffAdd"
    end

    h.mark_id = vim.api.nvim_buf_set_extmark(bufnr, ns, row0, 0, anchor_opts)

    for offset = 1, math.max(0, h.new_count - 1) do
      local r = row0 + offset
      if r < total then
        vim.api.nvim_buf_set_extmark(bufnr, ns, r, 0, {
          line_hl_group = "PiAgentDiffAdd",
          priority = 210,
        })
      end
    end
  end

  if not local_maps_installed[bufnr] then
    local_maps_installed[bufnr] = true
    vim.keymap.set("n", "ga", function()
      M.accept(bufnr, false)
    end, { buffer = bufnr, silent = true, desc = "pi-agent: Accept hunk under cursor" })
    vim.keymap.set("n", "gr", function()
      M.reject(bufnr, false)
    end, { buffer = bufnr, silent = true, desc = "pi-agent: Reject hunk under cursor" })
  end
end

local function resolve_bufnr(buf_or_path)
  if type(buf_or_path) == "number" then
    return buf_or_path
  end
  local path = vim.fn.fnamemodify(vim.fn.expand(tostring(buf_or_path)), ":p")
  local bufnr = vim.fn.bufadd(path)
  vim.fn.bufload(bufnr)
  vim.bo[bufnr].buflisted = true
  return bufnr
end

local function locate_block(buf_lines, search_lines)
  if #search_lines == 0 then
    return nil, nil
  end
  local max_start = #buf_lines - #search_lines + 1
  for i = 1, max_start do
    local exact = true
    for j = 1, #search_lines do
      if buf_lines[i + j - 1] ~= search_lines[j] then
        exact = false
        break
      end
    end
    if exact then
      return i - 1, i - 1 + #search_lines
    end
  end
  -- Whitespace-tolerant fallback when indentation differs slightly.
  for i = 1, max_start do
    local trimmed_ok = true
    for j = 1, #search_lines do
      if vim.trim(buf_lines[i + j - 1]) ~= vim.trim(search_lines[j]) then
        trimmed_ok = false
        break
      end
    end
    if trimmed_ok then
      return i - 1, i - 1 + #search_lines
    end
  end
  return nil, nil
end

--- Apply a SEARCH/REPLACE edit to a buffer or file path and render live green/red diff hunk.
--- @param buf_or_path integer|string
--- @param search_text string
--- @param replace_text string
--- @return boolean ok, string message
function M.apply_search_replace(buf_or_path, search_text, replace_text)
  if type(buf_or_path) == "string" and vim.fn.filereadable(vim.fn.expand(buf_or_path)) == 0 then
    -- New file creation when search_text is empty.
    if not search_text or search_text == "" then
      local full = vim.fn.fnamemodify(vim.fn.expand(buf_or_path), ":p")
      vim.fn.mkdir(vim.fn.fnamemodify(full, ":h"), "p")
      vim.fn.writefile({}, full)
    else
      return false, "File not found: " .. tostring(buf_or_path)
    end
  end

  local bufnr = resolve_bufnr(buf_or_path)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return false, "Invalid target buffer"
  end
  if not vim.bo[bufnr].modifiable then
    return false, "Target buffer is not modifiable"
  end

  local buf_lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local norm_search = (search_text or ""):gsub("\r\n", "\n"):gsub("\n$", "")
  local norm_replace = (replace_text or ""):gsub("\r\n", "\n"):gsub("\n$", "")
  local search_lines = norm_search ~= "" and vim.split(norm_search, "\n", { plain = true }) or {}
  local new_lines = norm_replace ~= "" and vim.split(norm_replace, "\n", { plain = true }) or {}

  local start0, end0
  if #search_lines == 0 then
    start0, end0 = #buf_lines, #buf_lines
    if #buf_lines == 1 and buf_lines[1] == "" then
      start0, end0 = 0, 1
    end
  else
    start0, end0 = locate_block(buf_lines, search_lines)
    if not start0 then
      return false, "SEARCH block did not match target file contents"
    end
  end

  local old_lines = vim.api.nvim_buf_get_lines(bufnr, start0, end0, false)
  vim.api.nvim_buf_call(bufnr, function()
    vim.bo[bufnr].undolevels = vim.bo[bufnr].undolevels
    vim.api.nvim_buf_set_lines(bufnr, start0, end0, false, new_lines)
  end)

  local list = pending[bufnr] or {}
  local hunk = {
    id = next_hunk_id,
    mark_id = nil,
    fallback_row0 = start0,
    old_lines = old_lines,
    new_count = #new_lines,
  }
  next_hunk_id = next_hunk_id + 1
  table.insert(list, hunk)
  pending[bufnr] = list

  refresh_buffer_decorations(bufnr)
  return true, string.format("Applied hunk #%d at L%d (%d -> %d lines)", hunk.id, start0 + 1, #old_lines, #new_lines)
end

local function pick_target_hunk(bufnr, cursor_row0)
  local list = pending[bufnr] or {}
  if #list == 0 then
    return nil, nil
  end
  if #list == 1 then
    return list[1], 1
  end
  local best_idx, best_dist = 1, math.huge
  for i, h in ipairs(list) do
    local pos = h.mark_id and vim.api.nvim_buf_get_extmark_by_id(bufnr, ns, h.mark_id, {}) or nil
    local r0 = (pos and pos[1]) or h.fallback_row0 or 0
    local r_end = r0 + math.max(0, h.new_count - 1)
    if cursor_row0 >= r0 and cursor_row0 <= r_end then
      return h, i
    end
    local d = math.min(math.abs(cursor_row0 - r0), math.abs(cursor_row0 - r_end))
    if d < best_dist then
      best_dist = d
      best_idx = i
    end
  end
  return list[best_idx], best_idx
end

--- Accept pending hunk(s) in `bufnr` (keeps proposed lines and clears visual diff markers).
--- @param bufnr integer|nil
--- @param all boolean|nil
function M.accept(bufnr, all)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local list = pending[bufnr] or {}
  if #list == 0 then
    ui.echo("info", "Sin cambios pendientes en este archivo")
    return false
  end

  if all then
    pending[bufnr] = {}
    refresh_buffer_decorations(bufnr)
    ui.echo("check", "Cambios aceptados", "PiAgentActive")
    return true
  end

  local win = vim.fn.bufwinid(bufnr)
  local cur0 = (win ~= -1) and (vim.api.nvim_win_get_cursor(win)[1] - 1) or 0
  local _, idx = pick_target_hunk(bufnr, cur0)
  if idx then
    table.remove(list, idx)
  end
  refresh_buffer_decorations(bufnr)
  ui.echo("check", string.format("Hunk aceptado (%d restantes)", #list), "PiAgentActive")
  return true
end

--- Reject pending hunk(s) in `bufnr` (restores original lines and clears visual diff markers).
--- @param bufnr integer|nil
--- @param all boolean|nil
function M.reject(bufnr, all)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local list = pending[bufnr] or {}
  if #list == 0 then
    ui.echo("info", "Sin cambios pendientes en este archivo")
    return false
  end

  local function revert_one(h)
    local pos = h.mark_id and vim.api.nvim_buf_get_extmark_by_id(bufnr, ns, h.mark_id, {}) or nil
    local r0 = (pos and pos[1]) or h.fallback_row0 or 0
    local total = vim.api.nvim_buf_line_count(bufnr)
    r0 = math.max(0, math.min(r0, total))
    local end0 = math.min(total, r0 + h.new_count)
    vim.api.nvim_buf_set_lines(bufnr, r0, end0, false, h.old_lines or {})
  end

  if all then
    -- Revert bottom-up so earlier line offsets stay invariant.
    table.sort(list, function(a, b)
      local pa = a.mark_id and vim.api.nvim_buf_get_extmark_by_id(bufnr, ns, a.mark_id, {}) or nil
      local pb = b.mark_id and vim.api.nvim_buf_get_extmark_by_id(bufnr, ns, b.mark_id, {}) or nil
      return ((pa and pa[1]) or a.fallback_row0 or 0) > ((pb and pb[1]) or b.fallback_row0 or 0)
    end)
    for _, h in ipairs(list) do
      revert_one(h)
    end
    pending[bufnr] = {}
    refresh_buffer_decorations(bufnr)
    ui.echo("cancel", "Todos los hunks rechazados")
    return true
  end

  local win = vim.fn.bufwinid(bufnr)
  local cur0 = (win ~= -1) and (vim.api.nvim_win_get_cursor(win)[1] - 1) or 0
  local h, idx = pick_target_hunk(bufnr, cur0)
  if h and idx then
    revert_one(h)
    table.remove(list, idx)
  end
  refresh_buffer_decorations(bufnr)
  ui.echo("cancel", string.format("Hunk rechazado (%d restantes)", #list))
  return true
end

function M.setup()
  ensure_highlights()

  vim.api.nvim_create_user_command("AgentAccept", function(cmd)
    local all = cmd.bang or vim.trim(cmd.args or "") == "all"
    M.accept(vim.api.nvim_get_current_buf(), all)
  end, {
    bang = true,
    nargs = "?",
    complete = function()
      return { "all" }
    end,
    desc = "Accept pending AI diff hunk at cursor (or `all` / `!` for whole buffer)",
  })

  vim.api.nvim_create_user_command("AgentReject", function(cmd)
    local all = cmd.bang or vim.trim(cmd.args or "") == "all"
    M.reject(vim.api.nvim_get_current_buf(), all)
  end, {
    bang = true,
    nargs = "?",
    complete = function()
      return { "all" }
    end,
    desc = "Reject pending AI diff hunk at cursor (or `all` / `!` for whole buffer)",
  })
end

return M
