-- Isolated zero-friction Inline Edit / Inline Prompt module (`:InlineEdit` / `<C-i>`).
-- Reuses `pi_agent.api` (provider/auth resolution), `pi_agent.api.sse` (`curl` + `vim.system`
-- non-blocking SSE streamer), and `pi_agent.api.adapters.{openai,gemini}` without duplicating
-- any HTTP or SSE framing code.
local config = require("pi_agent.config")
local api = require("pi_agent.api")
local sse = require("pi_agent.api.sse")
local openai_adapter = require("pi_agent.api.adapters.openai")
local gemini_adapter = require("pi_agent.api.adapters.gemini")
local theme = require("pi_agent.theme")
local icons = require("pi_agent.icons")

local M = {}

local ns = vim.api.nvim_create_namespace("pi_agent_inline_edit")

local defaults = {
  enabled = true,
  keymap = "<C-i>",
  width = 55,
  context_lines = 35,
  clear_hl_ms = 1500,
  max_tokens = 1024,
  provider = nil, -- nil = reuse active `api.resolve_fim_provider`
  model = nil,
}

local cfg = vim.deepcopy(defaults)
local active_stream = nil
local active_prompt = nil
local hl_clear_seq = 0

local SYSTEM_PROMPT = table.concat({
  "You are an in-buffer code transformation and generation engine inside Neovim.",
  "Return ONLY the raw replacement/generated code that belongs in the target block.",
  "Strict rules:",
  "1. Output ONLY pure code — zero prose, zero explanations, zero comments about what you changed.",
  "2. NEVER wrap the output in markdown fences (no ``` or ```lang).",
  "3. Preserve the exact base indentation and coding style of the surrounding context.",
  "4. Do NOT repeat lines from <CONTEXT_BEFORE> or <CONTEXT_AFTER>.",
}, "\n")

function M.namespace()
  return ns
end

function M.is_streaming()
  return active_stream ~= nil
end

local function ensure_highlight()
  vim.api.nvim_set_hl(0, "PiAgentInlineEditHl", { link = "DiffAdd", default = true })
end

--- Clear temporary modified-line highlights on `bufnr` (or all buffers when nil).
--- @param bufnr integer|nil
function M.clear_highlights(bufnr)
  if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
    pcall(vim.api.nvim_buf_clear_namespace, bufnr, ns, 0, -1)
    return
  end
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) then
      pcall(vim.api.nvim_buf_clear_namespace, b, ns, 0, -1)
    end
  end
end

local function mark_lines(bufnr, start0, end0)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  ensure_highlight()
  vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)
  local total = vim.api.nvim_buf_line_count(bufnr)
  local last = math.min(total - 1, math.max(start0, end0 - 1))
  for row0 = start0, last do
    pcall(vim.api.nvim_buf_set_extmark, bufnr, ns, row0, 0, {
      line_hl_group = "PiAgentInlineEditHl",
      priority = 150,
    })
  end
end

local function schedule_auto_clear(bufnr)
  hl_clear_seq = hl_clear_seq + 1
  local seq = hl_clear_seq

  vim.defer_fn(function()
    if seq == hl_clear_seq then
      M.clear_highlights(bufnr)
    end
  end, cfg.clear_hl_ms or 1500)

  if vim.api.nvim_buf_is_valid(bufnr) then
    vim.api.nvim_create_autocmd("InsertEnter", {
      buffer = bufnr,
      once = true,
      callback = function()
        M.clear_highlights(bufnr)
      end,
    })
  end
end

