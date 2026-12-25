-- Model, thinking, and provider management with cached model catalog and semantic icons.
local agents = require("pi_agent.agents")
local terminal = require("pi_agent.terminal")
local icons = require("pi_agent.icons")
local ui = require("pi_agent.ui")

local M = {}

local models_cache = {}

local function parse_list_models(stdout)
  local entries = {}
  for line in (stdout or ""):gmatch("[^\r\n]+") do
    local trimmed = vim.trim(line)
    if trimmed ~= "" then
      local provider, model, ctx, max_out, thinking, images =
        trimmed:match("^(%S+)%s+(%S+)%s+(%S+)%s+(%S+)%s+(%S+)%s+(%S+)")
      if not provider then
        provider, model = trimmed:match("^(%S+)%s+(%S+)")
      end
      if provider and model and not (provider == "provider" and model == "model") then
        table.insert(entries, {
          provider = provider,
          model = model,
          context = ctx,
          max_out = max_out,
          thinking = thinking,
          images = images,
        })
      end
    end
  end
  return entries
end

function M.clear_cache()
  models_cache = {}
end

local function show_model_picker(models, bin)
  local sel = agents.selection()
  local default_active = (not sel.model or sel.model == "")

  local items = {
    {
      action = "select",
      label = "Default del backend",
      icon = "default",
      hint = vim.fn.fnamemodify(bin, ":t"),
      active = default_active,
      provider = nil,
      model = nil,
    },
  }

  for _, entry in ipairs(models) do
    local is_active = (sel.provider == entry.provider and sel.model == entry.model)
      or ((not sel.provider or sel.provider == "") and sel.model == entry.model)
    local badges = {}
    if entry.context and entry.context ~= "-" then
      table.insert(badges, entry.context)
    end
    if entry.thinking == "yes" then
      local ic = icons.get("thinking")
      table.insert(badges, ic ~= "" and ic or "think")
    end
    if entry.images == "yes" then
      local ic = icons.get("vision")
      table.insert(badges, ic ~= "" and ic or "img")
    end
    table.insert(items, {
      action = "select",
      label = entry.provider .. " / " .. entry.model,
      icon = "model",
      hint = table.concat(badges, "  "),
      active = is_active,
      provider = entry.provider,
      model = entry.model,
    })
  end

  table.insert(items, {
    action = "refresh",
    label = "Actualizar catálogo",
    icon = "refresh",
    hint = "reload",
  })

  ui.select(items, {
    title = "Modelo",
    icon = "model",
  }, function(choice)
    if not choice then
      return
    end
    if choice.action == "refresh" then
      models_cache[bin] = nil
      M.select_model(true)
      return
    end
    agents.set_provider_model(choice.provider, choice.model)
    if choice.provider and choice.model then
      ui.echo("model", string.format("Modelo activo: %s / %s", choice.provider, choice.model))
    else
      ui.echo("default", "Modelo: default del backend")
    end
  end)
end

--- Interactive model picker (cached in memory after first load for instant opening).
--- @param force_refresh boolean|nil
function M.select_model(force_refresh)
  local bin = agents.binary()
  if not force_refresh and models_cache[bin] then
    show_model_picker(models_cache[bin], bin)
    return
  end

  ui.echo("model", "Cargando modelos de " .. vim.fn.fnamemodify(bin, ":t") .. "...")
  vim.system({ bin, "--list-models" }, { text = true }, vim.schedule_wrap(function(res)
    if res.code ~= 0 then
      local err = vim.trim((res.stderr or "") .. "\n" .. (res.stdout or ""))
      ui.notify("Error al listar modelos: " .. err, vim.log.levels.ERROR)
      return
    end

    local models = parse_list_models(res.stdout)
    if #models == 0 then
      ui.notify("No se encontraron modelos disponibles", vim.log.levels.WARN)
      return
    end

    models_cache[bin] = models
    show_model_picker(models, bin)
  end))
end

