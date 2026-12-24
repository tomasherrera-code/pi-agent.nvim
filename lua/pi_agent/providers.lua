-- Model / thinking / provider management, ported from the Gentle-shell.lua reference.
local agents = require("pi_agent.agents")
local terminal = require("pi_agent.terminal")

local M = {}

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

--- Interactive model picker for the active backend.
function M.select_model()
  local bin = agents.binary()
  vim.notify("pi-agent: cargando modelos disponibles...", vim.log.levels.INFO)

  vim.system({ bin, "--list-models" }, { text = true }, vim.schedule_wrap(function(res)
    if res.code ~= 0 then
      local err = vim.trim((res.stderr or "") .. "\n" .. (res.stdout or ""))
      vim.notify("pi-agent: error al listar modelos: " .. err, vim.log.levels.ERROR)
      return
    end

    local models = parse_list_models(res.stdout)
    if #models == 0 then
      vim.notify("pi-agent: no se encontraron modelos disponibles", vim.log.levels.WARN)
      return
    end

    local sel = agents.selection()
    local items = {
      {
        label = "(Default del backend)",
        provider = nil,
        model = nil,
      },
    }

    for _, entry in ipairs(models) do
      local active = (sel.provider == entry.provider and sel.model == entry.model) and " [activo]" or ""
      local meta = {}
      if entry.context then
        table.insert(meta, "ctx:" .. entry.context)
      end
      if entry.thinking then
        table.insert(meta, "think:" .. entry.thinking)
      end
      if entry.images then
        table.insert(meta, "img:" .. entry.images)
      end
      local suffix = #meta > 0 and (" (" .. table.concat(meta, ", ") .. ")") or ""
      table.insert(items, {
        label = string.format("[%s] %s%s%s", entry.provider, entry.model, suffix, active),
        provider = entry.provider,
        model = entry.model,
      })
    end

    vim.ui.select(items, {
      prompt = "Modelo de IA (pi-agent):",
      format_item = function(item)
        return item.label
      end,
    }, function(choice)
      if not choice then
        return
      end
      agents.set_provider_model(choice.provider, choice.model)
      if choice.provider and choice.model then
        vim.notify(
          string.format("pi-agent: modelo activo -> %s/%s", choice.provider, choice.model),
          vim.log.levels.INFO
        )
      else
        vim.notify("pi-agent: usando modelo por defecto del backend", vim.log.levels.INFO)
      end
    end)
  end))
end

--- Interactive thinking-level picker.
function M.select_thinking()
  local sel = agents.selection()
  local levels = { "off", "minimal", "low", "medium", "high", "xhigh" }
  vim.ui.select(levels, {
    prompt = "Nivel de thinking (actual: " .. tostring(sel.thinking or "off") .. "):",
  }, function(choice)
    if not choice then
      return
    end
    agents.set_thinking(choice)
    vim.notify("pi-agent: thinking -> " .. choice, vim.log.levels.INFO)
  end)
end

local function run_auth_login()
  local builtin_providers = {
    "anthropic",
    "openai",
    "google",
    "openrouter",
    "github-copilot",
    "groq",
    "mistral",
    "xai",
    "deepseek",
    "Otro (escribir ID)",
  }

  vim.ui.select(builtin_providers, {
    prompt = "Proveedor integrado a autenticar:",
  }, function(provider_choice)
    if not provider_choice then
      return
    end

    local function pick_auth_mode(provider_id)
      provider_id = vim.trim(provider_id or "")
      if provider_id == "" then
        return
      end

      vim.ui.select({
        { label = "Login con cuenta / navegador (OAuth)", api_key = false },
        { label = "Guardar API key (--api-key)", api_key = true },
      }, {
        prompt = "Método de autenticación para " .. provider_id .. ":",
        format_item = function(item)
          return item.label
        end,
      }, function(mode_choice)
        if not mode_choice then
          return
        end
        local cmd = { agents.binary(), "auth", "login", provider_id }
        if mode_choice.api_key then
          table.insert(cmd, "--api-key")
        end
        terminal.open(cmd, "Auth: " .. provider_id, false)
      end)
    end

    if provider_choice == "Otro (escribir ID)" then
      vim.ui.input({ prompt = "ID del proveedor (ej: amazon-bedrock): " }, pick_auth_mode)
    else
      pick_auth_mode(provider_choice)
    end
  end)
end

local function is_array(tbl)
  local count = 0
  for k, _ in pairs(tbl) do
    if type(k) ~= "number" or k < 1 or math.floor(k) ~= k then
      return false
    end
    count = count + 1
  end
  return count == #tbl
end

