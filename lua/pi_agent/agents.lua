-- Agent backend detection and CLI command building.
-- Backends are plain executables (gentle-shell, pi, agy, or any custom binary);
-- when pablopunk/pi.nvim is installed, provider/model/thinking selections are
-- delegated to its config, otherwise they persist in pi-agent state.
local config = require("pi_agent.config")
local state = require("pi_agent.state")

local M = {}

--- Detect installed agent backends.
--- @return table[] list of { name = string, path = string, forced = boolean|nil }
function M.detect()
  local found = {}
  local forced = config.current.agents.backend
  if forced and forced ~= "" then
    local path
    if forced:match("^[/~]") or forced:match("^%./") then
      path = vim.fn.expand(forced)
    else
      path = vim.fn.exepath(forced)
    end
    if path ~= "" and vim.fn.executable(path) == 1 then
      table.insert(found, { name = vim.fn.fnamemodify(forced, ":t"), path = path, forced = true })
    end
    return found
  end
  for _, name in ipairs(config.current.agents.binaries) do
    local path = vim.fn.exepath(name)
    if path ~= "" then
      table.insert(found, { name = name, path = path })
    end
  end
  return found
end

--- Whether pablopunk/pi.nvim is installed (enables inline features).
--- @return boolean
function M.has_pi_nvim()
  local ok = pcall(require, "pi")
  return ok
end

--- Whether folke/snacks.nvim terminal is installed.
--- @return boolean
function M.has_snacks()
  local ok, snacks = pcall(require, "snacks")
  return ok and snacks.terminal ~= nil
end

--- Active backend: forced config, else the first detected executable.
--- @return table|nil { name, path, forced }
function M.active()
  return M.detect()[1]
end

--- Path (or bare name) of the active backend binary.
function M.binary()
  local a = M.active()
  return a and a.path or config.current.agents.binaries[1]
end

--- Current provider/model/thinking selection.
--- @return table { provider, model, thinking, source }
function M.selection()
  if M.has_pi_nvim() then
    local ok, pi_config = pcall(require, "pi.config")
    if ok then
      local cfg = pi_config.get()
      return {
        provider = cfg.provider,
        model = cfg.model,
        thinking = cfg.thinking,
        source = "pi.nvim",
      }
    end
  end
  return {
    provider = state.get("provider"),
    model = state.get("model"),
    thinking = state.get("thinking"),
    source = "pi-agent",
  }
end

function M.set_provider_model(provider, model)
  if M.has_pi_nvim() then
    local ok, pi_config = pcall(require, "pi.config")
    if ok then
      local cfg = pi_config.get()
      cfg.provider = provider
      cfg.model = model
      return
    end
  end
  state.set("provider", provider)
  state.set("model", model)
end

function M.set_thinking(level)
  if M.has_pi_nvim() then
    local ok, pi_config = pcall(require, "pi.config")
    if ok then
      local cfg = pi_config.get()
      cfg.thinking = level
      return
    end
  end
  state.set("thinking", level)
end

--- Build a CLI command for the active backend.
--- Note: pi CLI requires `--model` whenever `--provider` is supplied.
--- @param extra_args string[]|nil appended after backend flags
--- @return string[]
function M.cmd(extra_args)
  local cmd = { M.binary() }
  local sel = M.selection()
  if sel.model and sel.model ~= "" then
    if sel.provider and sel.provider ~= "" then
      vim.list_extend(cmd, { "--provider", sel.provider })
    end
    vim.list_extend(cmd, { "--model", sel.model })
  end
  if sel.thinking and sel.thinking ~= "" and sel.thinking ~= "off" then
    vim.list_extend(cmd, { "--thinking", sel.thinking })
  end
  vim.list_extend(cmd, config.current.agents.extra_args or {})
  if extra_args then
    vim.list_extend(cmd, extra_args)
  end
  return cmd
end

--- Resolve the models.json path for custom providers.
function M.models_json_path()
  local override = config.current.agents.models_json
  if override and override ~= "" then
    return vim.fn.expand(override)
  end
  local home = vim.env.GENTLE_SHELL_HOME
  if not home or home == "" then
    home = vim.fn.expand("~/.gentle-shell/agent")
  else
    home = vim.fn.expand(home)
  end
  return home .. "/models.json"
end

return M
