-- OpenAI-compatible SSE adapter (OpenAI, OpenRouter, NVIDIA NIM, Groq, DeepSeek, Ollama, LM Studio, vLLM).
-- Supports both Chat-FIM (`/chat/completions`) and native FIM (`/completions` with `prompt` + `suffix`).
local M = {}

local SYSTEM_PROMPT = table.concat({
  "You are a fast inline Fill-In-the-Middle (FIM) code completion engine inside Neovim.",
  "Output ONLY the exact raw code bytes to insert at <CURSOR> between <PREFIX> and <SUFFIX>.",
  "Rules:",
  "1. Never wrap output in markdown fences (no ```).",
  "2. Never repeat text already at the end of <PREFIX> or start of <SUFFIX>.",
  "3. Never include prose or explanations.",
  "4. Match surrounding indentation and coding style; if nothing belongs at <CURSOR>, output nothing.",
}, "\n")

function M.build_fim_prompt(ctx)
  local parts = {
    string.format("File: %s (filetype: %s)", ctx.filename or "untitled", ctx.filetype ~= "" and ctx.filetype or "text"),
  }
  if ctx.treesitter_scope then
    table.insert(parts, "Enclosing syntax scope: " .. ctx.treesitter_scope)
  end
  if ctx.diagnostics then
    table.insert(parts, ctx.diagnostics)
  end
  if ctx.recent_context and ctx.recent_context ~= "" then
    table.insert(parts, "<RECENT_BUFFERS>\n" .. ctx.recent_context .. "\n</RECENT_BUFFERS>")
  end
  table.insert(
    parts,
    string.format("<PREFIX>\n%s</PREFIX><CURSOR><SUFFIX>%s\n</SUFFIX>", ctx.prefix or "", ctx.suffix or "")
  )
  return SYSTEM_PROMPT, table.concat(parts, "\n\n")
end

--- Build an SSE HTTP request spec for `sse.stream_request`.
--- @param provider table resolved provider config `{ endpoint?, base_url?, model, api_key?, headers?, fim_mode?, max_tokens? }`
--- @param ctx table FIM context from `pi_agent.context.fim`
--- @return table
function M.build_request(provider, ctx)
  local headers = { "Content-Type: application/json", "Accept: text/event-stream" }
  if provider.api_key and provider.api_key ~= "" then
    table.insert(headers, "Authorization: Bearer " .. provider.api_key)
  end
  for k, v in pairs(provider.headers or {}) do
    table.insert(headers, string.format("%s: %s", k, v))
  end

  local max_tokens = provider.max_tokens or 160
  local url = provider.endpoint
  local body

  if provider.fim_mode == "native" then
    url = url or ((provider.base_url or "http://localhost:11434/v1"):gsub("/+$", "") .. "/completions")
    body = {
      model = provider.model,
      prompt = ctx.prefix or "",
      suffix = ctx.suffix or "",
      max_tokens = max_tokens,
      temperature = 0.1,
      stream = true,
    }
  else
    url = url or ((provider.base_url or "https://api.openai.com/v1"):gsub("/+$", "") .. "/chat/completions")
    local sys_prompt, user_prompt = M.build_fim_prompt(ctx)
    body = {
      model = provider.model,
      stream = true,
      temperature = 0.1,
      max_tokens = max_tokens,
      messages = {
        { role = "system", content = sys_prompt },
        { role = "user", content = user_prompt },
      },
    }
  end

  return {
    url = url,
    method = "POST",
    headers = headers,
    body = body,
    timeout_ms = provider.timeout_ms or 15000,
  }
end

--- Extract incremental completion token from a decoded SSE JSON chunk.
--- @param decoded table
--- @return string|nil
function M.extract_delta(decoded)
  if type(decoded) ~= "table" or type(decoded.choices) ~= "table" then
    return nil
  end
  local choice = decoded.choices[1]
  if type(choice) ~= "table" then
    return nil
  end
  if type(choice.delta) == "table" and type(choice.delta.content) == "string" then
    return choice.delta.content
  end
  if type(choice.text) == "string" then
    return choice.text
  end
  return nil
end

return M
