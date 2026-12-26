-- Unified "At the Cursor" AI module (`<leader>aa`, `<C-i>`, `:InlineEdit`, `:Pi cursor`).
-- Invokes the AI directly over the cursor line or visual selection to ask questions OR request edits:
--   * Questions (`<<ANSWER>>`): stream as virtual lines directly below the cursor line WITHOUT modifying the file.
--   * Code additions/changes (`<<INSERT>>` / `<<REPLACE>>`): stream directly into the buffer UNSAVED with a
--     single atomic `u` undo step (`undolevels` boundary + `undojoin`) and auto-fading line highlight.
local config = require("pi_agent.config")
local api = require("pi_agent.api")
local sse = require("pi_agent.api.sse")
local openai_adapter = require("pi_agent.api.adapters.openai")
local gemini_adapter = require("pi_agent.api.adapters.gemini")
local theme = require("pi_agent.theme")
local icons = require("pi_agent.icons")
local spinner = require("pi_agent.ui.spinner")
local typewriter = require("pi_agent.ui.typewriter")

local M = {}

local ns = vim.api.nvim_create_namespace("pi_agent_inline_edit")

local defaults = {
  enabled = true,
  keymap = "<C-i>",
  width = 55,
  context_lines = 35,
  clear_hl_ms = 1500,
  max_tokens = 1024,
  provider = nil,
  model = nil,
}

local cfg = vim.deepcopy(defaults)
local active_stream = nil
local active_prompt = nil
local hl_clear_seq = 0
local virtual_answer_bufs = {}

local SYSTEM_PROMPT = table.concat({
  "You are an 'At the Cursor' AI assistant inside Neovim. The user invokes you on a cursor line or selected block either to ASK A QUESTION or to WRITE / MODIFY CODE.",
  "Choose ONE mode on the very first line of your output:",
  "",
  "1. QUESTION / EXPLANATION (user asks what code does, why an error happens, review, etc., without asking to modify the buffer):",
  "   First line MUST be: <<ANSWER>>",
  "   Followed by a concise, direct explanation in the user's language (no surrounding markdown document header needed).",
  "",
  "2. ADD / INSERT NEW CODE (user asks to add/create/generate new code while on an existing non-empty line that should NOT be deleted):",
  "   First line MUST be: <<INSERT>>",
  "   Followed ONLY by the raw new code to insert below the cursor line (no ``` fences, no prose, exact indentation).",
  "",
  "3. EDIT / REPLACE CODE (user asks to change/fix/refactor the selected block or current line, or the target cursor line is empty):",
  "   First line MUST be: <<REPLACE>>",
  "   Followed ONLY by the raw replacement code (no ``` fences, no prose, exact base indentation, do NOT repeat <CONTEXT_BEFORE> or <CONTEXT_AFTER>).",
}, "\n")

function M.namespace()
  return ns
end

function M.is_streaming()
  return active_stream ~= nil or typewriter.is_active()
end