--- Interactive thinking-level picker with level-matched icons.
function M.select_thinking()
  local sel = agents.selection()
  local current = (sel.thinking and sel.thinking ~= "") and sel.thinking or "off"
  local specs = {
    { level = "off", hint = "sin razonamiento extra" },
    { level = "minimal", hint = "destello rápido" },
    { level = "low", hint = "ligero" },
    { level = "medium", hint = "balanceado" },
    { level = "high", hint = "profundo" },
    { level = "xhigh", hint = "máximo análisis" },
  }

  local items = {}
  for _, s in ipairs(specs) do
    table.insert(items, {
      level = s.level,
      label = s.level,
      icon_raw = icons.thinking_level(s.level),
      hint = s.hint,
      active = (current == s.level),
    })
  end

  ui.select(items, {
    title = "Thinking",
    icon = "thinking",
  }, function(choice)
    if not choice then
      return
    end
    agents.set_thinking(choice.level)
    ui.echo(nil, icons.thinking_prefix(choice.level) .. "Thinking: " .. choice.level)
  end)
end

local function read_models_json(path)
  if vim.fn.filereadable(path) == 0 then
    return { providers = {} }, nil
  end
  local ok, decoded = pcall(vim.json.decode, table.concat(vim.fn.readfile(path), "\n"))
  if not ok or type(decoded) ~= "table" then
    return nil, "No se pudo parsear " .. path
  end
  decoded.providers = type(decoded.providers) == "table" and decoded.providers or {}
  return decoded, nil
end

local function write_models_json(path, data)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  local encoded = vim.json.encode(data)
  if vim.fn.executable("python3") == 1 then
    local res = vim.system({ "python3", "-m", "json.tool" }, { stdin = encoded, text = true }):wait()
    if res.code == 0 and res.stdout and res.stdout ~= "" then
      vim.fn.writefile(vim.split(vim.trim(res.stdout), "\n", { plain = true }), path)
      return
    end
  end
  vim.fn.writefile({ encoded }, path)
end

local function run_auth_login()
  local builtin = {
    { id = "anthropic", icon = "cloud", hint = "Claude" },
    { id = "openai", icon = "cloud", hint = "GPT / Codex" },
    { id = "google", icon = "cloud", hint = "Gemini" },
    { id = "github-copilot", icon = "cloud", hint = "Copilot" },
    { id = "openrouter", icon = "cloud", hint = "Multi-provider" },
    { id = "groq", icon = "server", hint = "Fast inference" },
    { id = "deepseek", icon = "cloud", hint = "DeepSeek" },
    { id = "xai", icon = "cloud", hint = "Grok" },
    { id = "mistral", icon = "cloud", hint = "Mistral" },
    { id = "__custom__", label = "Otro proveedor...", icon = "edit", hint = "ID manual" },
  }
  for _, item in ipairs(builtin) do
    item.label = item.label or item.id
  end

  local function pick_auth_mode(provider_id)
    provider_id = vim.trim(provider_id or "")
    if provider_id == "" then
      return
    end
    ui.select({
      { label = "Cuenta / navegador (OAuth)", icon = "oauth", hint = "interactivo", api_key = false },
      { label = "API key", icon = "api_key", hint = "--api-key", api_key = true },
    }, {
      title = "Autenticar · " .. provider_id,
      icon = "auth",
    }, function(mode_choice)
      if not mode_choice then
        return
      end
      local cmd = { agents.binary(), "auth", "login", provider_id }
      if mode_choice.api_key then
        table.insert(cmd, "--api-key")
      end
      terminal.open(cmd, "auth · " .. provider_id, false, { ephemeral = true })
    end)
  end

  ui.select(builtin, {
    title = "Proveedor a autenticar",
    icon = "auth",
  }, function(choice)
    if not choice then
      return
    end
    if choice.id == "__custom__" then
      vim.ui.input({ prompt = "ID del proveedor (ej. amazon-bedrock): " }, pick_auth_mode)
    else
      pick_auth_mode(choice.id)
    end
  end)
end

