-- Headless smoke test for pi-agent.nvim.
-- Run: nvim --headless -u NONE -i NONE --cmd "set rtp^=." -c "luafile tests/smoke.lua"
-- Exits 0 with "SMOKE OK" on success, non-zero on failure.

local failures = {}

local function check(name, fn)
  local ok, err = pcall(fn)
  if not ok then
    table.insert(failures, name .. ": " .. tostring(err))
  end
end

-- 1. Plugin loads and setup runs without a UI, snacks, or pi.nvim installed.
check("setup", function()
  require("pi_agent").setup({})
end)

-- 2. All user commands are registered.
check("commands", function()
  local cmds = vim.api.nvim_get_commands({ builtin = false })
  for _, name in ipairs({
    "PiAgent",
    "PiAgentToggle",
    "PiAgentResume",
    "PiAgentContinue",
    "PiAgentAsk",
    "PiAgentModels",
    "PiAgentThinking",
    "PiAgentProviders",
    "PiAgentStatus",
  }) do
    assert(cmds[name], "missing command: " .. name)
  end
end)

-- 3. Keymaps are registered in normal mode (matched by description).
check("keymaps", function()
  local expected = {
    "pi-agent: Preguntar al agente (buffer)",
    "pi-agent: Alternar terminal del agente",
    "pi-agent: Reanudar sesión",
    "pi-agent: Cambiar modelo",
    "pi-agent: Estado de backends y selección",
  }
  local descs = {}
  for _, m in ipairs(vim.api.nvim_get_keymap("n")) do
    if m.desc then
      descs[m.desc] = true
    end
  end
  for _, desc in ipairs(expected) do
    assert(descs[desc], "missing keymap desc: " .. desc)
  end
end)

-- 4. Backend detection finds at least the probe list behavior (no crash),
--    and cmd() always returns a non-empty argv starting with a string.
check("agents", function()
  local agents = require("pi_agent.agents")
  local detected = agents.detect()
  assert(type(detected) == "table", "detect() must return a table")
  local cmd = agents.cmd()
  assert(type(cmd) == "table" and #cmd >= 1 and type(cmd[1]) == "string", "cmd() must return argv")
end)

-- 5. State round-trip through the persisted store.
check("state", function()
  local state = require("pi_agent.state")
  state.set("__smoke", "ok")
  assert(state.get("__smoke") == "ok", "state round-trip failed")
  state.set("__smoke", nil)
end)

if #failures > 0 then
  io.stderr:write("SMOKE FAIL\n  - " .. table.concat(failures, "\n  - ") .. "\n")
  vim.cmd("cquit 1")
else
  print("SMOKE OK")
  vim.cmd("qa!")
end