function M.has_virtual_answer(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  return virtual_answer_bufs[bufnr] == true
end

local function ensure_highlights()
  vim.api.nvim_set_hl(0, "PiAgentInlineEditHl", { link = "DiffAdd", default = true })
  vim.api.nvim_set_hl(0, "PiAgentAnswerVirt", { link = "DiagnosticInfo", default = true })
end

local function clear_answer_keymaps(bufnr)
  if virtual_answer_bufs[bufnr] then
    virtual_answer_bufs[bufnr] = nil
    if vim.api.nvim_buf_is_valid(bufnr) then
      pcall(vim.keymap.del, "n", "q", { buffer = bufnr })
      pcall(vim.keymap.del, "n", "<Esc>", { buffer = bufnr })
    end
  end
end

--- Clear temporary modified-line highlights and/or virtual answer lines on `bufnr`.
--- @param bufnr integer|nil
function M.clear_highlights(bufnr)
  if bufnr then
    clear_answer_keymaps(bufnr)
    if vim.api.nvim_buf_is_valid(bufnr) then
      pcall(vim.api.nvim_buf_clear_namespace, bufnr, ns, 0, -1)
    end
    return
  end
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    clear_answer_keymaps(b)
    if vim.api.nvim_buf_is_valid(b) then
      pcall(vim.api.nvim_buf_clear_namespace, b, ns, 0, -1)
    end
  end
end

M.dismiss_answer = M.clear_highlights

local function wrap_text_line(line, max_w)
  if vim.fn.strdisplaywidth(line) <= max_w then
    return { line }
  end
  local out = {}
  local cur = ""
  for word in line:gmatch("%S+") do
    local candidate = (cur == "") and word or (cur .. " " .. word)
    if vim.fn.strdisplaywidth(candidate) > max_w and cur ~= "" then
      table.insert(out, cur)
      cur = word
    else
      cur = candidate
    end
  end
  if cur ~= "" then
    table.insert(out, cur)
  end
  return #out > 0 and out or { line }
end

local function render_virtual_answer(bufnr, anchor_line1, text, is_final)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  ensure_highlights()
  local total = vim.api.nvim_buf_line_count(bufnr)
  local row0 = math.max(0, math.min(anchor_line1 - 1, total - 1))
  local max_w = math.max(36, math.min(82, vim.o.columns - 10))

  local vlines = {}
  local raw_lines = vim.split((text or ""):gsub("\r\n", "\n"), "\n", { plain = true })
  for _, rl in ipairs(raw_lines) do
    for _, wl in ipairs(wrap_text_line(rl, max_w)) do
      table.insert(vlines, {
        { "  │ ", "PiAgentIcon" },
        { wl, "PiAgentAnswerVirt" },
      })
    end
  end

  if is_final then
    table.insert(vlines, {
      { "  ╰─ ", "PiAgentIcon" },
      { "q / Esc cerrar respuesta", "PiAgentMuted" },
    })
  end

  if #vlines == 0 then
    return
  end

  vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)
  pcall(vim.api.nvim_buf_set_extmark, bufnr, ns, row0, 0, {
    virt_lines = vlines,
    priority = 250,
  })

  if not virtual_answer_bufs[bufnr] then
    virtual_answer_bufs[bufnr] = true
    local dismiss = function()
      M.clear_highlights(bufnr)
    end
    vim.keymap.set("n", "q", dismiss, {
      buffer = bufnr,
      nowait = true,
      silent = true,
      desc = "pi-agent: Close virtual answer",
    })
    vim.keymap.set("n", "<Esc>", dismiss, {
      buffer = bufnr,
      nowait = true,
      silent = true,
      desc = "pi-agent: Dismiss virtual answer",
    })
    vim.api.nvim_create_autocmd("InsertEnter", {
      buffer = bufnr,
      once = true,
      callback = dismiss,
    })
  end
end

local function mark_lines(bufnr, start0, end0)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  ensure_highlights()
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
    if seq == hl_clear_seq and not virtual_answer_bufs[bufnr] then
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
    s = s:gsub("\n[ \t]*`+$", "")
  end
  s = s:gsub("\n?[ \t]*```+%s*$", "")
  s = s:gsub("^```+%s*", "")

  if is_final and not s:find("\n", 1, true) and s:match("^`[^`]+`$") then
    s = s:sub(2, -2)
  end

  s = s:gsub("\n$", "")
  if s == "" and not is_final then
    return nil
  end
  return s
end

--- Classify streamed output into `"answer"`, `"insert"`, or `"replace"` + payload.
--- Holds back output while a partial leading `<<...>>` header is still arriving.
--- @param raw string
--- @param is_final boolean
--- @return string|nil mode, string|nil payload
local function classify_stream(raw, is_final)
  if not raw or raw == "" then
    return nil, nil
  end
  local s = raw:gsub("\r\n", "\n")
  local trimmed = s:gsub("^%s+", "")

  if trimmed:sub(1, 2) == "<<" and not trimmed:find(">>", 1, true) then
    if not is_final and #trimmed < 18 then
      return nil, nil
    end
  end

  local tag, rest = trimmed:match("^<<([A-Z_]+)>>[ \t]*\n?(.*)$")
  if tag == "ANSWER" then
    local ans = vim.trim(rest or "")
    if ans == "" and not is_final then
      return "answer", nil
    end
    return "answer", rest:gsub("^\n+", ""):gsub("%s+$", "")
  elseif tag == "INSERT" then
    return "insert", sanitize_code(rest, is_final)
  elseif tag == "REPLACE" or tag == "CODE" then
    return "replace", sanitize_code(rest, is_final)
  end

  return "replace", sanitize_code(s, is_final)
end