local function save_custom_model(models_path, data, spec, model_id, reasoning)
  local prov = type(data.providers[spec.id]) == "table" and data.providers[spec.id] or {}
  prov.baseUrl = spec.url
  prov.api = spec.api
  if spec.key and spec.key ~= "" then
    prov.apiKey = spec.key
  end
  prov.models = type(prov.models) == "table" and prov.models or {}

  local updated = false
  for _, m in ipairs(prov.models) do
    if type(m) == "table" and m.id == model_id then
      m.reasoning = reasoning
      updated = true
      break
    end
  end
  if not updated then
    table.insert(prov.models, { id = model_id, reasoning = reasoning })
  end

  data.providers[spec.id] = prov
  write_models_json(models_path, data)
  M.clear_cache()
  agents.set_provider_model(spec.id, model_id)
  ui.echo("check", string.format("Activado %s / %s", spec.id, model_id), "PiAgentActive")
end

local function ask_model_and_save(models_path, data, spec)
  vim.ui.input({
    prompt = "Modelo en " .. spec.id .. " (ej. " .. (spec.sample or "qwen2.5-coder:7b") .. "): ",
  }, function(model_id)
    model_id = vim.trim(model_id or "")
    if model_id == "" then
      return
    end
    ui.select({
      { label = "Estándar", icon_raw = icons.thinking_level("off"), hint = "sin reasoning", value = false },
      { label = "Con reasoning", icon_raw = icons.thinking_level("medium"), hint = "soporta thinking", value = true },
    }, {
      title = spec.id .. " / " .. model_id,
      icon = "model",
    }, function(r)
      if not r then
        return
      end
      save_custom_model(models_path, data, spec, model_id, r.value)
    end)
  end)
end

local function add_custom_provider_model()
  local models_path = agents.models_json_path()
  local data, read_err = read_models_json(models_path)
  if not data then
    ui.notify(read_err, vim.log.levels.ERROR)
    return
  end

  local presets = {
    {
      kind = "preset",
      label = "Ollama local",
      icon = "local_ai",
      hint = "localhost:11434",
      id = "ollama",
      url = "http://localhost:11434/v1",
      api = "openai-completions",
      key = "ollama",
      sample = "qwen2.5-coder:7b",
    },
    {
      kind = "preset",
      label = "LM Studio local",
      icon = "server",
      hint = "localhost:1234",
      id = "lmstudio",
      url = "http://localhost:1234/v1",
      api = "openai-completions",
      key = "lm-studio",
      sample = "qwen2.5-coder-7b-instruct",
    },
    {
      kind = "custom_key",
      label = "OpenRouter / Proxy OpenAI",
      icon = "cloud",
      hint = "openrouter.ai",
      id = "openrouter-custom",
      url = "https://openrouter.ai/api/v1",
      api = "openai-completions",
      sample = "deepseek/deepseek-chat",
    },
    {
      kind = "full_custom",
      label = "Endpoint personalizado...",
      icon = "default",
      hint = "URL + protocolo",
    },
  }

  ui.select(presets, {
    title = "Agregar proveedor / modelo",
    icon = "add",
  }, function(choice)
    if not choice then
      return
    end
    if choice.kind == "preset" then
      ask_model_and_save(models_path, data, choice)
      return
    end
    if choice.kind == "custom_key" then
      vim.ui.input({ prompt = "API key (o $ENV_VAR): " }, function(api_key)
        if not api_key then
          return
        end
        choice.key = vim.trim(api_key)
        ask_model_and_save(models_path, data, choice)
      end)
      return
    end

    vim.ui.input({ prompt = "ID del proveedor: " }, function(id)
      id = vim.trim(id or "")
      if id == "" then
        return
      end
      local existing = type(data.providers[id]) == "table" and data.providers[id] or {}
      vim.ui.input({
        prompt = "Base URL: ",
        default = existing.baseUrl or "http://localhost:8000/v1",
      }, function(url)
        url = vim.trim(url or "")
        if url == "" then
          return
        end
        ui.select({
          { label = "openai-completions", icon = "server", hint = "Chat Completions" },
          { label = "openai-responses", icon = "server", hint = "Responses API" },
          { label = "anthropic-messages", icon = "cloud", hint = "Messages API" },
          { label = "google-generative-ai", icon = "cloud", hint = "Gemini API" },
        }, {
          title = "Protocolo API",
          icon = "providers",
        }, function(api_item)
          if not api_item then
            return
          end
          vim.ui.input({
            prompt = "API key (opcional, literal o $ENV_VAR): ",
            default = existing.apiKey or "",
          }, function(key)
            if key == nil then
              return
            end
            ask_model_and_save(models_path, data, {
              id = id,
              url = url,
              api = api_item.label,
              key = vim.trim(key),
            })
          end)
        end)
      end)
    end)
  end)
