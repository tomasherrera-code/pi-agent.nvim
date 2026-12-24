-- Native buffer, visual-selection, and LSP diagnostic context builder.
-- Works out of the box without requiring pablopunk/pi.nvim.
local config = require("pi_agent.config")

local M = {}

local severity_names = {
  [vim.diagnostic.severity.ERROR] = "ERROR",
  [vim.diagnostic.severity.WARN] = "WARN",
  [vim.diagnostic.severity.INFO] = "INFO",
  [vim.diagnostic.severity.HINT] = "HINT",
}

function M.relpath(bufnr)
  local name = vim.api.nvim_buf_get_name(bufnr)
  if name == "" then
    return nil
  end
  local rel = vim.fn.fnamemodify(name, ":.")
  if rel ~= "" and not rel:match("^/") then
    return rel
  end
  return vim.fn.fnamemodify(name, ":~")
end

function M.filename(bufnr)
  local name = vim.api.nvim_buf_get_name(bufnr)
  if name == "" then
    return "[scratch]"
  end
  return vim.fn.fnamemodify(name, ":t")
end

--- Collect LSP diagnostics for `bufnr` (optionally bounded to 1-indexed `[start_line, end_line]`).
--- @param bufnr integer
--- @param start_line integer|nil
--- @param end_line integer|nil
--- @return string|nil
function M.diagnostics_block(bufnr, start_line, end_line)
  if not (config.current.context and config.current.context.diagnostics) then
    return nil
  end
  local diags = vim.diagnostic.get(bufnr)
  if not diags or #diags == 0 then
    return nil
  end

  local out = {}
  for _, d in ipairs(diags) do
    local lnum = (d.lnum or 0) + 1
    if (not start_line or lnum >= start_line) and (not end_line or lnum <= end_line) then
      local sev = severity_names[d.severity] or "DIAG"
      local msg = (d.message or ""):gsub("%s+", " ")
      table.insert(out, string.format("- L%d [%s]: %s", lnum, sev, msg))
      if #out >= 10 then
        break
      end
    end
  end

  if #out == 0 then
    return nil
  end
  return "Diagnostics:\n" .. table.concat(out, "\n")
end

--- Read selection from `<` and `>` buffer marks (1-indexed rows).
--- @param bufnr integer
--- @return table|nil
function M.selection_from_marks(bufnr)
  local s = vim.api.nvim_buf_get_mark(bufnr, "<")
  local e = vim.api.nvim_buf_get_mark(bufnr, ">")
  local start_line, end_line = s[1], e[1]
  if start_line <= 0 or end_line <= 0 then
    return nil
  end
  if start_line > end_line then
    start_line, end_line = end_line, start_line
  end
  local total = vim.api.nvim_buf_line_count(bufnr)
  start_line = math.max(1, math.min(start_line, total))
  end_line = math.max(start_line, math.min(end_line, total))

  local lines = vim.api.nvim_buf_get_lines(bufnr, start_line - 1, end_line, false)
  local text = table.concat(lines, "\n")
  if vim.trim(text) == "" then
    return nil
  end

  return {
    lines = lines,
    text = text,
    start_line = start_line,
    end_line = end_line,
    filetype = vim.bo[bufnr].filetype or "",
    relpath = M.relpath(bufnr),
    filename = M.filename(bufnr),
  }
end

--- Capture active visual selection (or fall back to `<`/`>` marks) and exit visual mode cleanly.
--- @param bufnr integer
--- @return table|nil
function M.capture_selection(bufnr)
  local mode = vim.fn.mode()
  if mode == "v" or mode == "V" or mode == "\22" then
    local vpos = vim.fn.getpos("v")
    local cpos = vim.fn.getpos(".")
    local start_line = math.min(vpos[2], cpos[2])
    local end_line = math.max(vpos[2], cpos[2])
    local lines
    if vim.fn.getregion then
      local ok, region = pcall(vim.fn.getregion, vpos, cpos, { type = mode })
      if ok and type(region) == "table" and #region > 0 then
        lines = region
      end
    end
    if not lines then
      lines = vim.api.nvim_buf_get_lines(bufnr, start_line - 1, end_line, false)
    end
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "nx", false)

    local text = table.concat(lines, "\n")
    if vim.trim(text) == "" then
      return nil
    end
    return {
      lines = lines,
      text = text,
      start_line = start_line,
      end_line = end_line,
      filetype = vim.bo[bufnr].filetype or "",
      relpath = M.relpath(bufnr),
      filename = M.filename(bufnr),
    }
  end

  return M.selection_from_marks(bufnr)
end

--- Format a buffer-level prompt (uses `@relpath` for file buffers, fenced text for scratch buffers).
--- @param bufnr integer
--- @param prompt string
--- @return string, string|nil
function M.format_buffer_prompt(bufnr, prompt)
  local rel = M.relpath(bufnr)
  local parts = { prompt }

  if rel then
    table.insert(parts, "@" .. rel)
  else
    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    local body = table.concat(lines, "\n")
    if vim.trim(body) ~= "" then
      local ft = vim.bo[bufnr].filetype or ""
      table.insert(parts, string.format("Buffer:\n```%s\n%s\n```", ft, body))
    end
  end

  local diag = M.diagnostics_block(bufnr)
  if diag then
    table.insert(parts, diag)
  end

  return table.concat(parts, "\n\n"), rel
end

--- Format a selection prompt with file/range metadata, fenced code, and range diagnostics.
--- @param bufnr integer
--- @param sel table
--- @param prompt string
--- @return string
function M.format_selection_prompt(bufnr, sel, prompt)
  local loc = sel.relpath and ("@" .. sel.relpath) or sel.filename
  local header = string.format("%s (L%d-L%d):", loc, sel.start_line, sel.end_line)
  local code = string.format("```%s\n%s\n```", sel.filetype or "", sel.text)
  local parts = { prompt, header .. "\n" .. code }

  local diag = M.diagnostics_block(bufnr, sel.start_line, sel.end_line)
  if diag then
    table.insert(parts, diag)
  end

  return table.concat(parts, "\n\n")
end

return M