local function build_user_prompt(ctx, instruction)
  local ft = ctx.filetype ~= "" and ctx.filetype or "text"
  local parts = {
    string.format("Filetype: %s | Selection mode: %s", ft, ctx.is_visual and "visual_selection" or "cursor_line"),
    "<CONTEXT_BEFORE>\n" .. table.concat(ctx.before_lines, "\n") .. "\n</CONTEXT_BEFORE>",
  }

  if ctx.is_empty_line then
    local indent = (ctx.target_lines[1] or ""):match("^%s*") or ""
    table.insert(
      parts,
      string.format("<TARGET_CURSOR base_indent=%q>\n(empty line — generate new code here with <<REPLACE>>)\n</TARGET_CURSOR>", indent)
    )
  else
    table.insert(parts, "<TARGET_CODE>\n" .. table.concat(ctx.target_lines, "\n") .. "\n</TARGET_CODE>")
  end

  table.insert(parts, "<CONTEXT_AFTER>\n" .. table.concat(ctx.after_lines, "\n") .. "\n</CONTEXT_AFTER>")
  table.insert(parts, "User prompt at cursor: " .. instruction)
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

local function capture_target_context(bufnr, start_line, end_line, is_visual)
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
    is_visual = is_visual == true,
    filetype = vim.bo[bufnr].filetype or "",
    before_lines = before_lines,
    target_lines = target_lines,
    after_lines = after_lines,
    is_empty_line = is_empty,
  }
end

