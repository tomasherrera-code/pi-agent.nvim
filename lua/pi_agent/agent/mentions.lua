-- Context mention expander for Side-by-Side Chat & Autonomous Agent:
-- Supports `@buffer`, `@selection`, `@diagnostics`, `@diff`, and `@file:<path>`.
local context = require("pi_agent.context")

local M = {}

M.tokens = {
  "@buffer",
  "@selection",
  "@diagnostics",
  "@diff",
  "@file:",
}

local function format_numbered_lines(lines, max_lines)
  local limit = math.min(#lines, max_lines or 400)
  local out = {}
  for i = 1, limit do
    out[i] = string.format("%d: %s", i, lines[i])
  end
  if #lines > limit then
    table.insert(out, string.format("... (%d lines truncated)", #lines - limit))
  end
  return table.concat(out, "\n")
end

--- Expand `@` context mentions asynchronously and pass final prompt string to `cb(expanded)`.
--- @param text string
--- @param opts table|nil { source_buf?: integer, selection?: table|nil, cwd?: string }
--- @param cb fun(expanded: string)
function M.resolve(text, opts, cb)
  opts = opts or {}
  local src = opts.source_buf
  local valid_src = src and vim.api.nvim_buf_is_valid(src)
  local attachments = {}

  if valid_src then
    local rel = context.relpath(src) or context.filename(src)
    local ft = vim.bo[src].filetype or "text"
    table.insert(attachments, string.format("Active file beside chat: %s (filetype: %s)", rel, ft))
  end

  if text:find("@buffer", 1, true) and valid_src then
    local rel = context.relpath(src) or context.filename(src)
    local lines = vim.api.nvim_buf_get_lines(src, 0, -1, false)
    table.insert(attachments, string.format("<BUFFER path=%q>\n%s\n</BUFFER>", rel, format_numbered_lines(lines, 500)))
  end

  if text:find("@selection", 1, true) or opts.selection then
    local sel = opts.selection or (valid_src and context.selection_from_marks(src)) or nil
    if sel and sel.text then
      table.insert(
        attachments,
        string.format(
          "<SELECTION file=%q lines=\"%d-%d\">\n%s\n</SELECTION>",
          sel.relpath or sel.filename or "buffer",
          sel.start_line or 1,
          sel.end_line or 1,
          sel.text
        )
      )
    end
  end

  if text:find("@diagnostics", 1, true) and valid_src then
    local diag = context.diagnostics_block(src) or "Diagnostics: none"
    table.insert(attachments, "<DIAGNOSTICS>\n" .. diag .. "\n</DIAGNOSTICS>")
  end

  for fpath in text:gmatch("@file:([%w%._/%-~]+)") do
    local expanded_path = vim.fn.expand(fpath)
    if vim.fn.filereadable(expanded_path) == 1 then
      local flines = vim.fn.readfile(expanded_path)
      table.insert(
        attachments,
        string.format("<FILE path=%q>\n%s\n</FILE>", fpath, format_numbered_lines(flines, 400))
      )
    end
  end

  local function finish()
    if #attachments == 0 then
      cb(text)
    else
      cb(text .. "\n\n---\nContext:\n" .. table.concat(attachments, "\n\n"))
    end
  end

  if text:find("@diff", 1, true) then
    vim.system({ "git", "diff", "--no-color" }, { text = true, cwd = opts.cwd }, vim.schedule_wrap(function(res)
      local d = (res.code == 0 and res.stdout and vim.trim(res.stdout) ~= "") and res.stdout or "(clean working tree)"
      if #d > 12000 then
        d = d:sub(1, 12000) .. "\n... (diff truncated)"
      end
      table.insert(attachments, "<GIT_DIFF>\n" .. d .. "\n</GIT_DIFF>")
      finish()
    end))
    return
  end

  finish()
end

return M
