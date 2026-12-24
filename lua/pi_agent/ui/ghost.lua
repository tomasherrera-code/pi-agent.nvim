-- Copilot-style inline ghost-text renderer using Neovim extmarks.
-- Renders the first completion line inline at the cursor (`virt_text_pos = "inline"`)
-- and any trailing lines via `virt_lines` below the cursor line.
local M = {}

local ns = vim.api.nvim_create_namespace("pi_agent_ghost")

local active = {
  buf = nil,
  row = nil, -- 1-indexed
  col = nil, -- 0-indexed byte offset
  text = nil,
  mark_id = nil,
}

function M.namespace()
  return ns
end

--- Clear any rendered ghost text (optionally scoped to `bufnr`).
--- @param bufnr integer|nil
function M.clear(bufnr)
  if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
    pcall(vim.api.nvim_buf_clear_namespace, bufnr, ns, 0, -1)
  end
  if active.buf and active.buf ~= bufnr and vim.api.nvim_buf_is_valid(active.buf) then
    pcall(vim.api.nvim_buf_clear_namespace, active.buf, ns, 0, -1)
  end
  active.buf = nil
  active.row = nil
  active.col = nil
  active.text = nil
  active.mark_id = nil
end

--- Whether a non-empty ghost-text suggestion is currently active.
--- @param bufnr integer|nil
--- @return boolean
function M.has_suggestion(bufnr)
  if not active.text or active.text == "" or not active.buf then
    return false
  end
  if not vim.api.nvim_buf_is_valid(active.buf) then
    M.clear()
    return false
  end
  if bufnr and active.buf ~= bufnr then
    return false
  end
  return true
end

function M.current_text()
  return active.text
end

function M.current()
  if not M.has_suggestion() then
    return nil
  end
  return {
    buf = active.buf,
    row = active.row,
    col = active.col,
    text = active.text,
  }
end

--- Render or update inline + multiline ghost text at `(row, col)`.
--- @param bufnr integer
--- @param row integer 1-indexed line number
--- @param col integer 0-indexed byte offset
--- @param text string
function M.render(bufnr, row, col, text)
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) or not text or text == "" then
    M.clear(bufnr)
    return
  end

  local total = vim.api.nvim_buf_line_count(bufnr)
  if row < 1 or row > total then
    M.clear(bufnr)
    return
  end

  local cur_line = vim.api.nvim_buf_get_lines(bufnr, row - 1, row, false)[1] or ""
  local safe_col = math.max(0, math.min(col, #cur_line))

  if active.buf and active.buf ~= bufnr and vim.api.nvim_buf_is_valid(active.buf) then
    pcall(vim.api.nvim_buf_clear_namespace, active.buf, ns, 0, -1)
    active.mark_id = nil
  end

  local parts = vim.split(text, "\n", { plain = true })
  local first = parts[1] or ""

  local opts = {
    id = active.mark_id,
    hl_mode = "combine",
    priority = 1000,
  }

  if first ~= "" then
    opts.virt_text = { { first, "PiAgentGhostText" } }
    opts.virt_text_pos = "inline"
  end

  if #parts > 1 then
    local vlines = {}
    for i = 2, #parts do
      local line_txt = parts[i]
      if line_txt == "" then
        table.insert(vlines, { { " ", "PiAgentGhostText" } })
      else
        table.insert(vlines, { { line_txt, "PiAgentGhostText" } })
      end
    end
    opts.virt_lines = vlines
  end

  local ok, id = pcall(vim.api.nvim_buf_set_extmark, bufnr, ns, row - 1, safe_col, opts)
  if not ok then
    -- Fallback to overlay if inline virt_text_pos is rejected on edge column positions.
    opts.virt_text_pos = "overlay"
    ok, id = pcall(vim.api.nvim_buf_set_extmark, bufnr, ns, row - 1, safe_col, opts)
  end
  if ok then
    active.buf = bufnr
    active.row = row
    active.col = safe_col
    active.text = text
    active.mark_id = id
  end
end

return M
