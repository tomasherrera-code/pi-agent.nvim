-- Agnostic LLM API resolver (single unified active model + async credential cache).
-- Supports explicit `setup()` functions/keys, environment variables, custom
-- `models.json` entries, unified `agents.selection()` state, and zero-config
-- `pi` / `gentle-shell` `auth print-api-key`.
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

  if target_name then
    if decoded.providers[target_name] then
      return build(target_name, decoded.providers[target_name])
    end
    return nil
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

--- Resolve the unified active LLM provider & credentials asynchronously without blocking UI.
--- @param cb fun(resolved: table|nil, err: string|nil)
function M.resolve_fim_provider(cb)
  local ccfg = config.current.completion or {}
  local providers = (config.current.api and config.current.api.providers) or {}
  local requested = ccfg.provider or "auto"

  local function finalize(name, base_spec, key, explicit_model)
    local merged = vim.deepcopy(base_spec)
    merged.name = name
    if explicit_model and explicit_model ~= "" then
      merged.model = explicit_model
    elseif ccfg.model and ccfg.model ~= "" then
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

  local function try_explicit(prov_name, model_override, fallback_fn)
    local spec = providers[prov_name] or load_models_json_provider(prov_name)
    if not spec then
      if fallback_fn then
        fallback_fn()
      else
        cb(nil, "Unknown completion provider: " .. tostring(prov_name))
      end
      return
    end
    local sync_key = resolve_sync_key(spec)
    if sync_key or spec.allow_unauthenticated then
      finalize(prov_name, spec, sync_key or "", model_override)
      return
    end
    resolve_pi_auth_key(spec.pi_auth_provider or prov_name, function(pi_key)
      if pi_key then
        finalize(prov_name, spec, pi_key, model_override)
      elseif fallback_fn then
        fallback_fn()
      else
        cb(nil, "No API key found for provider '" .. prov_name .. "'")
      end
    end)
  end

  if requested ~= "auto" then
    try_explicit(requested, nil, nil)
    return
  end

  local function auto_detect()
    local auto_order = { "google", "groq", "nvidia", "openrouter", "openai", "deepseek" }
    for _, name in ipairs(auto_order) do
      local spec = providers[name]
      local k = resolve_sync_key(spec)
      if spec and k then
        finalize(name, spec, k)
        return
      end
    end

    local mj = load_models_json_provider(nil)
    if mj then
      finalize(mj.name, mj, resolve_sync_key(mj) or "")
      return
    end

    if auto_provider_winner then
      if auto_provider_winner == "none" then
        cb(nil, "No LLM provider credentials configured")
        return
      end
      local spec = providers[auto_provider_winner]
      local sel = agents.selection()
      local m_override = (sel.provider == auto_provider_winner and sel.model ~= "") and sel.model or nil
      finalize(auto_provider_winner, spec, auth_cache[auto_provider_winner], m_override)
      return
    end

    local probe_list = { "google", "nvidia", "openrouter", "openai", "groq" }
    local function probe_next(idx)
      if idx > #probe_list then
        auto_provider_winner = "none"
        cb(nil, "No credentials found in env, models.json, or pi auth")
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

  -- Honor the single unified model chosen via `/model` or `:Pi models` when HTTP-supported.
  local sel = agents.selection()
  if sel.provider and sel.provider ~= "" and sel.model and sel.model ~= "" then
    try_explicit(sel.provider, sel.model, auto_detect)
    return
  end

  auto_detect()
end

function M.clear_auth_cache()
  auth_cache = {}
  auto_provider_winner = nil
end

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
