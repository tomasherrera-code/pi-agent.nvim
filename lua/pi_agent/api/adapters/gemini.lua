-- Google Gemini SSE adapter (`:streamGenerateContent?alt=sse`).
-- Passes `x-goog-api-key` via stdin curl config so credentials never appear in URLs or argv.
local openai_adapter = require("pi_agent.api.adapters.openai")

local M = {}

--- Build a Gemini streaming SSE HTTP request.
--- @param provider table
--- @param ctx table
--- @return table
function M.build_request(provider, ctx)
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

  local sys_prompt, user_prompt = openai_adapter.build_fim_prompt(ctx)

  return {
    url = url,
    method = "POST",
    headers = headers,
    body = {
      systemInstruction = {
        parts = { { text = sys_prompt } },
      },
      contents = {
        {
          role = "user",
          parts = { { text = user_prompt } },
        },
      },
      generationConfig = {
        temperature = 0.1,
        maxOutputTokens = provider.max_tokens or 160,
      },
    },
    timeout_ms = provider.timeout_ms or 15000,
  }
end

--- Extract incremental text from a Gemini SSE JSON chunk (skipping thought parts).
--- @param decoded table
--- @return string|nil
function M.extract_delta(decoded)
  if type(decoded) ~= "table" or type(decoded.candidates) ~= "table" then
    return nil
  end
  local cand = decoded.candidates[1]
  local parts = cand and cand.content and cand.content.parts
  if type(parts) ~= "table" then
    return nil
  end
  local chunks = {}
  for _, p in ipairs(parts) do
    if type(p) == "table" and not p.thought and type(p.text) == "string" then
      table.insert(chunks, p.text)
    end
  end
  if #chunks == 0 then
    return nil
  end
  return table.concat(chunks, "")
end

return M
