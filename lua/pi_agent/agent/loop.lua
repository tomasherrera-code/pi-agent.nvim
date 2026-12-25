-- Multi-turn Autonomous Agent Loop with native SSE tool-calling (OpenAI & Gemini)
-- plus fallback `<<<<<<< SEARCH / ======= / >>>>>>> REPLACE` block application.
local config = require("pi_agent.config")
local agents = require("pi_agent.agents")
local api = require("pi_agent.api")
local sse = require("pi_agent.api.sse")
local tools = require("pi_agent.agent.tools")
local diff = require("pi_agent.agent.diff")

local M = {}

local BASE_SYSTEM_PROMPT = table.concat({
  "You are an autonomous senior software engineer integrated side-by-side in Neovim.",
  "You can converse with the user about their open code and use tools (`read_file`, `grep_search`, `edit_file`, `run_command`) when modifications or lookups are needed.",
  "When modifying code:",
  "- Prefer `edit_file` with an exact `search` snippet from the buffer/file and clean `replace` code so Neovim renders a live green/red diff hunk right beside the chat.",
  "- Keep explanations concise, direct, and in the user's language.",
}, "\n")

local thinking_budgets = {
  minimal = 256,
  low = 512,
  medium = 1024,
  high = 2048,
  xhigh = 4096,
}

local function build_system_prompt(opts)
  local parts = { BASE_SYSTEM_PROMPT }
  local sel = agents.selection()
  if sel.thinking and sel.thinking ~= "" and sel.thinking ~= "off" then
    table.insert(parts, "Reasoning depth requested by user: " .. sel.thinking)
  end
  local ok_rules, rules = pcall(require, "pi_agent.context.rules")
  if ok_rules and rules and rules.load then
    local project_rules = rules.load(opts and opts.source_buf)
    if project_rules and project_rules ~= "" then
      table.insert(parts, "Project Instructions:\n" .. project_rules)
    end
  end
  return table.concat(parts, "\n\n")
end

local function build_openai_req(provider, sys_prompt, history, enable_tools)
  local url = provider.endpoint
    or ((provider.base_url or "https://api.openai.com/v1"):gsub("/+$", "") .. "/chat/completions")
  local headers = { "Content-Type: application/json", "Accept: text/event-stream" }
  if provider.api_key and provider.api_key ~= "" then
    table.insert(headers, "Authorization: Bearer " .. provider.api_key)
  end
  for k, v in pairs(provider.headers or {}) do
    table.insert(headers, string.format("%s: %s", k, v))
  end

  local msgs = { { role = "system", content = sys_prompt } }
  for _, m in ipairs(history) do
    table.insert(msgs, m)
  end

  local body = {
    model = provider.model,
    stream = true,
    temperature = 0.2,
    max_tokens = (config.current.agent and config.current.agent.max_tokens) or 2048,
    messages = msgs,
  }
  if enable_tools then
    body.tools = tools.schemas()
  end

  return {
    url = url,
    method = "POST",
    headers = headers,
    timeout_ms = 60000,
    body = body,
  }
end

local function to_gemini_contents(history)
  local contents = {}
  for _, m in ipairs(history) do
    if m.role == "user" then
      table.insert(contents, { role = "user", parts = { { text = tostring(m.content or "") } } })
    elseif m.role == "assistant" then
      local parts = {}
      if m.content and m.content ~= "" then
        table.insert(parts, { text = m.content })
      end
      for _, tc in ipairs(m.tool_calls or {}) do
        local ok, decoded = pcall(vim.json.decode, tc["function"].arguments or "{}")
        table.insert(parts, {
          functionCall = {
            name = tc["function"].name,
            args = (ok and type(decoded) == "table") and decoded or {},
          },
        })
      end
      if #parts > 0 then
        table.insert(contents, { role = "model", parts = parts })
      end
    elseif m.role == "tool" then
      table.insert(contents, {
        role = "user",
        parts = {
          {
            functionResponse = {
              name = m.name or "tool",
              response = { result = tostring(m.content or "") },
            },
          },
        },
      })
    end
  end
  return contents
end

local function build_gemini_req(provider, sys_prompt, history, enable_tools)
  local base = (provider.base_url or "https://generativelanguage.googleapis.com/v1beta"):gsub("/+$", "")
  local model = provider.model or "gemini-2.5-flash"
  local url = provider.endpoint or string.format("%s/models/%s:streamGenerateContent?alt=sse", base, model)
  local headers = { "Content-Type: application/json", "Accept: text/event-stream" }
  if provider.api_key and provider.api_key ~= "" then
    table.insert(headers, "x-goog-api-key: " .. provider.api_key)
  end

  local body = {
    systemInstruction = { parts = { { text = sys_prompt } } },
    contents = to_gemini_contents(history),
    generationConfig = {
      temperature = 0.2,
      maxOutputTokens = (config.current.agent and config.current.agent.max_tokens) or 2048,
    },
  }
  if enable_tools then
    body.tools = { { functionDeclarations = tools.gemini_declarations() } }
  end

  return {
    url = url,
    method = "POST",
    headers = headers,
    timeout_ms = 60000,
    body = body,
  }
end

local function apply_inline_search_replace_blocks(text, source_buf)
  if not text or not source_buf or not vim.api.nvim_buf_is_valid(source_buf) then
    return 0
  end
  local applied = 0
  for search, replace in text:gmatch("<<<<<<< SEARCH\r?\n(.-)\r?\n=======\r?\n(.-)\r?\n>>>>>>> REPLACE") do
    local ok = diff.apply_search_replace(source_buf, search, replace)
    if ok then
      applied = applied + 1
    end
  end
  return applied
end

local function resolve_agent_provider(cb)
  api.resolve_fim_provider(cb)
