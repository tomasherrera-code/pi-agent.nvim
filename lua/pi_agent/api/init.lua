-- Agnostic LLM API router & asynchronous credential resolver.
-- Supports explicit `setup()` functions/keys, environment variables, custom
-- `models.json` entries, and zero-config `pi` / `gentle-shell` `auth print-api-key`.
local config = require("pi_agent.config")
local agents = require("pi_agent.agents")
local sse = require("pi_agent.api.sse")
local openai = require("pi_agent.api.adapters.openai")
local gemini = require("pi_agent.api.adapters.gemini")

local M = {}

local adapters = {
  openai = openai,
  ["openai-completions"] = openai,
  gemini = gemini,
  ["google-generative-ai"] = gemini,
}

local auth_cache = {}
local auto_provider_winner = nil

local function resolve_sync_key(spec)
  if not spec then
    return nil
  end
  if type(spec.api_key) == "function" then
    local ok, val = pcall(spec.api_key)
    if ok and type(val) == "string" and val ~= "" then
      return val
    end
  elseif type(spec.api_key) == "string" and spec.api_key ~= "" then
    local env_val = vim.env[spec.api_key]
    if env_val and env_val ~= "" then
      return env_val
    end
    if spec.api_key:sub(1, 1) == "$" then
      local v = vim.env[spec.api_key:sub(2)]
      if v and v ~= "" then
        return v
      end
    end
    return spec.api_key
  end

  for _, env_name in ipairs(spec.api_key_env or {}) do
    local v = vim.env[env_name]
    if v and v ~= "" then
      return v
    end
  end
  return nil
end

local function load_models_json_provider(target_name)
  local path = agents.models_json_path()
  if vim.fn.filereadable(path) == 0 then
    return nil
  end
  local ok, decoded = pcall(vim.json.decode, table.concat(vim.fn.readfile(path), "\n"))
  if not ok or type(decoded) ~= "table" or type(decoded.providers) ~= "table" then
    return nil
  end

  local function build(id, p)
    if type(p) ~= "table" or not p.baseUrl then
      return nil
    end
    local first_model = type(p.models) == "table" and p.models[1]
    local model_id = type(first_model) == "table" and first_model.id or first_model
    if not model_id then
      return nil
    end
    return {
      name = id,
      api_type = p.api or "openai",
      base_url = p.baseUrl,
      model = model_id,
      api_key = p.apiKey or id,
    }
  end

  if target_name and decoded.providers[target_name] then
    return build(target_name, decoded.providers[target_name])
  end
  for id, p in pairs(decoded.providers) do
    local built = build(id, p)
    if built then
      return built
    end
  end
  return nil
end

local function resolve_pi_auth_key(provider_id, cb)
  if not provider_id or provider_id == "" then
    cb(nil)
    return
  end
  if auth_cache[provider_id] ~= nil then
    cb(auth_cache[provider_id] or nil)
    return
  end
  local active = agents.active()
  if not active then
    auth_cache[provider_id] = false
    cb(nil)
    return
  end
  vim.system({ active.path, "auth", "print-api-key", "--provider", provider_id }, { text = true }, function(res)
    local key = (res.code == 0 and res.stdout) and vim.trim(res.stdout) or ""
    if key ~= "" and not key:find("\n") then
      auth_cache[provider_id] = key
      cb(key)
    else
      auth_cache[provider_id] = false
      cb(nil)
    end
  end)
end

--- Resolve the active FIM provider & credentials asynchronously without blocking UI.
--- @param cb fun(resolved: table|nil, err: string|nil)
function M.resolve_fim_provider(cb)
  local ccfg = config.current.completion or {}
  local providers = (config.current.api and config.current.api.providers) or {}
  local requested = ccfg.provider or "auto"

  local function finalize(name, base_spec, key)
    local merged = vim.deepcopy(base_spec)
    merged.name = name
    if ccfg.model and ccfg.model ~= "" then
      merged.model = ccfg.model
    end
    if ccfg.max_tokens then
      merged.max_tokens = ccfg.max_tokens
    end
    if ccfg.timeout_ms then
      merged.timeout_ms = ccfg.timeout_ms
    end
    merged.api_key = key
    cb(merged, nil)
  end

  if requested ~= "auto" then
    local spec = providers[requested] or load_models_json_provider(requested)
    if not spec then
      cb(nil, "Unknown completion provider: " .. tostring(requested))
      return
    end
    local sync_key = resolve_sync_key(spec)
    if sync_key or spec.allow_unauthenticated then
      finalize(requested, spec, sync_key or "")
      return
    end
    resolve_pi_auth_key(spec.pi_auth_provider or requested, function(pi_key)
      if pi_key then
        finalize(requested, spec, pi_key)
      else
        cb(nil, "No API key found for provider '" .. requested .. "'")
      end
    end)
    return
  end

  -- Auto-resolution order:
  -- 1. Any configured provider with an explicit key/env var right now
  local auto_order = { "google", "groq", "nvidia", "openrouter", "openai", "deepseek" }
  for _, name in ipairs(auto_order) do
    local spec = providers[name]
    local k = resolve_sync_key(spec)
    if spec and k then
      finalize(name, spec, k)
      return
    end
  end

  -- 2. Custom local/proxy entry in models.json (e.g. Ollama / LM Studio)
  local mj = load_models_json_provider(nil)
  if mj then
    finalize(mj.name, mj, resolve_sync_key(mj) or "")
    return
  end

  -- 3. Cached winner from pi / gentle-shell auth
  if auto_provider_winner then
    if auto_provider_winner == "none" then
      cb(nil, "No FIM provider credentials configured")
      return
    end
    local spec = providers[auto_provider_winner]
    finalize(auto_provider_winner, spec, auth_cache[auto_provider_winner])
    return
  end

  -- 4. Probe pi auth asynchronously once per session (google -> nvidia -> openrouter -> openai)
  local probe_list = { "google", "nvidia", "openrouter", "openai", "groq" }
  local function probe_next(idx)
    if idx > #probe_list then
      auto_provider_winner = "none"
      cb(nil, "No FIM credentials found in env, models.json, or pi auth")
      return
    end
    local name = probe_list[idx]
    local spec = providers[name]
    if not spec then
      probe_next(idx + 1)
      return
    end
    resolve_pi_auth_key(spec.pi_auth_provider or name, function(key)
      if key then
        auto_provider_winner = name
        finalize(name, spec, key)
      else
        probe_next(idx + 1)
      end
    end)
  end

  probe_next(1)