function M.cancel(opts)
  spinner.stop()
  typewriter.abort(opts)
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
  local winid = ctx.winid
  local locked_mode = nil
  local start0 = nil
  local cur_end0 = nil
  local first_write = true
  local last_lines = nil
  local tw_session = nil
  local accumulated = ""
  local flush_scheduled = false
  local got_first_chunk = false
  local stream_token = {}
  active_stream = { cancel = function() end, token = stream_token }

  -- Phase 3: Show animated virtual-text spinner at cursor or end of visual selection block.
  spinner.start(bufnr, ctx.end_line)

  local function use_typewriter()
    local acfg = config.current and config.current.animation
    return not acfg or acfg.enabled ~= false
  end

  local function ensure_bounds()
    if not start0 then
      if locked_mode == "insert" and not ctx.is_visual and not ctx.is_empty_line then
        start0 = ctx.end_line
        cur_end0 = ctx.end_line
      else
        start0 = ctx.start_line - 1
        cur_end0 = ctx.end_line
      end
    end
  end

  local function apply_update(is_final)
    flush_scheduled = false
    if not vim.api.nvim_buf_is_valid(bufnr) then
      spinner.stop(bufnr)
      return
    end

    local mode, payload = classify_stream(accumulated, is_final)
    if not mode then
      return
    end
    locked_mode = locked_mode or mode

    if locked_mode == "answer" then
      if payload and payload ~= "" then
        render_virtual_answer(bufnr, ctx.end_line, payload, is_final)
      end
      return
    end

    if not vim.bo[bufnr].modifiable or payload == nil then
      return
    end

    ensure_bounds()

    if use_typewriter() then
      if not tw_session then
        tw_session = typewriter.start({
          bufnr = bufnr,
          winid = winid,
          start_row0 = start0,
          end_row0 = cur_end0,
          on_complete = function(s0, e0)
            if vim.api.nvim_buf_is_valid(bufnr) then
              mark_lines(bufnr, s0, e0)
              schedule_auto_clear(bufnr)
            end
          end,
        })
      end
      if is_final then
        tw_session:finish(payload)
      else
        tw_session:set_target(payload)
      end
      return
    end

    local new_lines = vim.split(payload, "\n", { plain = true })
    if last_lines and vim.deep_equal(new_lines, last_lines) then
      return
    end

    vim.api.nvim_buf_call(bufnr, function()
      if first_write then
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
        spinner.stop(bufnr)
        vim.api.nvim_echo({ { " pi cursor: " .. tostring(err or "sin proveedor"), "DiagnosticError" } }, false, {})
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
          if not got_first_chunk then
            got_first_chunk = true
            vim.schedule(function()
              spinner.stop(bufnr)
            end)
          end
          accumulated = accumulated .. delta
          if not flush_scheduled then
            flush_scheduled = true
            vim.schedule(function()
              if active_stream and active_stream.token == stream_token then
                apply_update(false)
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
          spinner.stop(bufnr)
          apply_update(true)
          active_stream = nil
          if locked_mode ~= "answer" and not use_typewriter() then
            schedule_auto_clear(bufnr)
          end
        end)
      end,
      on_error = function(stream_err)
        vim.schedule(function()
          if not active_stream or active_stream.token ~= stream_token then
            return
          end
          spinner.stop(bufnr)
          typewriter.abort()
          active_stream = nil
          M.clear_highlights(bufnr)
          vim.api.nvim_echo({ { " pi cursor: " .. tostring(stream_err), "DiagnosticError" } }, false, {})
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

function M._submit_active()
  if active_prompt and active_prompt.submit then
    active_prompt.submit()
  end
end

--- Open the compact "At the Cursor" floating prompt (ask a question OR request code changes).
--- @param cmd_opts table|nil `{ args?, range?, line1?, line2? }`
--- @return integer|nil win, integer|nil buf
function M.prompt(cmd_opts)
  local target_win = vim.api.nvim_get_current_win()
  local target_buf = vim.api.nvim_get_current_buf()
  if vim.bo[target_buf].buftype ~= "" or not vim.bo[target_buf].modifiable then
    vim.api.nvim_echo({
      { " pi: abrí un buffer de código editable para usar el agente en el cursor", "Comment" },
    }, false, {})
    return nil, nil
  end

  local start_line, end_line
  local is_visual = false
  local mode = vim.fn.mode()
  if mode == "v" or mode == "V" or mode == "\22" then
    local v_line = vim.fn.line("v")
    local c_line = vim.fn.line(".")
    start_line = math.min(v_line, c_line)
    end_line = math.max(v_line, c_line)
    is_visual = true
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "nx", false)
  elseif cmd_opts and cmd_opts.range and cmd_opts.range > 0 then
    start_line = cmd_opts.line1
    end_line = cmd_opts.line2
    is_visual = true
  else
    local cur = vim.api.nvim_win_get_cursor(target_win)[1]
    start_line, end_line = cur, cur
  end

  local ctx = capture_target_context(target_buf, start_line, end_line, is_visual)
  ctx.winid = target_win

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

  local scope_tag = is_visual and string.format("L%d-%d", start_line, end_line)
    or string.format("L%d", start_line)
  local title = " " .. icons.prefix("edit") .. "Cursor · " .. scope_tag .. " (preguntar o editar) "
  local width = math.min(cfg.width or 55, math.max(24, vim.o.columns - 4))
  if cfg.width == 55 or not cfg.width then
    width = math.min(55, math.max(24, vim.o.columns - 4))
  end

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
  vim.keymap.set({ "i", "n" }, "<CR>", submit, vim.tbl_extend("force", map_opts, { desc = "pi-agent: Submit cursor prompt" }))
  vim.keymap.set({ "i", "n" }, "<Esc>", close_win, vim.tbl_extend("force", map_opts, { desc = "pi-agent: Cancel cursor prompt" }))
  vim.keymap.set({ "i", "n" }, "<C-c>", close_win, vim.tbl_extend("force", map_opts, { desc = "pi-agent: Cancel cursor prompt" }))
  vim.keymap.set("n", "q", close_win, vim.tbl_extend("force", map_opts, { desc = "pi-agent: Close cursor prompt" }))

  if #vim.api.nvim_list_uis() > 0 then
    vim.cmd("startinsert")
  end

  return pwin, pbuf
end

--- Explain the active visual selection (or current line) as non-mutating virtual lines below the block.
--- @param range_opts table|nil `{ line1: integer, line2: integer }`
function M.explain_selection(range_opts)
  local opts = { args = "Explicá de forma clara y concisa qué hace este bloque de código." }
  if range_opts and range_opts.line1 and range_opts.line2 then
    opts.range = 2
    opts.line1 = range_opts.line1
    opts.line2 = range_opts.line2
  end
  M.prompt(opts)
end

--- Refactor the active visual selection (or current line) with progressive typewriter streaming.
--- @param range_opts table|nil `{ line1: integer, line2: integer }`
function M.refactor_selection(range_opts)
  local opts = { args = "Refactorizá y mejorá la claridad y calidad de este código manteniendo su comportamiento exacto." }
  if range_opts and range_opts.line1 and range_opts.line2 then
    opts.range = 2
    opts.line1 = range_opts.line1
    opts.line2 = range_opts.line2
  end
  M.prompt(opts)
end

function M.setup(opts)
  local user_opts = opts or (config.current and config.current.inline_edit) or {}
  cfg = vim.tbl_deep_extend("force", vim.deepcopy(defaults), user_opts)
  if cfg.enabled == false then
    return
  end

  ensure_highlights()

  vim.api.nvim_create_user_command("InlineEdit", function(cmd)
    M.prompt(cmd)
  end, {
    nargs = "?",
    range = true,
    desc = "At-the-Cursor AI: ask a question (virtual answer below line) or stream unsaved buffer edits (`u` to undo)",
  })

  if cfg.keymap and cfg.keymap ~= false and cfg.keymap ~= "" then
    vim.keymap.set({ "n", "v" }, cfg.keymap, function()
      M.prompt()
    end, {
      silent = true,
      desc = "pi-agent: Inline Edit / At-the-Cursor prompt",
    })
  end
end

return M
