-- Persisted agent selection state (provider/model/thinking), used when
-- pablopunk/pi.nvim is not installed and has no config to delegate to.
local M = {}

local cache = nil
local cached_path = nil

local function state_path()
  if vim.env.PI_AGENT_STATE_FILE and vim.env.PI_AGENT_STATE_FILE ~= "" then
    return vim.env.PI_AGENT_STATE_FILE
  end
  return vim.fn.stdpath("data") .. "/pi-agent/state.json"
end

local function load()
  local path = state_path()
  if cache and cached_path == path then
    return cache
  end
  cached_path = path
  if vim.fn.filereadable(path) == 1 then
    local ok, decoded = pcall(vim.json.decode, table.concat(vim.fn.readfile(path), "\n"))
    if ok and type(decoded) == "table" then
      cache = decoded
      return cache
    end
  end
  cache = {}
  return cache
end

function M.get(key)
  return load()[key]
end

function M.set(key, value)
  local data = load()
  data[key] = value
  local path = state_path()
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  vim.fn.writefile({ vim.json.encode(data) }, path)
end

return M