--- Strip accidental markdown fences (` ```lang ... ``` `) from streamed LLM code.
--- Returns `nil` while only an incomplete opening fence has arrived so the buffer never flashes empty.
--- @param raw string
--- @param is_final boolean
--- @return string|nil
local function sanitize_code(raw, is_final)
  if not raw or raw == "" then
    return nil
  end
  local s = raw:gsub("\r\n", "\n")

  if s:match("^%s*```") then
    local nl = s:find("\n", 1, true)
    if not nl then
      if not is_final then
        return nil
      end
      s = s:gsub("^%s*```[^\n]*", "")
    else
      s = s:sub(nl + 1)
    end
  end

  if not is_final then
    -- Hold back a trailing partial closing fence (`\n``) until more bytes arrive.
    s = s:gsub("\n[ \t]*`+$", "")
  end
  s = s:gsub("\n?[ \t]*```+%s*$", "")
  s = s:gsub("^```+%s*", "")

  -- Single-line "`code`" backtick wrapper guard (avoids touching multiline template literals).
  if is_final and not s:find("\n", 1, true) and s:match("^`[^`]+`$") then
    s = s:sub(2, -2)
  end

  s = s:gsub("\n$", "")
  if s == "" and not is_final then
    return nil
  end
  return s
end

local function build_user_prompt(ctx, instruction)
  local ft = ctx.filetype ~= "" and ctx.filetype or "text"
  local parts = {
    string.format("Filetype: %s", ft),
    "<CONTEXT_BEFORE>\n" .. table.concat(ctx.before_lines, "\n") .. "\n</CONTEXT_BEFORE>",
  }

  if ctx.is_empty_line then
    local indent = (ctx.target_lines[1] or ""):match("^%s*") or ""
    table.insert(
      parts,
      string.format("<TARGET_CURSOR base_indent=%q>\n(empty line — generate new code here)\n</TARGET_CURSOR>", indent)
    )
  else
    table.insert(parts, "<CODE_TO_EDIT>\n" .. table.concat(ctx.target_lines, "\n") .. "\n</CODE_TO_EDIT>")
  end

  table.insert(parts, "<CONTEXT_AFTER>\n" .. table.concat(ctx.after_lines, "\n") .. "\n</CONTEXT_AFTER>")
  table.insert(parts, "Instruction: " .. instruction)
  return table.concat(parts, "\n\n")
end

local function build_chat_request(provider, user_prompt)
  local max_tokens = cfg.max_tokens or 1024
  local api_type = provider.api_type or "openai"

  if api_type == "gemini" or api_type == "google-generative-ai" then
    local base = (provider.base_url or "https://generativelanguage.googleapis.com/v1beta"):gsub("/+$", "")
    local model = provider.model or "gemini-2.5-flash-lite"
    local url = provider.endpoint or string.format("%s/models/%s:streamGenerateContent?alt=sse", base, model)
    local headers = { "Content-Type: application/json", "Accept: text/event-stream" }
    if provider.api_key and provider.api_key ~= "" then
      table.insert(headers, "x-goog-api-key: " .. provider.api_key)
    end
    for k, v in pairs(provider.headers or {}) do
      table.insert(headers, string.format("%s: %s", k, v))
    end
    return {
      url = url,
      method = "POST",
      headers = headers,
      timeout_ms = 30000,
      body = {
        systemInstruction = { parts = { { text = SYSTEM_PROMPT } } },
        contents = { { role = "user", parts = { { text = user_prompt } } } },
        generationConfig = { temperature = 0.1, maxOutputTokens = max_tokens },
      },
    }, gemini_adapter.extract_delta
  end

  local url = provider.endpoint
    or ((provider.base_url or "https://api.openai.com/v1"):gsub("/+$", "") .. "/chat/completions")
  local headers = { "Content-Type: application/json", "Accept: text/event-stream" }
  if provider.api_key and provider.api_key ~= "" then
    table.insert(headers, "Authorization: Bearer " .. provider.api_key)
  end
  for k, v in pairs(provider.headers or {}) do
    table.insert(headers, string.format("%s: %s", k, v))
  end

  return {
    url = url,
    method = "POST",
    headers = headers,
    timeout_ms = 30000,
    body = {
      model = provider.model,
      stream = true,
      temperature = 0.1,
      max_tokens = max_tokens,
      messages = {
        { role = "system", content = SYSTEM_PROMPT },
        { role = "user", content = user_prompt },
      },
    },
  }, openai_adapter.extract_delta
end

local function resolve_provider(cb)
  local prev_p, prev_m
  local ccfg = config.current.completion
  if ccfg and (cfg.provider or cfg.model) then
    prev_p, prev_m = ccfg.provider, ccfg.model
    if cfg.provider then
      ccfg.provider = cfg.provider
    end
    if cfg.model then
      ccfg.model = cfg.model
    end
  end

  api.resolve_fim_provider(function(resolved, err)
    if ccfg and (cfg.provider or cfg.model) then
      ccfg.provider, ccfg.model = prev_p, prev_m
    end
    cb(resolved, err)
  end)
end

local function capture_target_context(bufnr, start_line, end_line)
  local total = vim.api.nvim_buf_line_count(bufnr)
  start_line = math.max(1, math.min(start_line, total))
  end_line = math.max(start_line, math.min(end_line, total))

  local ctx_n = cfg.context_lines or 35
  local before_start = math.max(0, start_line - 1 - ctx_n)
  local after_end = math.min(total, end_line + ctx_n)

  local before_lines = vim.api.nvim_buf_get_lines(bufnr, before_start, start_line - 1, false)
  local target_lines = vim.api.nvim_buf_get_lines(bufnr, start_line - 1, end_line, false)
  local after_lines = vim.api.nvim_buf_get_lines(bufnr, end_line, after_end, false)
  local is_empty = (#target_lines == 1 and vim.trim(target_lines[1] or "") == "")

  return {
    bufnr = bufnr,
    start_line = start_line,
    end_line = end_line,
    filetype = vim.bo[bufnr].filetype or "",
    before_lines = before_lines,
    target_lines = target_lines,
    after_lines = after_lines,
    is_empty_line = is_empty,
  }
end

function M.cancel()
  if active_stream then
    local s = active_stream
    active_stream = nil
    pcall(s.cancel)
  end
end

local function execute_stream(ctx, instruction)
  M.cancel()
  M.clear_highlights(ctx.bufnr)

  local bufnr = ctx.bufnr
  local start0 = ctx.start_line - 1
  local cur_end0 = ctx.end_line
  local first_write = true
  local last_lines = nil
  local accumulated = ""
  local flush_scheduled = false
  local stream_token = {}
  active_stream = { cancel = function() end, token = stream_token }

  local function apply_buffer_update(is_final)
    flush_scheduled = false
    if not vim.api.nvim_buf_is_valid(bufnr) or not vim.bo[bufnr].modifiable then
      return
    end
    local cleaned = sanitize_code(accumulated, is_final)
    if cleaned == nil then
      return
    end
    local new_lines = vim.split(cleaned, "\n", { plain = true })
    if last_lines and vim.deep_equal(new_lines, last_lines) then
      return
    end

    vim.api.nvim_buf_call(bufnr, function()
      if first_write then
        -- Seal an explicit undo boundary before the first AI chunk so `u` undoes
        -- exclusively this generation and never merges with prior user typing.
        vim.bo[bufnr].undolevels = vim.bo[bufnr].undolevels
        first_write = false
      else
        pcall(vim.cmd, "silent! undojoin")
      end
      vim.api.nvim_buf_set_lines(bufnr, start0, cur_end0, false, new_lines)
    end)

    cur_end0 = start0 + #new_lines
    last_lines = new_lines
    mark_lines(bufnr, start0, cur_end0)
  end

  local user_prompt = build_user_prompt(ctx, instruction)

  resolve_provider(function(provider, err)
    if not active_stream or active_stream.token ~= stream_token then
      return
    end
    if not provider then
      active_stream = nil
      vim.schedule(function()
        vim.api.nvim_echo({ { " pi inline-edit: " .. tostring(err or "sin proveedor"), "DiagnosticError" } }, false, {})
      end)
      return
    end

    local req, extract_delta = build_chat_request(provider, user_prompt)
    local handle = sse.stream_request(req, {
      on_data = function(payload)
        if not active_stream or active_stream.token ~= stream_token then
          return
        end
        local ok, decoded = pcall(vim.json.decode, payload)
        if not ok or type(decoded) ~= "table" then
          return
        end
        local delta = extract_delta(decoded)
        if delta and delta ~= "" then
          accumulated = accumulated .. delta
          if not flush_scheduled then
            flush_scheduled = true
            vim.schedule(function()
              if active_stream and active_stream.token == stream_token then
                apply_buffer_update(false)
              end
            end)
          end
        end
      end,
      on_done = function()
        vim.schedule(function()
          if not active_stream or active_stream.token ~= stream_token then
            return
          end
          apply_buffer_update(true)
          active_stream = nil
          schedule_auto_clear(bufnr)
        end)
      end,
      on_error = function(stream_err)
        vim.schedule(function()
          if not active_stream or active_stream.token ~= stream_token then
            return
          end
          active_stream = nil
          M.clear_highlights(bufnr)
          vim.api.nvim_echo({ { " pi inline-edit: " .. tostring(stream_err), "DiagnosticError" } }, false, {})
        end)
      end,
    })

    if active_stream and active_stream.token == stream_token then
      active_stream.cancel = handle.cancel
    else
      handle.cancel()
    end
  end)
end

--- Submit the currently open Inline Edit prompt programmatically (used by `<CR>` and headless tests).
function M._submit_active()
  if active_prompt and active_prompt.submit then
    active_prompt.submit()
  end
end

--- Open the compact cursor-relative floating prompt (or run directly if `cmd_opts.args` is given).
--- @param cmd_opts table|nil user-command table `{ args?, range?, line1?, line2? }`
--- @return integer|nil win, integer|nil buf
function M.prompt(cmd_opts)
  local target_win = vim.api.nvim_get_current_win()
  local target_buf = vim.api.nvim_get_current_buf()
  if vim.bo[target_buf].buftype ~= "" or not vim.bo[target_buf].modifiable then
    return nil, nil
  end

  local start_line, end_line
  local mode = vim.fn.mode()
  if mode == "v" or mode == "V" or mode == "\22" then
    local v_line = vim.fn.line("v")
    local c_line = vim.fn.line(".")
    start_line = math.min(v_line, c_line)
    end_line = math.max(v_line, c_line)
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "nx", false)
  elseif cmd_opts and cmd_opts.range and cmd_opts.range > 0 then
    start_line = cmd_opts.line1
    end_line = cmd_opts.line2
  else
    local cur = vim.api.nvim_win_get_cursor(target_win)[1]
    start_line, end_line = cur, cur
  end

  local ctx = capture_target_context(target_buf, start_line, end_line)

  if cmd_opts and cmd_opts.args and vim.trim(cmd_opts.args) ~= "" then
    execute_stream(ctx, vim.trim(cmd_opts.args))
    return nil, nil
  end

  if active_prompt and active_prompt.close then
    active_prompt.close()
  end

  theme.apply()
  local pbuf = vim.api.nvim_create_buf(false, true)
  vim.bo[pbuf].buftype = "nofile"
  vim.bo[pbuf].bufhidden = "wipe"
  vim.bo[pbuf].swapfile = false

  local scope_tag = (start_line ~= end_line) and string.format("L%d-%d", start_line, end_line)
    or (ctx.is_empty_line and "generar" or string.format("L%d", start_line))
  local title = " " .. icons.prefix("edit") .. "Inline · " .. scope_tag .. " "
  local width = math.min(cfg.width or 55, math.max(24, vim.o.columns - 4))

  local pwin = vim.api.nvim_open_win(pbuf, true, {
    relative = "cursor",
    row = 1,
    col = 0,
    width = width,
    height = 1,
    style = "minimal",
    border = "rounded",
    title = title,
    title_pos = "left",
  })

  vim.wo[pwin].number = false
  vim.wo[pwin].relativenumber = false
  vim.wo[pwin].signcolumn = "no"
  vim.wo[pwin].statuscolumn = ""
  vim.wo[pwin].wrap = false
  local whl = theme.get_winhighlight()
  if whl ~= "" then
    vim.wo[pwin].winhighlight = whl
  end

  local closed = false
  local function close_win()
    if closed then
      return
    end
    closed = true
    active_prompt = nil
    if #vim.api.nvim_list_uis() > 0 then
      vim.cmd("stopinsert")
    end
    if vim.api.nvim_win_is_valid(pwin) then
      pcall(vim.api.nvim_win_close, pwin, true)
    end
    if vim.api.nvim_win_is_valid(target_win) then
      pcall(vim.api.nvim_set_current_win, target_win)
    end
  end

  local function submit()
    if closed then
      return
    end
    local lines = vim.api.nvim_buf_get_lines(pbuf, 0, -1, false)
    local instruction = vim.trim(table.concat(lines, " "))
    close_win()
    if instruction ~= "" then
      vim.schedule(function()
        execute_stream(ctx, instruction)
      end)
    end
  end

  active_prompt = { close = close_win, submit = submit, win = pwin, buf = pbuf }

  local map_opts = { buffer = pbuf, nowait = true, silent = true }
  vim.keymap.set({ "i", "n" }, "<CR>", submit, map_opts)
  vim.keymap.set({ "i", "n" }, "<Esc>", close_win, map_opts)
  vim.keymap.set({ "i", "n" }, "<C-c>", close_win, map_opts)
  vim.keymap.set("n", "q", close_win, map_opts)

  if #vim.api.nvim_list_uis() > 0 then
    vim.cmd("startinsert")
  end

  return pwin, pbuf
end

--- Initialize `:InlineEdit` command and `<C-i>` (`n` and `v`) keymap.
--- @param opts table|nil
function M.setup(opts)
  local user_opts = opts or (config.current and config.current.inline_edit) or {}
  cfg = vim.tbl_deep_extend("force", vim.deepcopy(defaults), user_opts)
  if cfg.enabled == false then
    return
  end

  ensure_highlight()

  vim.api.nvim_create_user_command("InlineEdit", function(cmd)
    M.prompt(cmd)
  end, {
    nargs = "?",
    range = true,
    desc = "Zero-friction inline AI edit/generate at cursor or visual selection",
  })

  if cfg.keymap and cfg.keymap ~= false and cfg.keymap ~= "" then
    vim.keymap.set({ "n", "v" }, cfg.keymap, function()
      M.prompt()
    end, {
      silent = true,
      desc = "pi-agent: Inline Edit prompt",
    })
  end
end

return M
