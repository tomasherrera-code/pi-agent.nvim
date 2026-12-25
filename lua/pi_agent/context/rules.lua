-- Phase 4: Automatic Project Instructions / Rules loader.
-- Discovers the workspace root via `.git` (or rule files) and loads `.nvim-ai.md`,
-- `.cursorrules`, and/or `AGENTS.md` with `mtime` caching so disk I/O stays minimal.
local config = require("pi_agent.config")

local M = {}

local uv = vim.uv or vim.loop
local cache = {} -- root -> { signature = string, content = string }

local default_files = { ".nvim-ai.md", ".cursorrules", "AGENTS.md" }

local function detect_root(bufnr)
  local markers = { ".git", ".nvim-ai.md", ".cursorrules", "AGENTS.md" }
  if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
    local name = vim.api.nvim_buf_get_name(bufnr)
    if name ~= "" and vim.fs and vim.fs.root then
      local r = vim.fs.root(name, markers)
      if r then
        return r
      end
    end
  end
  if vim.fs and vim.fs.root then
    local r = vim.fs.root(vim.fn.getcwd(), markers)
    if r then
      return r
    end
  end
  return vim.fn.getcwd()
end

--- Load project instruction files from the detected repository root.
--- @param bufnr integer|nil
--- @return string
function M.load(bufnr)
  local rcfg = (config.current and config.current.rules) or {}
  if rcfg.enabled == false then
    return ""
  end

  local root = detect_root(bufnr)
  if not root or root == "" then
    return ""
  end

  local files = rcfg.files or default_files
  local max_bytes = rcfg.max_bytes or 16384
  local sig_parts = {}
  local existing_paths = {}

  for _, fname in ipairs(files) do
    local full = root .. "/" .. fname
    local st = uv.fs_stat(full)
    if st and st.type == "file" then
      table.insert(sig_parts, string.format("%s:%d:%d", fname, st.mtime.sec or 0, st.size or 0))
      table.insert(existing_paths, { name = fname, path = full })
    end
  end

  if #existing_paths == 0 then
    return ""
  end

  local sig = table.concat(sig_parts, "|")
  if cache[root] and cache[root].signature == sig then
    return cache[root].content
  end

  local sections = {}
  local used = 0
  for _, item in ipairs(existing_paths) do
    if used >= max_bytes then
      break
    end
    local ok, lines = pcall(vim.fn.readfile, item.path)
    if ok and type(lines) == "table" then
      local body = vim.trim(table.concat(lines, "\n"))
      if body ~= "" then
        local rem = max_bytes - used
        if #body > rem then
          body = body:sub(1, rem) .. "\n... (truncated)"
        end
        used = used + #body
        table.insert(sections, string.format("[%s]\n%s", item.name, body))
      end
    end
  end

  local combined = table.concat(sections, "\n\n")
  cache[root] = { signature = sig, content = combined }
  return combined
end

function M.clear_cache()
  cache = {}
end

return M