local function encode_json_pretty(val, indent)
  indent = indent or 0
  local t = type(val)
  if t ~= "table" then
    return vim.json.encode(val)
  end

  if is_array(val) then
    if #val == 0 then
      return "[]"
    end
    local pad = string.rep("  ", indent + 1)
    local close_pad = string.rep("  ", indent)
    local parts = {}
    for _, item in ipairs(val) do
      table.insert(parts, pad .. encode_json_pretty(item, indent + 1))
    end
    return "[\n" .. table.concat(parts, ",\n") .. "\n" .. close_pad .. "]"
  end

  local keys = vim.tbl_keys(val)
  table.sort(keys, function(a, b)
    if a == "$schema" then
      return true
    end
    if b == "$schema" then
      return false
    end
    return tostring(a) < tostring(b)
  end)

  if #keys == 0 then
    return "{}"
  end

  local pad = string.rep("  ", indent + 1)
  local close_pad = string.rep("  ", indent)
  local parts = {}
  for _, k in ipairs(keys) do
    table.insert(
      parts,
      string.format("%s%s: %s", pad, vim.json.encode(tostring(k)), encode_json_pretty(val[k], indent + 1))
    )
  end
  return "{\n" .. table.concat(parts, ",\n") .. "\n" .. close_pad .. "}"
end

local function read_models_json(path)
  if vim.fn.filereadable(path) == 0 then
    return {
      ["$schema"] = "https://pi.dev/schemas/models.schema.json",
      providers = {},
    }, nil
  end

  local lines = vim.fn.readfile(path)
  local raw = table.concat(lines, "\n")
  if vim.trim(raw) == "" then
    return {
      ["$schema"] = "https://pi.dev/schemas/models.schema.json",
      providers = {},
    }, nil
  end

  local ok, decoded = pcall(vim.json.decode, raw)
  if not ok or type(decoded) ~= "table" then
    return nil, "El archivo models.json existente no contiene JSON válido: " .. path
  end

  decoded["$schema"] = decoded["$schema"] or "https://pi.dev/schemas/models.schema.json"
  decoded.providers = type(decoded.providers) == "table" and decoded.providers or {}
  return decoded, nil
end

local function write_models_json(path, data)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  local encoded = encode_json_pretty(data, 0)
  vim.fn.writefile(vim.split(encoded, "\n", { plain = true }), path)
end

--- Wizard to add a custom OpenAI/Anthropic/Google-compatible provider + model.
local function add_custom_provider_model()
  local models_path = agents.models_json_path()
  local data, read_err = read_models_json(models_path)
  if not data then
    vim.notify("pi-agent: " .. read_err, vim.log.levels.ERROR)
    return
  end

  vim.ui.input({ prompt = "ID del proveedor (ej: ollama, lmstudio, openrouter-proxy): " }, function(provider_id)
    provider_id = vim.trim(provider_id or "")
    if provider_id == "" then
      return
    end

    local existing_provider = type(data.providers[provider_id]) == "table" and data.providers[provider_id] or {}
    local default_url = existing_provider.baseUrl or "http://localhost:11434/v1"

    vim.ui.input({ prompt = "Base URL del endpoint: ", default = default_url }, function(base_url)
      base_url = vim.trim(base_url or "")
      if base_url == "" then
        return
      end

      local apis = {
        "openai-completions",
        "openai-responses",
        "anthropic-messages",
        "google-generative-ai",
      }
      vim.ui.select(apis, {
        prompt = "Protocolo / API del proveedor:",
      }, function(api_type)
        if not api_type then
          return
        end

        vim.ui.input({
          prompt = "API key (literal, $ENV_VAR, !comando, o ej. 'ollama'): ",
          default = existing_provider.apiKey or "",
        }, function(api_key)
          if api_key == nil then
            return
          end
          api_key = vim.trim(api_key)

          vim.ui.input({ prompt = "ID del modelo a agregar (ej: qwen2.5-coder:7b): " }, function(model_id)
            model_id = vim.trim(model_id or "")
            if model_id == "" then
              return
            end

            vim.ui.select({
              { label = "Sin reasoning / thinking", value = false },
              { label = "Con reasoning / thinking", value = true },
            }, {
              prompt = "¿El modelo soporta reasoning?",
              format_item = function(item)
                return item.label
              end,
            }, function(reasoning_choice)
              if not reasoning_choice then
                return
              end

              existing_provider.baseUrl = base_url
              existing_provider.api = api_type
              if api_key ~= "" then
                existing_provider.apiKey = api_key
              end

              existing_provider.models = type(existing_provider.models) == "table" and existing_provider.models or {}
              local updated = false
              for _, m in ipairs(existing_provider.models) do
                if type(m) == "table" and m.id == model_id then
                  m.reasoning = reasoning_choice.value
                  updated = true
                  break
                end
              end
              if not updated then
                table.insert(existing_provider.models, {
                  id = model_id,
                  reasoning = reasoning_choice.value,
                })
              end

              data.providers[provider_id] = existing_provider
              write_models_json(models_path, data)

              agents.set_provider_model(provider_id, model_id)

              vim.notify(
                string.format(
                  "pi-agent: agregado %s/%s en %s (activado)",
                  provider_id,
                  model_id,
                  models_path
                ),
                vim.log.levels.INFO
              )
            end)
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

--- Provider management menu: auth login, custom provider, edit models.json.
function M.manage()
  vim.ui.select({
    {
      id = "auth",
      label = "Autenticar proveedor integrado (auth login)",
    },
    {
      id = "custom",
      label = "Agregar proveedor/modelo compatible (Ollama, LM Studio, proxy...)",
    },
    {
      id = "edit",
      label = "Abrir models.json para editar manualmente",
    },
  }, {
    prompt = "Proveedores y modelos externos (pi-agent):",
    format_item = function(item)
      return item.label
    end,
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

return M