end

local function open_models_json()
  local models_path = agents.models_json_path()
  if vim.fn.filereadable(models_path) == 0 then
    local data = {
      ["$schema"] = "https://pi.dev/schemas/models.schema.json",
      providers = {
        ollama = {
          baseUrl = "http://localhost:11434/v1",
          api = "openai-completions",
          apiKey = "ollama",
          models = {
            { id = "qwen2.5-coder:7b", reasoning = false },
          },
        },
      },
    }
    write_models_json(models_path, data)
  end
  vim.cmd.edit(vim.fn.fnameescape(models_path))
end

--- Provider management menu: auth login, preset/custom provider, edit models.json.
function M.manage()
  local models_path = agents.models_json_path()
  ui.select({
    {
      id = "auth",
      label = "Autenticar proveedor integrado",
      icon = "auth",
      hint = "OAuth / API key",
    },
    {
      id = "custom",
      label = "Agregar modelo local o custom",
      icon = "add",
      hint = "Ollama · LM Studio · API",
    },
    {
      id = "edit",
      label = "Editar models.json",
      icon = "edit",
      hint = vim.fn.fnamemodify(models_path, ":~"),
    },
  }, {
    title = "Proveedores",
    icon = "providers",
  }, function(choice)
    if not choice then
      return
    end
    if choice.id == "auth" then
      run_auth_login()
    elseif choice.id == "custom" then
      add_custom_provider_model()
    elseif choice.id == "edit" then
      open_models_json()
    end
  end)
end

--- Live Phase 4 Multi-Model Role Router selector (FIM vs NES vs Chat/Agent).
function M.select_role_model()
  local config = require("pi_agent.config")
  local api = require("pi_agent.api")
  local mcfg = config.current.models or {}

  local function fmt_role(r)
    local entry = mcfg[r] or {}
    if entry.provider or entry.model then
      return string.format("%s / %s", entry.provider or "auto", entry.model or "default")
    end
    return "auto"
  end

  local roles = {
    { id = "fim", label = "FIM · Autocompletado inline", icon = "completion", hint = fmt_role("fim") },
    { id = "nes", label = "NES · Next Edit Suggestions", icon = "send", hint = fmt_role("nes") },
    { id = "chat", label = "Chat & Agente autónomo", icon = "ask", hint = fmt_role("chat") },
  }

  ui.select(roles, {
    title = "Enrutamiento Multi-Modelo",
    icon = "model",
  }, function(role_choice)
    if not role_choice then
      return
    end
    local provs = {
      { id = "auto", label = "Auto (detección inteligente)", icon = "default", model = nil },
    }
    for name, spec in pairs((config.current.api and config.current.api.providers) or {}) do
      table.insert(provs, {
        id = name,
        label = name,
        icon = "model",
        hint = spec.model,
        default_model = spec.model,
      })
    end
    ui.select(provs, {
      title = "Proveedor para " .. role_choice.id,
      icon = "providers",
    }, function(p_choice)
      if not p_choice then
        return
      end
      if p_choice.id == "auto" then
        api.set_role_model(role_choice.id, nil, nil)
        ui.echo("check", string.format("Rol %s -> auto", role_choice.id), "PiAgentActive")
        return
      end
      vim.ui.input({
        prompt = "Modelo para " .. role_choice.id .. " en " .. p_choice.id .. ": ",
        default = p_choice.default_model or "",
      }, function(model_id)
        if not model_id then
          return
        end
        model_id = vim.trim(model_id)
        api.set_role_model(role_choice.id, p_choice.id, model_id ~= "" and model_id or p_choice.default_model)
        ui.echo("check", string.format("Rol %s -> %s / %s", role_choice.id, p_choice.id, model_id), "PiAgentActive")
      end)
    end)
  end)
end

return M
