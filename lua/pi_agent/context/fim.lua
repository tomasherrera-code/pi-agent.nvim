-- Lightweight Fill-In-the-Middle (FIM) context collector.
-- Gathers bounded prefix/suffix around the cursor, filetype, Treesitter syntax
-- scope, nearby LSP diagnostics, and short snippets from recent open buffers.
local config = require("pi_agent.config")
local base_ctx = require("pi_agent.context")

local M = {}

local scope_node_types = {
  function_declaration = true,
  function_definition = true,
  local_function = true,
  method_declaration = true,
  method_definition = true,
  arrow_function = true,
  class_declaration = true,
  class_definition = true,
  struct_item = true,
  impl_item = true,
  function_item = true,
}

local function treesitter_scope(bufnr, row, col)
  if not (vim.treesitter and vim.treesitter.get_node) then
    return nil
  end
  local ok, node = pcall(vim.treesitter.get_node, {
    bufnr = bufnr,
    pos = { math.max(0, row - 1), math.max(0, col - 1) },
  })
  if not ok or not node then
    return nil
  end
  local cur = node
  local depth = 0
  while cur and depth < 16 do
    local t = cur:type()
    if scope_node_types[t] then
      local srow = cur:range()
      local header = vim.api.nvim_buf_get_lines(bufnr, srow, srow + 1, false)[1]
      if header and vim.trim(header) ~= "" then
        return string.format("%s (%s L%d)", vim.trim(header), t, srow + 1)
      end
    end
    cur = cur:parent()
    depth = depth + 1
  end
  return nil
end

local function recent_open_buffers(target_buf, target_ft, max_buffers, max_lines)
  local snippets = {}
  local candidates = {}

  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if b ~= target_buf and vim.api.nvim_buf_is_loaded(b) and vim.bo[b].buflisted and vim.bo[b].buftype == "" then
      local name = vim.api.nvim_buf_get_name(b)
      if name ~= "" then
        local same_ft = (target_ft ~= "" and vim.bo[b].filetype == target_ft) and 1 or 0
        table.insert(candidates, { buf = b, name = name, score = same_ft })
      end
    end
  end

  table.sort(candidates, function(a, b)
    if a.score ~= b.score then
      return a.score > b.score
    end
    return a.buf > b.buf
  end)

  for i = 1, math.min(#candidates, max_buffers) do
    local c = candidates[i]
    local lines = vim.api.nvim_buf_get_lines(c.buf, 0, max_lines, false)
    local text = vim.trim(table.concat(lines, "\n"))
    if text ~= "" then
      local rel = vim.fn.fnamemodify(c.name, ":.")
      table.insert(snippets, string.format("--- %s ---\n%s", rel, text))
    end
  end

  return table.concat(snippets, "\n\n")
end

--- Collect FIM context at 1-indexed `row` and 0-indexed byte `col`.
--- @param bufnr integer
--- @param row integer
--- @param col integer
--- @return table
function M.collect(bufnr, row, col)
  local ccfg = (config.current and config.current.completion) or {}
  local max_pre = ccfg.max_prefix_lines or 75
  local max_suf = ccfg.max_suffix_lines or 35
  local total = vim.api.nvim_buf_line_count(bufnr)

  row = math.max(1, math.min(row, total))
  local pre_start = math.max(0, row - 1 - max_pre)
  local pre_lines = vim.api.nvim_buf_get_lines(bufnr, pre_start, row, false)
  local cur_line = pre_lines[#pre_lines] or ""
  local safe_col = math.max(0, math.min(col, #cur_line))

  pre_lines[#pre_lines] = cur_line:sub(1, safe_col)
  local prefix = table.concat(pre_lines, "\n")

  local line_suffix = cur_line:sub(safe_col + 1)
  local suf_end = math.min(total, row + max_suf)
  local after_lines = vim.api.nvim_buf_get_lines(bufnr, row, suf_end, false)
  table.insert(after_lines, 1, line_suffix)
  local suffix = table.concat(after_lines, "\n")

  local ft = vim.bo[bufnr].filetype or ""
  local filename = base_ctx.relpath(bufnr) or base_ctx.filename(bufnr)
  local scope = treesitter_scope(bufnr, row, safe_col)
  local recent = recent_open_buffers(bufnr, ft, ccfg.max_recent_buffers or 3, ccfg.recent_buffer_lines or 20)
  local diag = base_ctx.diagnostics_block(bufnr, math.max(1, row - 5), math.min(total, row + 5))

  return {
    bufnr = bufnr,
    row = row,
    col = safe_col,
    filetype = ft,
    filename = filename,
    prefix = prefix,
    suffix = suffix,
    line_prefix = cur_line:sub(1, safe_col),
    line_suffix = line_suffix,
    treesitter_scope = scope,
    recent_context = recent,
    diagnostics = diag,
  }
end

return M