end

function M.clear_auth_cache()
  auth_cache = {}
  auto_provider_winner = nil
end

--- Update live multi-model routing for a specific role (`"fim"`, `"nes"`, or `"chat"`).
--- @param role "fim"|"nes"|"chat"
--- @param provider_name string|nil
--- @param model_id string|nil
function M.set_role_model(role, provider_name, model_id)
  config.current.models = config.current.models or {}
  config.current.models[role] = {
    provider = provider_name,
    model = model_id,
  }
  if role == "fim" then
    if provider_name then
      config.current.completion.provider = provider_name
    end
    config.current.completion.model = model_id
  end
end

--- Resolve provider & model for a specific role (`"fim"`, `"nes"`, or `"chat"`).
--- Allows routing an ultrafast model for FIM/NES and a reasoning model for Chat/Agent.
--- @param role "fim"|"nes"|"chat"
--- @param cb fun(resolved: table|nil, err: string|nil)
function M.resolve_role_provider(role, cb)
  local mcfg = (config.current.models and config.current.models[role]) or {}
  local providers = (config.current.api and config.current.api.providers) or {}
  local role_prov = mcfg.provider

  if role_prov and role_prov ~= "" and role_prov ~= "auto" then
    local spec = providers[role_prov] or load_models_json_provider(role_prov)
    if not spec then
      cb(nil, "Unknown provider '" .. tostring(role_prov) .. "' for role " .. tostring(role))
      return
    end
    local function finish(key)
      local merged = vim.deepcopy(spec)
      merged.name = role_prov
      if mcfg.model and mcfg.model ~= "" then
        merged.model = mcfg.model
      end
      merged.api_key = key
      cb(merged, nil)
    end
    local sync_key = resolve_sync_key(spec)
    if sync_key or spec.allow_unauthenticated then
      finish(sync_key or "")
      return
    end
    resolve_pi_auth_key(spec.pi_auth_provider or role_prov, function(pi_key)
      if pi_key then
        finish(pi_key)
      else
        cb(nil, "No API key found for provider '" .. tostring(role_prov) .. "'")
      end
    end)
    return
  end

  M.resolve_fim_provider(function(resolved, err)
    if not resolved then
      cb(nil, err)
      return
    end
    local copy = vim.deepcopy(resolved)
    if mcfg.model and mcfg.model ~= "" then
      copy.model = mcfg.model
    elseif role == "chat" and copy.name == "google" and copy.model == "gemini-2.5-flash-lite" then
      -- Default to stronger reasoning model for Chat/Agent when auto-routed on Google.
      copy.model = "gemini-2.5-flash"
    end
    cb(copy, nil)
  end)
end

--- Stream a Fill-In-the-Middle completion using the resolved provider adapter.
--- @param ctx table FIM context from `pi_agent.context.fim`
--- @param callbacks table { on_delta: fun(delta: string, acc: string), on_done?: fun(acc: string), on_error?: fun(err: string) }
--- @return table { cancel: fun() }
function M.stream_fim(ctx, callbacks)
  callbacks = callbacks or {}
  local cancelled = false
  local inner_stream = nil

  M.resolve_fim_provider(function(provider, err)
    if cancelled then
      return
    end
    if not provider then
      if callbacks.on_error then
        callbacks.on_error(err or "No FIM provider available")
      end
      return
    end

    local adapter = adapters[provider.api_type or "openai"] or openai
    local req = adapter.build_request(provider, ctx)
    local accumulated = ""

    inner_stream = sse.stream_request(req, {
      on_data = function(payload)
        if cancelled then
          return
        end
        local ok, decoded = pcall(vim.json.decode, payload)
        if not ok or type(decoded) ~= "table" then
          return
        end
        local delta = adapter.extract_delta(decoded)
        if delta and delta ~= "" then
          accumulated = accumulated .. delta
          if callbacks.on_delta then
            callbacks.on_delta(delta, accumulated)
          end
        end
      end,
      on_done = function()
        if not cancelled and callbacks.on_done then
          callbacks.on_done(accumulated)
        end
      end,
      on_error = function(stream_err)
        if not cancelled and callbacks.on_error then
          callbacks.on_error(stream_err)
        end
      end,
    })
  end)

  return {
    cancel = function()
      cancelled = true
      if inner_stream then
        inner_stream.cancel()
      end
    end,
  }
end

return M
