-- Phase 3 Autonomous Agent namespace: visual hunk diffs, tools, @mentions, and multi-turn loop.
local diff = require("pi_agent.agent.diff")
local tools = require("pi_agent.agent.tools")
local mentions = require("pi_agent.agent.mentions")
local loop = require("pi_agent.agent.loop")

local M = {
  phase = 3,
  diff = diff,
  tools = tools,
  mentions = mentions,
  loop = loop,
}

function M.setup()
  diff.setup()
end

return M
