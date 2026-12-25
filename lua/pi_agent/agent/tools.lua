-- Native Autonomous Agent tools (`read_file`, `grep_search`, `edit_file`, `run_command`)
-- plus dynamic MCP tool registry hook (Phase 4).
local config = require("pi_agent.config")
local diff = require("pi_agent.agent.diff")
local ui = require("pi_agent.ui")

local M = {}

local external_providers = {} -- name -> { schemas = fun():table[], execute = fun(name, args, cb):boolean }

local destructive_patterns = {
  "^%s*sudo%s",
  "%f[%w]rm%s",
  "%f[%w]rmdir%s",
  "%f[%w]mv%s",
  "%f[%w]chmod%s",
  "%f[%w]chown%s",
  "%f[%w]dd%s",
  "%f[%w]mkfs",
  "%f[%w]kill%s",
  "%f[%w]pkill%s",
  "git%s+reset",
  "git%s+clean",
  "git%s+checkout%s+%-%-",
  "git%s+push",
  "git%s+branch%s+%-D",
  ">%s*[%w%./~]",
}

--- Check whether a shell command is potentially destructive or mutating.
--- @param command string
--- @return boolean
function M.is_destructive(command)
  local s = tostring(command or "")
  for _, pat in ipairs(destructive_patterns) do
    if s:find(pat) then
      return true
    end
  end
  return false
end

--- Register an external tool provider (used by Phase 4 MCP client).
--- @param key string
--- @param provider table { schemas: fun():table[], execute: fun(name: string, args: table, cb: fun(result: string)) }
function M.register_provider(key, provider)
  external_providers[key] = provider
end

function M.schemas()
  local list = {
    {
      type = "function",
      ["function"] = {
        name = "read_file",
        description = "Read a file from the project with 1-indexed line numbers.",
        parameters = {
          type = "object",
          required = { "path" },
          properties = {
            path = { type = "string", description = "Relative or absolute path to read." },
            start_line = { type = "integer", description = "Optional 1-indexed start line." },
            end_line = { type = "integer", description = "Optional 1-indexed end line." },
          },
        },
      },
    },
    {
      type = "function",
      ["function"] = {
        name = "grep_search",
        description = "Search file contents in the project using ripgrep (rg).",
        parameters = {
          type = "object",
          required = { "pattern" },
          properties = {
            pattern = { type = "string", description = "Regex or literal pattern to search for." },
            glob = { type = "string", description = "Optional file glob filter, e.g. 'lua/**/*.lua'." },
          },
        },
      },
    },
    {
      type = "function",
      ["function"] = {
        name = "edit_file",
        description = "Modify a file using an exact SEARCH/REPLACE block. Renders a live green/red diff hunk in the user's open Neovim buffer.",
        parameters = {
          type = "object",
          required = { "path", "search", "replace" },
          properties = {
            path = { type = "string", description = "Target file path." },
            search = { type = "string", description = "Exact existing lines to match (empty only when creating a new file)." },
            replace = { type = "string", description = "Replacement lines with exact indentation." },
          },
        },
      },
    },
    {
      type = "function",
      ["function"] = {
        name = "run_command",
        description = "Run a shell command in the workspace root (destructive commands ask user confirmation first).",
        parameters = {
          type = "object",
          required = { "command" },
          properties = {
            command = { type = "string", description = "Shell command to execute." },
          },
        },
      },
    },
  }

  for _, prov in pairs(external_providers) do
    local ok, extra = pcall(prov.schemas)
    if ok and type(extra) == "table" then
      vim.list_extend(list, extra)
    end
  end
  return list
end

function M.gemini_declarations()
  local decls = {}
  for _, s in ipairs(M.schemas()) do
    local fn = s["function"]
    if fn then
      table.insert(decls, {
        name = fn.name,
        description = fn.description,
        parameters = fn.parameters,
      })
    end
  end
  return decls
end

