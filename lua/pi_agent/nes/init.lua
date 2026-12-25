-- Phase 2: Next Edit Suggestions (NES).
-- Tracks recent buffer edits (`TextChanged` / `BufWritePost`), predicts the next
-- logical modification in another line of the buffer (imports, call sites, types),
-- renders a non-intrusive margin sign + virtual preview on the target line, and
-- jumps + applies atomically on `<M-n>`.
local config = require("pi_agent.config")
local api = require("pi_agent.api")
local sse = require("pi_agent.api.sse")
local openai_adapter = require("pi_agent.api.adapters.openai")
local gemini_adapter = require("pi_agent.api.adapters.gemini")
local icons = require("pi_agent.icons")
local ui = require("pi_agent.ui")

local M = {}

local uv = vim.uv or vim.loop
local ns = vim.api.nvim_create_namespace("pi_agent_nes")
local timer = nil
local inflight = nil
local req_seq = 0

local snapshots = {}
local recent_edits = {}
local active = nil -- { buf, line, end_line, replacement, reason }

local SYSTEM_PROMPT = table.concat({
  "You are a Next Edit Suggestion (NES) engine inside Neovim.",
  "Given a recent user edit and numbered lines of the buffer, predict ONE immediate follow-up edit needed on ANOTHER line of the same buffer (e.g. updating a call site, adding an import, fixing a return/type).",
  "Respond ONLY with a single compact JSON object (no markdown fences, no prose):",
  '{"line": <1-indexed start line>, "end_line": <1-indexed end line>, "replacement": "<exact new line(s)>", "reason": "<short 2-5 word hint>"}',
  "If no clear follow-up edit is needed on another line, respond ONLY with: {}",
}, "\n")

function M.namespace()
  return ns
end

function M.has_suggestion(bufnr)
  if not active or not active.buf or not vim.api.nvim_buf_is_valid(active.buf) then
    return false
  end
  if bufnr and active.buf ~= bufnr then
    return false
  end
  return true
end

function M.current()
  return M.has_suggestion() and active or nil
end

function M.clear(bufnr)
  if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
    pcall(vim.api.nvim_buf_clear_namespace, bufnr, ns, 0, -1)
  end
  if active and active.buf and active.buf ~= bufnr and vim.api.nvim_buf_is_valid(active.buf) then
    pcall(vim.api.nvim_buf_clear_namespace, active.buf, ns, 0, -1)
  end
  if not bufnr or (active and active.buf == bufnr) then
    active = nil
  end
end

function M.cancel()
  if timer then
    pcall(function()
      timer:stop()
    end)
  end
  req_seq = req_seq + 1
  if inflight then
    local cur = inflight
    inflight = nil
    pcall(cur.cancel)
  end
end

function M.dismiss()
  M.cancel()
  M.clear()
end

--- Capture current buffer lines as baseline for diffing the next edit.
--- @param bufnr integer
function M.snapshot(bufnr)
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) or vim.bo[bufnr].buftype ~= "" then
    return
  end
  snapshots[bufnr] = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
end

