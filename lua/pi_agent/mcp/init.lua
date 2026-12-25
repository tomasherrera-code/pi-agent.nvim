-- Phase 4: Lightweight Model Context Protocol (MCP) client over `stdio` JSON-RPC 2.0.
-- Spawns configured MCP servers asynchronously with `vim.system`, completes the
-- `initialize` -> `tools/list` handshake, and bridges external MCP tools directly
-- into `pi_agent.agent.tools` (`mcp__<server>__<tool>`).
local config = require("pi_agent.config")
local agent_tools = require("pi_agent.agent.tools")
local ui = require("pi_agent.ui")

local M = {}

local servers = {} -- name -> { name, job, next_id, pending, buffer, tools, ready }
local provider_registered = false

local function sanitize_id(s)
  return tostring(s or ""):gsub("[^%w_]", "_")
end

local function register_into_agent_tools()
  if provider_registered then
    return
  end
  provider_registered = true

  agent_tools.register_provider("mcp", {
    schemas = function()
      local out = {}
      for sname, srv in pairs(servers) do
        if srv.ready and type(srv.tools) == "table" then
          local prefix = "mcp__" .. sanitize_id(sname) .. "__"
          for _, t in ipairs(srv.tools) do
            table.insert(out, {
              type = "function",
              ["function"] = {
                name = prefix .. t.name,
                description = string.format("[MCP:%s] %s", sname, t.description or t.name),
                parameters = t.inputSchema or { type = "object", properties = {} },
              },
            })
          end
        end
      end
      return out
    end,
    owns = function(call_name)
      return type(call_name) == "string" and call_name:match("^mcp__") ~= nil
    end,
    execute = function(call_name, args, cb)
      for sname, srv in pairs(servers) do
        local prefix = "mcp__" .. sanitize_id(sname) .. "__"
        if call_name:sub(1, #prefix) == prefix then
          local orig_tool = call_name:sub(#prefix + 1)
          M.call_tool(sname, orig_tool, args, cb)
          return
        end
      end
      cb("Error: MCP server not connected for " .. tostring(call_name))
    end,
  })
end

local function send_rpc(srv, method, params, cb)
  if not srv or not srv.job then
    if cb then
      cb(nil, "MCP server process is not running")
    end
    return
  end

  local msg = {
    jsonrpc = "2.0",
    method = method,
    params = params or vim.empty_dict(),
  }
  if cb then
    local id = srv.next_id
    srv.next_id = id + 1
    msg.id = id
    srv.pending[id] = cb
  end

  local encoded = vim.json.encode(msg) .. "\n"
  pcall(function()
    srv.job:write(encoded)
  end)
end

local function dispatch_incoming(srv, decoded)
  if type(decoded) ~= "table" or decoded.id == nil then
    return
  end
  local cb = srv.pending[decoded.id]
  if cb then
    srv.pending[decoded.id] = nil
    vim.schedule(function()
      cb(decoded.result, decoded.error)
    end)
  end
end

local function feed_stdout(srv, chunk)
  if not chunk or chunk == "" then
    return
  end
  srv.buffer = srv.buffer .. chunk

  while true do
    srv.buffer = srv.buffer:gsub("^[\r\n]+", "")
    if srv.buffer == "" then
      break
    end

    local cl_len = srv.buffer:match("^Content%-Length:%s*(%d+)")
    if cl_len then
      local _, hdr_end = srv.buffer:find("\r?\n\r?\n")
      if not hdr_end then
        break
      end
      local body_len = tonumber(cl_len)
      if #srv.buffer < hdr_end + body_len then
        break
      end
      local body = srv.buffer:sub(hdr_end + 1, hdr_end + body_len)
      srv.buffer = srv.buffer:sub(hdr_end + body_len + 1)
      local ok, decoded = pcall(vim.json.decode, body)
      if ok then
        dispatch_incoming(srv, decoded)
      end
    else
      local nl = srv.buffer:find("\n", 1, true)
      if not nl then
        break
      end
      local line = srv.buffer:sub(1, nl - 1):gsub("\r$", "")
      srv.buffer = srv.buffer:sub(nl + 1)
      local ok, decoded = pcall(vim.json.decode, line)
      if ok then
        dispatch_incoming(srv, decoded)
      end
    end
  end
end

--- Connect an MCP `stdio` server and discover its tools asynchronously.
--- @param name string
--- @param spec table { command: string|string[], cwd?: string, env?: table }
--- @param on_ready fun(ok: boolean, tools_or_err: any)|nil
function M.connect(name, spec, on_ready)
  register_into_agent_tools()
  M.disconnect(name)

  local cmd = spec.command
  if type(cmd) == "string" then
    cmd = vim.split(cmd, "%s+", { trimempty = true })
  end
  if type(cmd) ~= "table" or #cmd == 0 then
    if on_ready then
      on_ready(false, "Invalid MCP command")
    end
    return
  end

  local srv = {
    name = name,
    job = nil,
    next_id = 1,
    pending = {},
    buffer = "",
    tools = {},
    ready = false,
  }
  servers[name] = srv

  local ok_spawn, job = pcall(vim.system, cmd, {
    stdin = true,
    text = true,
    cwd = spec.cwd,
    env = spec.env,
    stdout = function(err, data)
      if not err and data then
        feed_stdout(srv, data)
      end
    end,
  }, function()
    srv.ready = false
    srv.job = nil
  end)

  if not ok_spawn or not job then
    servers[name] = nil
    if on_ready then
      on_ready(false, "Failed to spawn MCP server: " .. tostring(name))
    end
    return
  end
  srv.job = job

  send_rpc(srv, "initialize", {
    protocolVersion = "2024-11-05",
    capabilities = vim.empty_dict(),
    clientInfo = { name = "pi-agent.nvim", version = "0.4.0" },
  }, function(init_res, init_err)
    if init_err or not init_res then
      if on_ready then
        on_ready(false, init_err and init_err.message or "MCP initialize failed")
      end
      return
    end
    send_rpc(srv, "notifications/initialized", vim.empty_dict(), nil)
    send_rpc(srv, "tools/list", vim.empty_dict(), function(list_res, list_err)
      if list_err or type(list_res) ~= "table" then
        if on_ready then
          on_ready(false, list_err and list_err.message or "MCP tools/list failed")
        end
        return
      end
      srv.tools = type(list_res.tools) == "table" and list_res.tools or {}
      srv.ready = true
      if on_ready then
        on_ready(true, srv.tools)
      end
    end)
  end)
end

--- Invoke `tools/call` on a connected MCP server.
--- @param server_name string
--- @param tool_name string
--- @param args table
--- @param cb fun(output: string)
function M.call_tool(server_name, tool_name, args, cb)
  local srv = servers[server_name]
  if not srv or not srv.ready then
    cb("Error: MCP server '" .. tostring(server_name) .. "' is not connected")
    return
  end

  send_rpc(srv, "tools/call", {
    name = tool_name,
    arguments = args or vim.empty_dict(),
  }, function(res, err)
    if err then
      cb("MCP Error: " .. tostring(type(err) == "table" and err.message or err))
      return
    end
    local parts = {}
    for _, item in ipairs((type(res) == "table" and res.content) or {}) do
      if type(item) == "table" and item.type == "text" and type(item.text) == "string" then
        table.insert(parts, item.text)
      else
        table.insert(parts, vim.json.encode(item))
      end
    end
    cb(#parts > 0 and table.concat(parts, "\n") or vim.json.encode(res or {}))
  end)
end

function M.disconnect(name)
  local srv = servers[name]
  if not srv then
    return
  end
  servers[name] = nil
  srv.ready = false
  if srv.job then
    pcall(function()
      srv.job:kill(15)
    end)
  end
end

function M.stop_all()
  for name, _ in pairs(servers) do
    M.disconnect(name)
  end
end

function M.status_rows()
  local rows = {}
  for name, srv in pairs(servers) do
    table.insert(rows, {
      icon = "providers",
      label = "MCP · " .. name,
      value = srv.ready and string.format("conectado (%d tools)", #(srv.tools or {})) or "desconectado",
      value_hl = srv.ready and "PiAgentActive" or "DiagnosticWarn",
    })
  end
  return rows
end

function M.show_status()
  local rows = M.status_rows()
  if #rows == 0 then
    rows = {
      {
        icon = "providers",
        label = "Servidores MCP",
        value = "ninguno configurado en setup({ mcp = { servers = ... } })",
        value_hl = "PiAgentMuted",
      },
    }
  end
  ui.card(rows, { title = "MCP · Servidores", icon = "providers" })
end

function M.setup()
  register_into_agent_tools()
  local mcfg = (config.current and config.current.mcp) or {}
  for name, spec in pairs(mcfg.servers or {}) do
    if spec and spec.enabled ~= false then
      M.connect(name, spec)
    end
  end

  local group = vim.api.nvim_create_augroup("PiAgentMCP", { clear = true })
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    callback = M.stop_all,
  })
end

return M