local function exec_read_file(args, cb)
  local path = vim.fn.expand(tostring(args.path or ""))
  -- Prefer live loaded buffer lines if already open in Neovim!
  local bufnr = vim.fn.bufnr(vim.fn.fnamemodify(path, ":p"))
  local lines
  if bufnr ~= -1 and vim.api.nvim_buf_is_loaded(bufnr) then
    lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  elseif vim.fn.filereadable(path) == 1 then
    lines = vim.fn.readfile(path)
  else
    cb("Error: file not found: " .. tostring(args.path))
    return
  end

  local s = math.max(1, tonumber(args.start_line) or 1)
  local e = math.min(#lines, tonumber(args.end_line) or math.min(#lines, s + 250))
  local out = {}
  for i = s, e do
    table.insert(out, string.format("%d: %s", i, lines[i]))
  end
  cb(table.concat(out, "\n"))
end

local function exec_grep_search(args, cb)
  local pat = tostring(args.pattern or "")
  if pat == "" then
    cb("Error: empty grep pattern")
    return
  end
  if vim.fn.executable("rg") == 0 then
    cb("Error: ripgrep (rg) is not installed")
    return
  end
  local argv = { "rg", "--line-number", "--no-heading", "--color=never", "-m", "60" }
  if args.glob and args.glob ~= "" then
    vim.list_extend(argv, { "-g", tostring(args.glob) })
  end
  table.insert(argv, pat)

  vim.system(argv, { text = true }, vim.schedule_wrap(function(res)
    local out = vim.trim((res.stdout or "") .. "\n" .. (res.stderr or ""))
    cb(out ~= "" and out or "No matches found.")
  end))
end

local function exec_edit_file(args, ctx, cb)
  local path = tostring(args.path or "")
  if path == "" and ctx and ctx.source_buf and vim.api.nvim_buf_is_valid(ctx.source_buf) then
    local ok, msg = diff.apply_search_replace(ctx.source_buf, args.search or "", args.replace or "")
    cb((ok and "OK: " or "Error: ") .. msg)
    return
  end
  -- If `path` matches the paired code buffer, apply directly to that buffer so the user sees it live!
  if ctx and ctx.source_buf and vim.api.nvim_buf_is_valid(ctx.source_buf) then
    local src_full = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(ctx.source_buf), ":p")
    local arg_full = vim.fn.fnamemodify(vim.fn.expand(path), ":p")
    if src_full == arg_full then
      local ok, msg = diff.apply_search_replace(ctx.source_buf, args.search or "", args.replace or "")
      cb((ok and "OK: " or "Error: ") .. msg)
      return
    end
  end

  local ok, msg = diff.apply_search_replace(path, args.search or "", args.replace or "")
  if ok and ctx and ctx.code_win and vim.api.nvim_win_is_valid(ctx.code_win) then
    local b = vim.fn.bufnr(vim.fn.fnamemodify(vim.fn.expand(path), ":p"))
    if b ~= -1 then
      pcall(vim.api.nvim_win_set_buf, ctx.code_win, b)
    end
  end
  cb((ok and "OK: " or "Error: ") .. msg)
end

local function exec_run_command(args, cb)
  local command = tostring(args.command or "")
  if command == "" then
    cb("Error: empty command")
    return
  end

  local policy = (config.current.agent and config.current.agent.confirm_commands) or "destructive"
  local needs_confirm = (policy == "always") or (policy == "destructive" and M.is_destructive(command))

  local function run_now()
    vim.system({ "sh", "-c", command }, { text = true }, vim.schedule_wrap(function(res)
      local out = vim.trim((res.stdout or "") .. "\n" .. (res.stderr or ""))
      if #out > 8000 then
        out = out:sub(1, 8000) .. "\n... (output truncated)"
      end
      cb(string.format("exit_code=%d\n%s", res.code or -1, out))
    end))
  end

  if not needs_confirm then
    run_now()
    return
  end

  ui.select({
    { id = "run", label = "Ejecutar comando", icon = "terminal", hint = command },
    { id = "deny", label = "Cancelar ejecución", icon = "cancel", hint = "rechazar" },
  }, {
    title = "Confirmar comando del agente",
    icon = "terminal",
  }, function(choice)
    if choice and choice.id == "run" then
      run_now()
    else
      cb("Command cancelled by user.")
    end
  end)
end

--- Execute a single tool call `{ id, name, arguments }` asynchronously.
--- @param call table { id?: string, name: string, arguments: table|string }
--- @param ctx table|nil { source_buf?: integer, code_win?: integer }
--- @param cb fun(result_text: string)
function M.execute(call, ctx, cb)
  local args = call.arguments
  if type(args) == "string" then
    local ok, decoded = pcall(vim.json.decode, args ~= "" and args or "{}")
    args = (ok and type(decoded) == "table") and decoded or {}
  elseif type(args) ~= "table" then
    args = {}
  end

  local name = call.name
  if name == "read_file" then
    exec_read_file(args, cb)
  elseif name == "grep_search" then
    exec_grep_search(args, cb)
  elseif name == "edit_file" then
    exec_edit_file(args, ctx, cb)
  elseif name == "run_command" then
    exec_run_command(args, cb)
  else
    for _, prov in pairs(external_providers) do
      if prov.owns and prov.owns(name) then
        prov.execute(name, args, cb)
        return
      end
    end
    cb("Error: unknown tool '" .. tostring(name) .. "'")
  end
end

return M