--- Compare current buffer against snapshot and store compact edit delta.
--- @param bufnr integer
function M.record_edit(bufnr)
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) or vim.bo[bufnr].buftype ~= "" then
    return
  end
  local cur = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local prev = snapshots[bufnr]
  snapshots[bufnr] = cur
  if not prev then
    return
  end

  local first_diff = nil
  local max_len = math.max(#prev, #cur)
  for i = 1, max_len do
    if prev[i] ~= cur[i] then
      first_diff = i
      break
    end
  end
  if not first_diff then
    return
  end

  local list = recent_edits[bufnr] or {}
  table.insert(list, {
    line = first_diff,
    before = prev[first_diff] or "",
    after = cur[first_diff] or "",
  })
  while #list > 4 do
    table.remove(list, 1)
  end
  recent_edits[bufnr] = list
end

local function render_suggestion(s)
  if not vim.api.nvim_buf_is_valid(s.buf) then
    return
  end
  M.clear(s.buf)
  local total = vim.api.nvim_buf_line_count(s.buf)
  if s.line < 1 or s.line > total then
    return
  end

  local preview_first = vim.trim((vim.split(s.replacement, "\n", { plain = true })[1] or ""))
  if #preview_first > 52 then
    preview_first = preview_first:sub(1, 49) .. "..."
  end
  local key_label = (config.current.nes and config.current.nes.keymap and config.current.nes.keymap.jump_apply) or "<M-n>"
  local ic = icons.prefix("send")
  local badge = string.format("  %sNES (%s): %s", ic, key_label, preview_first)

  local sign = icons.enabled() and "󰁔" or ">>"
  if vim.fn.strdisplaywidth(sign) > 2 or sign == "" then
    sign = ">>"
  end

  local ok = pcall(vim.api.nvim_buf_set_extmark, s.buf, ns, s.line - 1, 0, {
    sign_text = sign,
    sign_hl_group = "PiAgentNesSign",
    virt_text = {
      { badge, "PiAgentNesVirt" },
    },
    virt_text_pos = "eol",
    hl_mode = "combine",
    priority = 900,
  })
  if ok then
    active = s
  end
end

local function parse_nes_json(raw)
  if not raw or raw == "" then
    return nil
  end
  local s = vim.trim(raw)
  s = s:gsub("^```[%w_%-]*%s*", ""):gsub("%s*```$", "")
  local first_brace = s:find("{", 1, true)
  local last_brace = s:match(".*()}")
  if first_brace and last_brace and last_brace > first_brace then
    s = s:sub(first_brace, last_brace)
  end
  local ok, decoded = pcall(vim.json.decode, s)
  if not ok or type(decoded) ~= "table" then
    return nil
  end
  local lnum = tonumber(decoded.line)
  local rep = decoded.replacement
  if not lnum or type(rep) ~= "string" then
    return nil
  end
  local end_line = tonumber(decoded.end_line) or lnum
  if end_line < lnum then
    end_line = lnum
  end
  return {
    line = lnum,
    end_line = end_line,
    replacement = rep:gsub("\r\n", "\n"):gsub("\n$", ""),
    reason = type(decoded.reason) == "string" and decoded.reason or "next edit",
  }
end

local function build_nes_request(provider, bufnr, cursor_row)
  local total = vim.api.nvim_buf_line_count(bufnr)
  local win_radius = (config.current.nes and config.current.nes.window_lines) or 90
  local start_l = math.max(1, cursor_row - win_radius)
  local end_l = math.min(total, cursor_row + win_radius)
  local lines = vim.api.nvim_buf_get_lines(bufnr, start_l - 1, end_l, false)

  local numbered = {}
  for i, l in ipairs(lines) do
    numbered[i] = string.format("%d: %s", start_l + i - 1, l)
  end

  local edits = recent_edits[bufnr] or {}
  local edit_lines = {}
  for _, e in ipairs(edits) do
    table.insert(edit_lines, string.format("- L%d: %q -> %q", e.line, e.before, e.after))
  end

  local user_prompt = table.concat({
    string.format("Filetype: %s | Cursor line: %d", vim.bo[bufnr].filetype or "text", cursor_row),
    "Recent edits:\n" .. (#edit_lines > 0 and table.concat(edit_lines, "\n") or "(buffer saved)"),
    "Buffer excerpt:\n" .. table.concat(numbered, "\n"),
  }, "\n\n")

  local api_type = provider.api_type or "openai"
  if api_type == "gemini" or api_type == "google-generative-ai" then
    local base = (provider.base_url or "https://generativelanguage.googleapis.com/v1beta"):gsub("/+$", "")
    local model = provider.model or "gemini-2.5-flash-lite"
    local url = provider.endpoint or string.format("%s/models/%s:streamGenerateContent?alt=sse", base, model)
    local headers = { "Content-Type: application/json", "Accept: text/event-stream" }
    if provider.api_key and provider.api_key ~= "" then
      table.insert(headers, "x-goog-api-key: " .. provider.api_key)
    end
    return {
      url = url,
      method = "POST",
      headers = headers,
      timeout_ms = 15000,
      body = {
        systemInstruction = { parts = { { text = SYSTEM_PROMPT } } },
        contents = { { role = "user", parts = { { text = user_prompt } } } },
        generationConfig = { temperature = 0.1, maxOutputTokens = 220 },
      },
    }, gemini_adapter.extract_delta
  end

  local url = provider.endpoint
    or ((provider.base_url or "https://api.openai.com/v1"):gsub("/+$", "") .. "/chat/completions")
  local headers = { "Content-Type: application/json", "Accept: text/event-stream" }
  if provider.api_key and provider.api_key ~= "" then
    table.insert(headers, "Authorization: Bearer " .. provider.api_key)
  end
  return {
    url = url,
    method = "POST",
    headers = headers,
    timeout_ms = 15000,
    body = {
      model = provider.model,
      stream = true,
      temperature = 0.1,
      max_tokens = 220,
      messages = {
        { role = "system", content = SYSTEM_PROMPT },
        { role = "user", content = user_prompt },
      },
    },
  }, openai_adapter.extract_delta
end

local function resolve_nes_provider(cb)
  if api.resolve_role_provider then
    api.resolve_role_provider("nes", cb)
  else
    api.resolve_fim_provider(cb)
  end
end

--- Trigger a Next Edit Suggestion evaluation (debounced unless `opts.immediate = true`).
--- @param opts table|nil
function M.trigger(opts)
  opts = opts or {}
  local ncfg = config.current.nes
  if not opts.force and (not ncfg or not ncfg.enabled) then
    return
  end
  local buf = vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(buf) or vim.bo[buf].buftype ~= "" or not vim.bo[buf].modifiable then
    return
  end
  if not opts.force and (not recent_edits[buf] or #recent_edits[buf] == 0) then
    return
  end

  M.cancel()

  local function run()
    if not vim.api.nvim_buf_is_valid(buf) or buf ~= vim.api.nvim_get_current_buf() then
      return
    end
    req_seq = req_seq + 1
    local my_seq = req_seq
    local cursor_row = vim.api.nvim_win_get_cursor(0)[1]
    local acc = ""
    local inner = nil

    inflight = {
      cancel = function()
        if inner then
          inner.cancel()
        end
      end,
    }

    resolve_nes_provider(function(provider)
      if my_seq ~= req_seq or not provider then
        inflight = nil
        return
      end
      local req, extract_delta = build_nes_request(provider, buf, cursor_row)
      inner = sse.stream_request(req, {
        on_data = function(payload)
          if my_seq ~= req_seq then
            return
          end
          local ok, decoded = pcall(vim.json.decode, payload)
          if ok and type(decoded) == "table" then
            local d = extract_delta(decoded)
            if d then
              acc = acc .. d
            end
          end
        end,
        on_done = function()
          vim.schedule(function()
            if my_seq ~= req_seq then
              return
            end
            inflight = nil
            local parsed = parse_nes_json(acc)
            if not parsed or not vim.api.nvim_buf_is_valid(buf) then
              return
            end
            local total = vim.api.nvim_buf_line_count(buf)
            if parsed.line < 1 or parsed.line > total then
              return
            end
            parsed.end_line = math.min(total, parsed.end_line)
            local existing = table.concat(
              vim.api.nvim_buf_get_lines(buf, parsed.line - 1, parsed.end_line, false),
              "\n"
            )
            if existing == parsed.replacement then
              return
            end
            parsed.buf = buf
            render_suggestion(parsed)
          end)
        end,
        on_error = function()
          vim.schedule(function()
            if my_seq == req_seq then
              inflight = nil
            end
          end)
        end,
      })
    end)
  end

  if opts.immediate then
    run()
  else
    if not timer then
      timer = uv.new_timer()
    end
    timer:start((ncfg and ncfg.debounce_ms) or 550, 0, vim.schedule_wrap(run))
  end
end

--- Jump to the predicted target line and apply the Next Edit Suggestion atomically (`<M-n>`).
--- @return boolean applied
function M.jump_and_apply()
  local cur = M.current()
  if not cur then
    return false
  end
  local buf = cur.buf
  if buf ~= vim.api.nvim_get_current_buf() then
    return false
  end

  local total = vim.api.nvim_buf_line_count(buf)
  local start_l = math.max(1, math.min(cur.line, total))
  local end_l = math.max(start_l, math.min(cur.end_line, total))
  local new_lines = vim.split(cur.replacement, "\n", { plain = true })

  M.clear(buf)

  vim.api.nvim_buf_call(buf, function()
    vim.bo[buf].undolevels = vim.bo[buf].undolevels
    vim.api.nvim_buf_set_lines(buf, start_l - 1, end_l, false, new_lines)
  end)

  local first_line = new_lines[1] or ""
  local nonblank = (first_line:find("%S") or 1) - 1
  vim.api.nvim_win_set_cursor(0, { start_l, math.max(0, nonblank) })
  M.snapshot(buf)
  recent_edits[buf] = {}
  return true
end

function M.toggle()
  config.current.nes.enabled = not config.current.nes.enabled
  if not config.current.nes.enabled then
    M.dismiss()
    ui.echo("cancel", "Next Edit Suggestions (NES): desactivado")
  else
    ui.echo("check", "Next Edit Suggestions (NES): activado", "PiAgentActive")
  end
end

function M.setup()
  local ncfg = config.current.nes or {}
  local km = ncfg.keymap or {}

  if km.jump_apply and km.jump_apply ~= false then
    vim.keymap.set({ "n", "i" }, km.jump_apply, function()
      if M.has_suggestion(vim.api.nvim_get_current_buf()) then
        vim.schedule(function()
          M.jump_and_apply()
        end)
        return ""
      end
      return vim.api.nvim_replace_termcodes(km.jump_apply, true, true, true)
    end, {
      expr = true,
      replace_keycodes = false,
      silent = true,
      desc = "pi-agent: Apply Next Edit Suggestion (NES)",
    })
  end

  if km.dismiss and km.dismiss ~= false then
    vim.keymap.set("n", km.dismiss, function()
      if M.has_suggestion(vim.api.nvim_get_current_buf()) then
        M.dismiss()
      end
    end, { silent = true, desc = "pi-agent: Dismiss Next Edit Suggestion" })
  end

  local group = vim.api.nvim_create_augroup("PiAgentNES", { clear = true })

  vim.api.nvim_create_autocmd("BufEnter", {
    group = group,
    callback = function(ev)
      if not snapshots[ev.buf] then
        M.snapshot(ev.buf)
      end
    end,
  })

  vim.api.nvim_create_autocmd({ "TextChanged", "BufWritePost" }, {
    group = group,
    callback = function(ev)
      if not (config.current.nes and config.current.nes.enabled) then
        return
      end
      M.record_edit(ev.buf)
      if config.current.nes.auto_trigger ~= false then
        M.trigger()
      end
    end,
  })

  vim.api.nvim_create_autocmd("BufWipeout", {
    group = group,
    callback = function(ev)
      snapshots[ev.buf] = nil
      recent_edits[ev.buf] = nil
      if active and active.buf == ev.buf then
        active = nil
      end
    end,
  })
end

return M