end

--- Run the multi-turn agent conversation loop.
--- @param history table[] mutable conversation history (`{ role, content, tool_calls? }`)
--- @param opts table|nil { source_buf?: integer, code_win?: integer, enable_tools?: boolean }
--- @param callbacks table { on_delta?: fun(txt: string), on_tool?: fun(name: string, status: string), on_done?: fun(), on_error?: fun(err: string) }
--- @return table { cancel: fun() }
function M.run(history, opts, callbacks)
  opts = opts or {}
  callbacks = callbacks or {}
  local cancelled = false
  local current_stream = nil
  local max_iters = (config.current.agent and config.current.agent.max_iterations) or 8
  local enable_tools = (opts.enable_tools ~= false)
  local sys_prompt = build_system_prompt(opts)

  resolve_agent_provider(function(provider, err)
    if cancelled then
      return
    end
    if not provider then
      if callbacks.on_error then
        callbacks.on_error(err or "No LLM provider available for chat/agent")
      end
      return
    end

    local is_gemini = (provider.api_type == "gemini" or provider.api_type == "google-generative-ai")

    local function step(iter)
      if cancelled then
        return
      end
      if iter > max_iters then
        if callbacks.on_done then
          callbacks.on_done()
        end
        return
      end

      local req = is_gemini and build_gemini_req(provider, sys_prompt, history, enable_tools)
        or build_openai_req(provider, sys_prompt, history, enable_tools)

      local text_acc = ""
      local tool_calls_by_idx = {}
      local tool_order = {}

      current_stream = sse.stream_request(req, {
        on_data = function(payload)
          if cancelled then
            return
          end
          local ok, decoded = pcall(vim.json.decode, payload)
          if not ok or type(decoded) ~= "table" then
            return
          end

          if is_gemini then
            local cand = type(decoded.candidates) == "table" and decoded.candidates[1]
            local parts = cand and cand.content and cand.content.parts
            for _, p in ipairs(parts or {}) do
              if type(p) == "table" then
                if not p.thought and type(p.text) == "string" and p.text ~= "" then
                  text_acc = text_acc .. p.text
                  if callbacks.on_delta then
                    callbacks.on_delta(p.text)
                  end
                elseif type(p.functionCall) == "table" then
                  local idx = #tool_order + 1
                  tool_order[idx] = idx
                  tool_calls_by_idx[idx] = {
                    id = string.format("gemini_call_%d_%d", iter, idx),
                    name = p.functionCall.name,
                    arguments = vim.json.encode(p.functionCall.args or {}),
                  }
                end
              end
            end
          else
            local choice = type(decoded.choices) == "table" and decoded.choices[1]
            local delta = choice and choice.delta
            if type(delta) == "table" then
              if type(delta.content) == "string" and delta.content ~= "" then
                text_acc = text_acc .. delta.content
                if callbacks.on_delta then
                  callbacks.on_delta(delta.content)
                end
              end
              if type(delta.tool_calls) == "table" then
                for _, tc in ipairs(delta.tool_calls) do
                  local idx = (tonumber(tc.index) or 0) + 1
                  if not tool_calls_by_idx[idx] then
                    tool_calls_by_idx[idx] = {
                      id = tc.id or string.format("call_%d_%d", iter, idx),
                      name = "",
                      arguments = "",
                    }
                    table.insert(tool_order, idx)
                  end
                  local entry = tool_calls_by_idx[idx]
                  if tc.id and tc.id ~= "" then
                    entry.id = tc.id
                  end
                  if type(tc["function"]) == "table" then
                    if tc["function"].name then
                      entry.name = entry.name .. tc["function"].name
                    end
                    if tc["function"].arguments then
                      entry.arguments = entry.arguments .. tc["function"].arguments
                    end
                  end
                end
              end
            end
          end
        end,
        on_done = function()
          vim.schedule(function()
            if cancelled then
              return
            end

            local calls = {}
            for _, idx in ipairs(tool_order) do
              local c = tool_calls_by_idx[idx]
              if c and c.name ~= "" then
                table.insert(calls, c)
              end
            end

            if #calls == 0 then
              table.insert(history, { role = "assistant", content = text_acc })
              apply_inline_search_replace_blocks(text_acc, opts.source_buf)
              if callbacks.on_done then
                callbacks.on_done()
              end
              return
            end

            local oa_calls = {}
            for _, c in ipairs(calls) do
              table.insert(oa_calls, {
                id = c.id,
                type = "function",
                ["function"] = {
                  name = c.name,
                  arguments = c.arguments ~= "" and c.arguments or "{}",
                },
              })
            end
            table.insert(history, {
              role = "assistant",
              content = text_acc ~= "" and text_acc or vim.NIL,
              tool_calls = oa_calls,
            })

            local function run_call(i)
              if cancelled then
                return
              end
              if i > #calls then
                step(iter + 1)
                return
              end
              local c = calls[i]
              if callbacks.on_tool then
                callbacks.on_tool(c.name, "running")
              end
              tools.execute(c, opts, function(result_str)
                if cancelled then
                  return
                end
                if callbacks.on_tool then
                  callbacks.on_tool(c.name, "done")
                end
                table.insert(history, {
                  role = "tool",
                  tool_call_id = c.id,
                  name = c.name,
                  content = result_str,
                })
                run_call(i + 1)
              end)
            end

            run_call(1)
          end)
        end,
        on_error = function(stream_err)
          vim.schedule(function()
            if not cancelled and callbacks.on_error then
              callbacks.on_error(stream_err)
            end
          end)
        end,
      })
    end

    step(1)
  end)

  return {
    cancel = function()
      cancelled = true
      if current_stream then
        current_stream.cancel()
      end
    end,
  }
end

return M
