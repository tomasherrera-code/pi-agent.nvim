-- Non-blocking HTTP SSE streaming engine using `vim.system` and `curl`.
-- Handles arbitrary mid-line TCP chunk splits, CRLF framing, `[DONE]` termination,
-- stdin header injection (`curl -K -` so API keys never leak into `ps aux`), and `:kill()`.
local M = {}

--- Create a stateful line-by-line Server-Sent Events (SSE) parser.
--- @param on_data fun(payload: string) called for each non-DONE `data:` line
--- @param on_done fun()|nil called once on `data: [DONE]`
--- @return table { feed = fun(self, chunk: string|nil), flush = fun(self) }
function M.new_parser(on_data, on_done)
  local parser = {
    pending = "",
    done = false,
  }

  local function handle_line(raw_line)
    local line = raw_line:gsub("\r$", "")
    if line == "" or line:sub(1, 1) == ":" then
      return
    end
    local payload = line:match("^data:%s*(.*)$")
    if not payload then
      return
    end
    if payload == "[DONE]" then
      if not parser.done then
        parser.done = true
        if on_done then
          on_done()
        end
      end
      return
    end
    if not parser.done and on_data then
      on_data(payload)
    end
  end

  function parser:feed(chunk)
    if not chunk or chunk == "" or self.done then
      return
    end
    self.pending = self.pending .. chunk
    while not self.done do
      local nl = self.pending:find("\n", 1, true)
      if not nl then
        break
      end
      local line = self.pending:sub(1, nl - 1)
      self.pending = self.pending:sub(nl + 1)
      handle_line(line)
    end
  end

  function parser:flush()
    if self.pending ~= "" and not self.done then
      local rem = self.pending
      self.pending = ""
      handle_line(rem)
    end
  end

  return parser
end

--- Stream an SSE HTTP request asynchronously with `curl` via `vim.system`.
--- @param req table { url: string, method?: string, headers?: string[], body: table|string, timeout_ms?: integer }
--- @param callbacks table { on_data: fun(payload: string), on_done?: fun(), on_error?: fun(err: string) }
--- @return table { cancel: fun(), job: any }
function M.stream_request(req, callbacks)
  callbacks = callbacks or {}
  local cancelled = false
  local saw_sse_frame = false
  local done_fired = false
  local raw_fallback = {}
  local raw_bytes = 0
  local err_chunks = {}

  local function finish_done()
    if cancelled or done_fired then
      return
    end
    done_fired = true
    if callbacks.on_done then
      callbacks.on_done()
    end
  end

  local parser = M.new_parser(function(payload)
    if cancelled then
      return
    end
    saw_sse_frame = true
    if callbacks.on_data then
      callbacks.on_data(payload)
    end
  end, finish_done)

  local cfg_lines = {}
  for _, h in ipairs(req.headers or {}) do
    local escaped = tostring(h):gsub("\\", "\\\\"):gsub('"', '\\"')
    table.insert(cfg_lines, string.format('header = "%s"', escaped))
  end
  local stdin_cfg = table.concat(cfg_lines, "\n") .. "\n"
  local body_str = type(req.body) == "string" and req.body or vim.json.encode(req.body)
  local max_time = tostring(math.max(3, math.ceil((req.timeout_ms or 20000) / 1000)))

  local argv = {
    "curl",
    "-sS",
    "-N",
    "--no-buffer",
    "--connect-timeout",
    "5",
    "--max-time",
    max_time,
    "-X",
    req.method or "POST",
    "-K",
    "-",
    "--data-raw",
    body_str,
    req.url,
  }

  local job = vim.system(argv, {
    stdin = stdin_cfg,
    text = true,
    stdout = function(err, data)
      if cancelled or err then
        return
      end
      if data then
        if not saw_sse_frame and raw_bytes < 4096 then
          table.insert(raw_fallback, data)
          raw_bytes = raw_bytes + #data
        end
        parser:feed(data)
      else
        parser:flush()
      end
    end,
    stderr = function(_, data)
      if not cancelled and data and data ~= "" then
        table.insert(err_chunks, data)
      end
    end,
  }, function(res)
    if cancelled then
      return
    end
    parser:flush()
    if res.code ~= 0 then
      if callbacks.on_error then
        callbacks.on_error(vim.trim(table.concat(err_chunks, "")) or ("curl exited with " .. tostring(res.code)))
      end
      return
    end
    if not saw_sse_frame and #raw_fallback > 0 then
      local raw = vim.trim(table.concat(raw_fallback, ""))
      local ok, decoded = pcall(vim.json.decode, raw)
      if ok and type(decoded) == "table" and decoded.error then
        if callbacks.on_error then
          local msg = type(decoded.error) == "table" and decoded.error.message or tostring(decoded.error)
          callbacks.on_error(msg or "HTTP API error")
        end
        return
      end
    end
    finish_done()
  end)

  return {
    job = job,
    cancel = function()
      if cancelled then
        return
      end
      cancelled = true
      if job then
        pcall(function()
          job:kill(15)
        end)
      end
    end,
  }
end

return M
