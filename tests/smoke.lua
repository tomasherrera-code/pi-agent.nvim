-- Headless test suite for pi-agent.nvim.
-- Run: nvim --headless -u NONE -i NONE --cmd "set rtp^=." -c "luafile tests/smoke.lua"
-- Exits 0 with "SMOKE OK" on success, non-zero on failure.

local failures = {}
local tmp_state = vim.fn.tempname() .. ".json"
local tmp_chat_sessions = vim.fn.tempname() .. "_sessions.json"
vim.env.PI_AGENT_STATE_FILE = tmp_state
vim.env.PI_AGENT_CHAT_SESSIONS_FILE = tmp_chat_sessions

local function check(name, fn)
  local ok, err = pcall(fn)
  if not ok then
    table.insert(failures, name .. ": " .. tostring(err))
  end
end

-- 1. Plugin loads and setup runs with minimalist adaptive defaults.
check("setup_defaults", function()
  vim.g.mapleader = " "
  require("pi_agent").setup({})
  local cfg = require("pi_agent.config").current
  assert(cfg.theme.preset == "auto", "default theme.preset must be 'auto'")
  assert(cfg.ui.icons == true, "default ui.icons must be true")
  assert(cfg.terminal.layout == "float", "default terminal.layout must be 'float'")
end)

-- 2. Adaptive theme links to system/colorscheme highlight groups; rose preset keeps custom palette.
check("adaptive_theme", function()
  local theme = require("pi_agent.theme")
  theme.apply()
  local hl_norm = vim.api.nvim_get_hl(0, { name = "PiAgentFloatNormal", link = true })
  local hl_border = vim.api.nvim_get_hl(0, { name = "PiAgentFloatBorder", link = true })
  assert(hl_norm.link == "NormalFloat", "auto theme must link PiAgentFloatNormal -> NormalFloat")
  assert(hl_border.link == "FloatBorder", "auto theme must link PiAgentFloatBorder -> FloatBorder")

  require("pi_agent.config").current.theme.preset = "rose"
  theme.apply()
  local rose_norm = vim.api.nvim_get_hl(0, { name = "PiAgentFloatNormal", link = true })
  assert(rose_norm.link == nil and rose_norm.bg ~= nil, "rose preset must set explicit bg color")

  require("pi_agent.config").current.theme.preset = "auto"
  theme.apply()
end)

-- 3. Semantic icons match every option and respect ui.icons = false.
check("icons", function()
  local icons = require("pi_agent.icons")
  for _, key in ipairs({
    "agent",
    "ask",
    "selection",
    "model",
    "thinking",
    "providers",
    "resume",
    "status",
    "menu",
  }) do
    local ic = icons.get(key)
    assert(type(ic) == "string" and #ic > 0, "missing icon for " .. key)
  end
  for _, lvl in ipairs({ "off", "minimal", "low", "medium", "high", "xhigh" }) do
    local ic = icons.thinking_level(lvl)
    assert(type(ic) == "string" and #ic > 0, "missing thinking icon for " .. lvl)
  end

  require("pi_agent.config").current.ui.icons = false
  assert(icons.get("model") == "", "icons.get must return empty string when ui.icons=false")
  assert(icons.prefix("model") == "", "icons.prefix must return empty string when ui.icons=false")
  require("pi_agent.config").current.ui.icons = true
end)

-- 4. Unified :Pi command with subcommand completion + pruned legacy commands.
check("commands", function()
  local cmds = vim.api.nvim_get_commands({ builtin = false })
  for _, name in ipairs({
    "Pi",
    "PiChat",
    "InlineEdit",
    "PiAgent",
    "PiAgentToggle",
    "PiAgentResume",
    "PiAgentModels",
    "PiAgentThinking",
    "PiAgentProviders",
    "PiAgentStatus",
  }) do
    assert(cmds[name], "missing command: " .. name)
  end
  assert(cmds.PiAgentAsk == nil, "PiAgentAsk should be removed")
  assert(cmds.PiAgentContinue == nil, "PiAgentContinue should be removed")

  local completions = vim.fn.getcompletion("Pi ", "cmdline")
  local set = {}
  for _, c in ipairs(completions) do
    set[c] = true
  end
  for _, sub in ipairs({ "chat", "cursor", "toggle", "send", "models", "thinking", "providers", "resume", "status" }) do
    assert(set[sub], "missing :Pi subcommand completion: " .. sub)
  end
  for _, removed in ipairs({ "ask", "continue", "router" }) do
    assert(not set[removed], ":Pi subcommand '" .. removed .. "' must be removed")
  end
end)

-- 5. Keymaps carry semantic icons, pruned maps (aR, aM) are absent, and dead pi.nvim maps are omitted.
check("keymaps", function()
  local n_maps = {}
  for _, m in ipairs(vim.api.nvim_get_keymap("n")) do
    n_maps[m.lhs] = m.desc or ""
  end
  for _, lhs in ipairs({ " aa", " aC", " at", " am", " ah", " ap", " ar", " aS", " a " }) do
    assert(n_maps[lhs], "missing normal keymap: '" .. lhs .. "'")
    assert(n_maps[lhs]:find("pi%-agent:"), "keymap desc missing prefix for '" .. lhs .. "'")
  end
  for _, dead in ipairs({ " ac", " as", " al", " aR", " aM" }) do
    assert(n_maps[dead] == nil, "pruned/dead keymap should be omitted: '" .. dead .. "'")
  end

  local x_maps = {}
  for _, m in ipairs(vim.api.nvim_get_keymap("x")) do
    x_maps[m.lhs] = m.desc or ""
  end
  assert(x_maps[" aa"], "missing visual keymap ' aa'")
  assert(x_maps[" av"], "missing visual keymap ' av'")
end)

-- 6. Native floating terminal opens, toggles hide, and toggles re-show same buffer without snacks.nvim.
check("native_floating_terminal", function()
  local terminal = require("pi_agent.terminal")
  terminal.toggle({ "sh", "-c", "sleep 5" }, { title = "test" })
  local st1 = terminal.state()
  assert(st1.buf and vim.api.nvim_buf_is_valid(st1.buf), "terminal buffer must be valid")
  assert(st1.win and vim.api.nvim_win_is_valid(st1.win), "terminal window must be open")
  local win_cfg = vim.api.nvim_win_get_config(st1.win)
  assert(win_cfg.relative == "editor", "terminal must open as a floating window without snacks.nvim")
  local first_buf = st1.buf

  -- Second toggle hides the float while keeping buffer/process alive.
  terminal.toggle({ "sh", "-c", "sleep 5" }, { title = "test" })
  local st2 = terminal.state()
  assert(st2.win == nil or not vim.api.nvim_win_is_valid(st2.win), "second toggle must hide window")
  assert(st2.buf == first_buf and terminal.is_running(), "process must remain alive when hidden")

  -- Third toggle re-opens the exact same buffer.
  terminal.toggle({ "sh", "-c", "sleep 5" }, { title = "test" })
  local st3 = terminal.state()
  assert(st3.buf == first_buf, "third toggle must reuse persistent buffer")
  assert(st3.win and vim.api.nvim_win_is_valid(st3.win), "third toggle must show float again")

  terminal.reset()
  assert(not terminal.is_running(), "terminal.reset() must stop running session")
end)

-- 7. Native context extraction works without pi.nvim.
check("native_context", function()
  local context = require("pi_agent.context")
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(buf, "/tmp/pi_agent_smoke_sample.lua")
  vim.bo[buf].filetype = "lua"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
    "local x = 1",
    "local y = 2",
    "return x + y",
  })
  vim.api.nvim_set_current_buf(buf)
  vim.api.nvim_buf_set_mark(buf, "<", 1, 0, {})
  vim.api.nvim_buf_set_mark(buf, ">", 2, 10, {})

  local sel = context.selection_from_marks(buf)
  assert(sel and sel.start_line == 1 and sel.end_line == 2, "selection line range mismatch")
  assert(sel.text:find("local x = 1", 1, true) and sel.text:find("local y = 2", 1, true), "selection text mismatch")

  local formatted = context.format_selection_prompt(buf, sel, "Explain this")
  assert(formatted:find("Explain this", 1, true), "prompt missing from formatted selection")
  assert(formatted:find("L1-L2", 1, true), "line range missing from formatted selection")
  assert(formatted:find("```lua", 1, true), "fenced filetype block missing")
  vim.api.nvim_buf_delete(buf, { force = true })
end)

-- 8. Backend CLI command builder guards --provider without --model.
check("agents_cmd", function()
  local agents = require("pi_agent.agents")
  local state = require("pi_agent.state")
  local prev_p, prev_m = state.get("provider"), state.get("model")

  state.set("provider", "antigravity")
  state.set("model", nil)
  local cmd_no_model = agents.cmd()
  for _, arg in ipairs(cmd_no_model) do
    assert(arg ~= "--provider", "--provider must not be passed without --model")
  end

  state.set("model", "gemini-4-carbon")
  local cmd_with_model = agents.cmd()
  local has_p, has_m = false, false
  for _, arg in ipairs(cmd_with_model) do
    if arg == "--provider" then has_p = true end
    if arg == "--model" then has_m = true end
  end
  assert(has_p and has_m, "--provider and --model must both be passed when model is set")

  state.set("provider", prev_p)
  state.set("model", prev_m)
end)

-- 9. State round-trip through persisted store.
check("state", function()
  local state = require("pi_agent.state")
  state.set("__smoke", "ok")
  assert(state.get("__smoke") == "ok", "state round-trip failed")
  state.set("__smoke", nil)
end)

-- 10. Healthcheck runs cleanly.
check("health", function()
  local health = require("pi_agent.health")
  assert(type(health.check) == "function", "health.check must be a function")
  health.check()
end)

-- 11. Phase 1 modular tree loads cleanly.
check("phase1_layout", function()
  assert(vim.fn.filereadable("plugin/pi_agent.lua") == 1, "missing plugin/pi_agent.lua")
  for _, mod in ipairs({
    "pi_agent.api",
    "pi_agent.api.sse",
    "pi_agent.api.adapters.openai",
    "pi_agent.api.adapters.gemini",
    "pi_agent.context.fim",
    "pi_agent.ui.ghost",
    "pi_agent.ui.input",
    "pi_agent.completion",
    "pi_agent.agent",
  }) do
    local ok, loaded = pcall(require, mod)
    assert(ok and type(loaded) == "table", "failed loading module " .. mod .. ": " .. tostring(loaded))
  end
end)

-- 12. Stateful SSE line parser handles arbitrary mid-line TCP chunk splits and CRLF.
check("sse_chunk_parser", function()
  local sse = require("pi_agent.api.sse")
  local payloads = {}
  local done_count = 0
  local parser = sse.new_parser(function(data)
    table.insert(payloads, data)
  end, function()
    done_count = done_count + 1
  end)

  parser:feed(": keep-alive\r\ndata: {\"delta\":")
  parser:feed("\"hel\"}\r\ndata: {\"delta\":\"lo\"}\n")
  parser:feed("event: message\ndata: [DO")
  parser:feed("NE]\r\n")
  parser:flush()

  assert(#payloads == 2, "expected 2 SSE data payloads, got " .. tostring(#payloads))
  assert(vim.json.decode(payloads[1]).delta == "hel", "chunk 1 mismatch")
  assert(vim.json.decode(payloads[2]).delta == "lo", "chunk 2 mismatch")
  assert(done_count == 1, "expected [DONE] signal once")
end)

-- 13. FIM context collector extracts prefix, suffix, filetype, and recent buffer context.
check("fim_context_builder", function()
  local fim = require("pi_agent.context.fim")
  local helper_buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(helper_buf, "/tmp/pi_fim_helper.lua")
  vim.bo[helper_buf].filetype = "lua"
  vim.api.nvim_buf_set_lines(helper_buf, 0, -1, false, { "local function helper(a, b) return a + b end" })

  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(buf, "/tmp/pi_fim_target.lua")
  vim.bo[buf].filetype = "lua"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
    "local res = helper(",
    "return res",
  })
  vim.api.nvim_set_current_buf(buf)
  vim.api.nvim_win_set_cursor(0, { 1, 19 })

  local ctx = fim.collect(buf, 1, 19)
  assert(ctx.filetype == "lua", "filetype mismatch")
  assert(ctx.prefix:find("local res = helper(", 1, true), "prefix missing cursor line")
  assert(ctx.suffix:find("return res", 1, true), "suffix missing following line")
  assert(ctx.recent_context:find("helper(a, b)", 1, true), "recent buffer snippet missing")

  vim.api.nvim_buf_delete(buf, { force = true })
  vim.api.nvim_buf_delete(helper_buf, { force = true })
end)

-- 14. End-to-end loopback curl SSE streaming, :kill() cancellation, ghost extmarks,
--     word-by-word accept, cmp fallback guard, full multiline accept, and dismiss.
check("fim_e2e_sse_streaming_and_cancel", function()
  local completion = require("pi_agent.completion")
  local ghost = require("pi_agent.ui.ghost")
  local cfg = require("pi_agent.config").current

  local py_server = [[
import http.server, socketserver, sys, time, json

class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args): pass
    def do_POST(self):
        auth = self.headers.get("Authorization", "")
        length = int(self.headers.get("Content-Length", "0"))
        _ = self.rfile.read(length)
        if auth != "Bearer smoke-secret-token":
            self.send_response(401)
            self.end_headers()
            return
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        if self.path.endswith("/slow"):
            self.wfile.write(b'data: {"choices":[{"delta":{"content":"stale"}}]}\n\n')
            self.wfile.flush()
            time.sleep(4)
            return
        chunks = [
            b'data: {"choices":[{"delta":{"co',
            b'ntent":"world)"}}]}\r\n\r\n',
            b'data: {"choices":[{"delta":{"content":"\\n  return true"}}]}\n\n',
            b'data: [DONE]\n\n',
        ]
        for c in chunks:
            self.wfile.write(c)
            self.wfile.flush()
            time.sleep(0.02)

httpd = socketserver.ThreadingTCPServer(("127.0.0.1", 0), Handler)
httpd.daemon_threads = True
print("PORT=" + str(httpd.server_address[1]), flush=True)
httpd.serve_forever()
]]

  local port = nil
  local srv = vim.system({ "python3", "-u", "-c", py_server }, {
    text = true,
    stdout = function(_, data)
      if data and not port then
        local p = data:match("PORT=(%d+)")
        if p then
          port = tonumber(p)
        end
      end
    end,
  })

  local ok_srv = vim.wait(3000, function() return port ~= nil end, 20)
  assert(ok_srv and port, "local mock SSE server failed to bind")

  local prev_ve = vim.o.virtualedit
  vim.o.virtualedit = "onemore"
  local ok_run, run_err = pcall(function()
    local buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(buf, "/tmp/pi_fim_e2e.lua")
    vim.bo[buf].filetype = "lua"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "print(" })
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_win_set_cursor(0, { 1, 6 })

    -- Point completion to local slow endpoint first, then cancel by superseding with fast /v1.
    cfg.completion.enabled = true
    cfg.completion.provider = "custom_test"
    cfg.api.providers.custom_test = {
      api_type = "openai",
      endpoint = string.format("http://127.0.0.1:%d/slow", port),
      model = "mock-fim",
      api_key = function() return "smoke-secret-token" end,
    }

    completion.trigger({ immediate = true })
    local started_slow = vim.wait(1500, function() return completion.is_inflight() end, 15)
    assert(started_slow, "slow SSE request did not start")

    -- Supersede immediately: must :kill() slow curl and stream from fast endpoint.
    cfg.api.providers.custom_test.endpoint = string.format("http://127.0.0.1:%d/v1/chat/completions", port)
    completion.trigger({ immediate = true })

    local arrived = vim.wait(3000, function()
      return ghost.has_suggestion(buf) and not completion.is_inflight()
    end, 20)
    assert(arrived, "FIM ghost suggestion did not finish streaming")
    assert(ghost.current_text() == "world)\n  return true", "unexpected ghost text: " .. tostring(ghost.current_text()))

    local marks = vim.api.nvim_buf_get_extmarks(buf, ghost.namespace(), 0, -1, { details = true })
    assert(#marks == 1, "expected 1 ghost extmark")
    assert(marks[1][4].virt_text and marks[1][4].virt_lines, "expected both inline virt_text and multiline virt_lines")

    -- Word-by-word accept (<C-Right>): consumes 'world', leaves ')\n  return true'.
    assert(completion.accept_word() == true, "accept_word should return true")
    assert(vim.api.nvim_buf_get_lines(buf, 0, -1, false)[1] == "print(world", "line after accept_word mismatch")
    assert(ghost.current_text() == ")\n  return true", "remaining ghost text mismatch: " .. tostring(ghost.current_text()))

    -- nvim-cmp popup visibility must prevent <Tab> hijack.
    package.loaded["cmp"] = { visible = function() return true end }
    assert(completion.should_yield_to_menu() == true, "must yield when nvim-cmp menu is visible")
    package.loaded["cmp"] = nil

    -- Full accept (<Tab>): inserts remaining multiline completion and clears ghost extmarks.
    assert(completion.accept() == true, "accept should return true")
    local final_lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    assert(#final_lines == 2 and final_lines[1] == "print(world)" and final_lines[2] == "  return true", "multiline accept mismatch")
    assert(not ghost.has_suggestion(buf), "ghost suggestion must be cleared after accept")

    -- Dismiss clears rendered ghost text without mutating buffer.
    ghost.render(buf, 2, 13, " -- trailing")
    assert(ghost.has_suggestion(buf), "manual ghost render failed")
    completion.dismiss()
    assert(not ghost.has_suggestion(buf), "dismiss failed to clear ghost text")

    vim.api.nvim_buf_delete(buf, { force = true })
  end)
  vim.o.virtualedit = prev_ve

  pcall(function() srv:kill(9) end)
  if not ok_run then
    error(run_err)
  end
end)

-- 15. Isolated Inline Edit (lua/pi_agent/inline_edit.lua): cursor float, visual/normal
--     context, multi-chunk SSE buffer streaming with fence stripping, temporary
--     line_hl_group extmark cleared on InsertEnter/timer, and single-step atomic `u` undo.
check("inline_edit_e2e", function()
  local inline_edit = require("pi_agent.inline_edit")
  local cfg = require("pi_agent.config").current

  local cmds = vim.api.nvim_get_commands({ builtin = false })
  assert(cmds.InlineEdit, "missing :InlineEdit command")

  local has_n, has_x = false, false
  for _, m in ipairs(vim.api.nvim_get_keymap("n")) do
    if m.lhs == "<C-I>" or m.lhs == "<Tab>" then
      if m.desc and m.desc:find("Inline Edit", 1, true) then has_n = true end
    end
  end
  for _, m in ipairs(vim.api.nvim_get_keymap("x")) do
    if m.lhs == "<C-I>" or m.lhs == "<Tab>" then
      if m.desc and m.desc:find("Inline Edit", 1, true) then has_x = true end
    end
  end
  assert(has_n and has_x, "missing <C-i> Inline Edit keymaps in Normal/Visual modes")

  local py_server = [[
import http.server, socketserver, time

class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args): pass
    def do_POST(self):
        length = int(self.headers.get("Content-Length", "0"))
        body = self.rfile.read(length).decode("utf-8", "replace")
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        chunks = [
            b'data: {"choices":[{"delta":{"content":"```lua\\n"}}]}\n\n',
            b'data: {"choices":[{"delta":{"content":"local function sum(a, b)\\n"}}]}\n\n',
            b'data: {"choices":[{"delta":{"content":"  return a + b\\nend"}}]}\n\n',
            b'data: {"choices":[{"delta":{"content":"\\n```"}}]}\n\n',
            b'data: [DONE]\n\n',
        ]
        for c in chunks:
            self.wfile.write(c)
            self.wfile.flush()
            time.sleep(0.02)

httpd = socketserver.ThreadingTCPServer(("127.0.0.1", 0), Handler)
httpd.daemon_threads = True
print("PORT=" + str(httpd.server_address[1]), flush=True)
httpd.serve_forever()
]]

  local port = nil
  local srv = vim.system({ "python3", "-u", "-c", py_server }, {
    text = true,
    stdout = function(_, data)
      if data and not port then
        local p = data:match("PORT=(%d+)")
        if p then port = tonumber(p) end
      end
    end,
  })
  assert(vim.wait(3000, function() return port ~= nil end, 20), "inline_edit mock server failed to bind")

  local ok_run, run_err = pcall(function()
    cfg.completion.provider = "inline_edit_mock"
    cfg.api.providers.inline_edit_mock = {
      api_type = "openai",
      endpoint = string.format("http://127.0.0.1:%d/v1/chat/completions", port),
      model = "mock-edit",
      api_key = "test-key",
    }

    local buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(buf, "/tmp/pi_inline_edit_e2e.lua")
    vim.bo[buf].filetype = "lua"
    local orig = {
      "-- header",
      "local function add(a, b) return a+b end",
      "-- footer",
    }
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, orig)
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_win_set_cursor(0, { 2, 0 })

    -- Open cursor-relative floating input and verify geometry before submitting.
    local prompt_win, prompt_buf = inline_edit.prompt()
    assert(prompt_win and vim.api.nvim_win_is_valid(prompt_win), "inline_edit prompt window did not open")
    local wcfg = vim.api.nvim_win_get_config(prompt_win)
    -- Neovim normalizes `relative = "cursor"` to `relative = "win"` in `nvim_win_get_config`.
    assert((wcfg.relative == "cursor" or wcfg.relative == "win") and wcfg.height == 1 and wcfg.width == 55, "expected 55x1 cursor-relative float")

    vim.api.nvim_buf_set_lines(prompt_buf, 0, -1, false, { "Rename add to sum and format multiline" })
    inline_edit._submit_active()
    assert(not vim.api.nvim_win_is_valid(prompt_win), "prompt float must close on submit")

    local done = vim.wait(3000, function()
      return not inline_edit.is_streaming()
        and vim.api.nvim_buf_line_count(buf) == 5
    end, 20)
    assert(done, "inline_edit streaming did not finish as expected")

    local edited = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    assert(edited[1] == "-- header", "header must remain intact")
    assert(edited[2] == "local function sum(a, b)", "fences must be stripped and code streamed: got " .. tostring(edited[2]))
    assert(edited[3] == "  return a + b" and edited[4] == "end", "multiline body mismatch")
    assert(edited[5] == "-- footer", "footer must remain intact")

    -- Temporary line_hl_group extmarks must exist right after stream finishes,
    -- and clear immediately upon InsertEnter.
    local marks_before = vim.api.nvim_buf_get_extmarks(buf, inline_edit.namespace(), 0, -1, { details = true })
    assert(#marks_before >= 1 and marks_before[1][4].line_hl_group ~= nil, "expected line_hl_group extmarks during/after stream")
    vim.api.nvim_exec_autocmds("InsertEnter", { buffer = buf })
    local marks_after = vim.api.nvim_buf_get_extmarks(buf, inline_edit.namespace(), 0, -1, {})
    assert(#marks_after == 0, "InsertEnter must auto-clear inline_edit line highlights")

    -- Single native `u` (undo) must restore the entire 4-chunk stream back to `orig` in ONE step!
    vim.cmd("silent undo")
    local restored = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    assert(vim.deep_equal(restored, orig), "single undo failed to restore original lines atomically: " .. vim.inspect(restored))

    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  pcall(function() srv:kill(9) end)
  if not ok_run then
    error(run_err)
  end
end)

-- 16. Phase 2: Next Edit Suggestions (NES) — edit tracking, margin sign + virtual preview
--     on target line, <M-n> jump-and-apply, and atomic undo.
check("phase2_nes_e2e", function()
  local nes = require("pi_agent.nes")
  local cfg = require("pi_agent.config").current

  local has_mn = false
  for _, m in ipairs(vim.api.nvim_get_keymap("n")) do
    if m.lhs == "<M-n>" and m.desc and m.desc:find("Next Edit", 1, true) then
      has_mn = true
    end
  end
  assert(has_mn, "missing <M-n> Next Edit Suggestion keymap")

  local py_server = [[
import http.server, socketserver

class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args): pass
    def do_POST(self):
        length = int(self.headers.get("Content-Length", "0"))
        _ = self.rfile.read(length)
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        payload = '{"line":6,"end_line":6,"replacement":"local msg = M.greet(\\"Ana\\", \\"Hola \\")","reason":"update call site"}'
        esc = payload.replace('\\', '\\\\').replace('"', '\\"')
        self.wfile.write(('data: {"choices":[{"delta":{"content":"' + esc + '"}}]}\n\n').encode())
        self.wfile.write(b'data: [DONE]\n\n')
        self.wfile.flush()

httpd = socketserver.ThreadingTCPServer(("127.0.0.1", 0), Handler)
httpd.daemon_threads = True
print("PORT=" + str(httpd.server_address[1]), flush=True)
httpd.serve_forever()
]]

  local port = nil
  local srv = vim.system({ "python3", "-u", "-c", py_server }, {
    text = true,
    stdout = function(_, data)
      if data and not port then
        local p = data:match("PORT=(%d+)")
        if p then port = tonumber(p) end
      end
    end,
  })
  assert(vim.wait(3000, function() return port ~= nil end, 20), "NES mock server failed to bind")

  local ok_run, run_err = pcall(function()
    cfg.nes.enabled = true
    cfg.completion.provider = "nes_mock"
    cfg.api.providers.nes_mock = {
      api_type = "openai",
      endpoint = string.format("http://127.0.0.1:%d/v1/chat/completions", port),
      model = "mock-nes",
      api_key = "test-key",
    }

    local buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(buf, "/tmp/pi_nes_e2e.lua")
    vim.bo[buf].filetype = "lua"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "local M = {}",
      "",
      "function M.greet(name)",
      "  return 'hi ' .. name",
      "end",
      'local msg = M.greet("Ana")',
    })
    vim.api.nvim_set_current_buf(buf)
    nes.snapshot(buf)

    -- Simulate user editing line 3 (signature change).
    vim.api.nvim_win_set_cursor(0, { 3, 0 })
    vim.api.nvim_buf_set_lines(buf, 2, 3, false, { "function M.greet(name, prefix)" })
    nes.record_edit(buf)
    nes.trigger({ immediate = true })

    local arrived = vim.wait(3000, function()
      return nes.has_suggestion(buf)
    end, 20)
    assert(arrived, "NES suggestion did not arrive")

    local marks = vim.api.nvim_buf_get_extmarks(buf, nes.namespace(), 0, -1, { details = true })
    assert(#marks == 1 and marks[1][2] == 5, "expected NES extmark on 0-indexed row 5 (line 6)")
    assert(marks[1][4].sign_text ~= nil and marks[1][4].virt_text ~= nil, "expected both sign_text and virt_text preview")

    -- <M-n> jumps cursor to line 6 and applies the predicted edit cleanly.
    assert(nes.jump_and_apply() == true, "jump_and_apply must return true")
    assert(vim.api.nvim_win_get_cursor(0)[1] == 6, "cursor must jump to target line 6")
    assert(vim.api.nvim_buf_get_lines(buf, 5, 6, false)[1] == 'local msg = M.greet("Ana", "Hola ")', "target line replacement mismatch")
    assert(not nes.has_suggestion(buf), "NES suggestion must clear after apply")

    vim.cmd("silent undo")
    assert(vim.api.nvim_buf_get_lines(buf, 5, 6, false)[1] == 'local msg = M.greet("Ana")', "undo must revert NES edit in one step")

    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  pcall(function() srv:kill(9) end)
  if not ok_run then
    error(run_err)
  end
end)

-- 17. Phase 3: Copilot-Chat side-by-side split panel, @mentions, autonomous tool-calling
--     agent loop (SEARCH/REPLACE edit_file + destructive command guard), real-time
--     green/red buffer hunk diffs, and :AgentAccept / :AgentReject.
check("phase3_chat_agent_and_hunk_diffs_e2e", function()
  local chat = require("pi_agent.chat")
  local diff = require("pi_agent.agent.diff")
  local tools = require("pi_agent.agent.tools")
  local mentions = require("pi_agent.agent.mentions")
  local cfg = require("pi_agent.config").current

  local cmds = vim.api.nvim_get_commands({ builtin = false })
  assert(cmds.PiChat and cmds.AgentAccept and cmds.AgentReject, "missing Phase 3 commands (:PiChat / :AgentAccept / :AgentReject)")

  assert(tools.is_destructive("rm -rf ./dist") == true, "rm -rf must be flagged destructive")
  assert(tools.is_destructive("git status") == false, "git status must not be flagged destructive")

  local tmp_file = vim.fn.tempname() .. ".lua"
  vim.fn.writefile({
    "local M = {}",
    "function M.hello(name)",
    "  return 'hi ' .. name",
    "end",
    "return M",
  }, tmp_file)

  local py_server = [[
import http.server, socketserver, json

turn = 0

class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args): pass
    def do_POST(self):
        global turn
        turn += 1
        length = int(self.headers.get("Content-Length", "0"))
        body = json.loads(self.rfile.read(length).decode("utf-8", "replace"))
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        if turn == 1:
            tc = {
                "choices": [{
                    "delta": {
                        "content": "Actualizando saludo...\n",
                        "tool_calls": [{
                            "index": 0,
                            "id": "call_1",
                            "type": "function",
                            "function": {
                                "name": "edit_file",
                                "arguments": json.dumps({
                                    "path": "TARGET_FILE",
                                    "search": "  return 'hi ' .. name",
                                    "replace": "  return 'hola ' .. tostring(name)"
                                })
                            }
                        }]
                    },
                    "finish_reason": "tool_calls"
                }]
            }
            self.wfile.write(("data: " + json.dumps(tc) + "\n\n").encode())
            self.wfile.write(b"data: [DONE]\n\n")
        else:
            msg = {"choices": [{"delta": {"content": "Cambio aplicado en el buffer."}, "finish_reason": "stop"}]}
            self.wfile.write(("data: " + json.dumps(msg) + "\n\n").encode())
            self.wfile.write(b"data: [DONE]\n\n")
        self.wfile.flush()

httpd = socketserver.ThreadingTCPServer(("127.0.0.1", 0), Handler)
httpd.daemon_threads = True
print("PORT=" + str(httpd.server_address[1]), flush=True)
httpd.serve_forever()
]]
  py_server = py_server:gsub("TARGET_FILE", tmp_file)

  local port = nil
  local srv = vim.system({ "python3", "-u", "-c", py_server }, {
    text = true,
    stdout = function(_, data)
      if data and not port then
        local p = data:match("PORT=(%d+)")
        if p then port = tonumber(p) end
      end
    end,
  })
  assert(vim.wait(3000, function() return port ~= nil end, 20), "Phase 3 agent mock server failed to bind")

  local ok_run, run_err = pcall(function()
    cfg.completion.provider = "agent_mock"
    cfg.api.providers.agent_mock = {
      api_type = "openai",
      endpoint = string.format("http://127.0.0.1:%d/v1/chat/completions", port),
      model = "mock-agent",
      api_key = "test-key",
    }

    vim.cmd("edit " .. vim.fn.fnameescape(tmp_file))
    local code_buf = vim.api.nvim_get_current_buf()
    local code_win = vim.api.nvim_get_current_win()

    -- Verify @buffer mention expansion against paired code buffer.
    local resolved_prompt = nil
    mentions.resolve("Revisá @buffer por favor", { source_buf = code_buf }, function(out)
      resolved_prompt = out
    end)
    assert(vim.wait(1000, function() return resolved_prompt ~= nil end, 10), "@buffer mention did not resolve")
    assert(resolved_prompt:find("function M.hello(name)", 1, true), "@buffer expansion missing code content")

    -- Open Copilot-Chat side panel: code window MUST stay visible alongside chat panes!
    chat.open()
    assert(chat.is_open(), "chat side panel must be open")
    assert(vim.api.nvim_win_is_valid(code_win) and vim.api.nvim_win_get_buf(code_win) == code_buf, "code window must stay open beside chat")

    -- Send user prompt into chat -> triggers tool_call edit_file -> live diff hunk on code_buf -> final answer.
    chat.send("Cambiá hi por hola en @buffer")
    local finished = vim.wait(4000, function()
      return not chat.is_busy() and diff.pending_count(code_buf) == 1
    end, 25)
    assert(finished, "agent loop did not complete edit_file hunk")

    assert(vim.api.nvim_buf_get_lines(code_buf, 2, 3, false)[1] == "  return 'hola ' .. tostring(name)", "live buffer should show proposed replacement")
    local dmarks = vim.api.nvim_buf_get_extmarks(code_buf, diff.namespace(), 0, -1, { details = true })
    assert(#dmarks >= 1, "expected green/red diff extmarks on code_buf")

    local transcript = table.concat(chat.transcript_lines(), "\n")
    assert(transcript:find("Cambio aplicado en el buffer.", 1, true), "chat transcript missing final assistant reply")

    -- :AgentReject restores original line cleanly.
    vim.api.nvim_set_current_win(code_win)
    vim.cmd("AgentReject")
    assert(diff.pending_count(code_buf) == 0, "pending hunk should clear on :AgentReject")
    assert(vim.api.nvim_buf_get_lines(code_buf, 2, 3, false)[1] == "  return 'hi ' .. name", ":AgentReject must restore original code")

    -- Apply another hunk and :AgentAccept it.
    local ok_hunk = diff.apply_search_replace(code_buf, "  return 'hi ' .. name", "  return 'buenas ' .. name")
    assert(ok_hunk and diff.pending_count(code_buf) == 1, "manual apply_search_replace failed")
    vim.cmd("AgentAccept")
    assert(diff.pending_count(code_buf) == 0, "pending hunk should clear on :AgentAccept")
    assert(vim.api.nvim_buf_get_lines(code_buf, 2, 3, false)[1] == "  return 'buenas ' .. name", ":AgentAccept must keep new code")

    chat.close()
    assert(not chat.is_open(), "chat.close() must close side panel")
    vim.api.nvim_buf_delete(code_buf, { force = true })
  end)

  pcall(function() srv:kill(9) end)
  vim.fn.delete(tmp_file)
  if not ok_run then
    error(run_err)
  end
end)

-- 18. Phase 4: Unified single-model state (multi-model router removed),
--     project rules auto-discovery (.nvim-ai.md / .cursorrules / AGENTS.md),
--     and stdio JSON-RPC MCP client bridging external tools into agent.tools.
check("phase4_routing_rules_and_mcp_e2e", function()
  local api = require("pi_agent.api")
  local agents = require("pi_agent.agents")
  local providers = require("pi_agent.providers")
  local rules = require("pi_agent.context.rules")
  local mcp = require("pi_agent.mcp")
  local tools = require("pi_agent.agent.tools")
  local cfg = require("pi_agent.config").current

  -- 4A. Multi-model router is removed; unified selection drives active HTTP provider
  assert(api.set_role_model == nil and api.resolve_role_provider == nil, "multi-model router API must be removed")
  assert(providers.select_role_model == nil, "providers.select_role_model must be removed")
  cfg.completion.provider = "auto"
  cfg.api.providers.unified_p = { api_type = "openai", base_url = "http://127.0.0.1:9/v1", model = "default-m", api_key = "k1" }
  agents.set_provider_model("unified_p", "chosen-m")
  local resolved_u = nil
  api.resolve_fim_provider(function(p) resolved_u = p end)
  assert(resolved_u and resolved_u.name == "unified_p" and resolved_u.model == "chosen-m", "unified model selection failed")
  agents.set_provider_model(nil, nil)

  -- 4B. Project rules auto-discovery (.nvim-ai.md / AGENTS.md in .git root)
  local proj_dir = vim.fn.tempname()
  vim.fn.mkdir(proj_dir .. "/.git", "p")
  vim.fn.mkdir(proj_dir .. "/src", "p")
  vim.fn.writefile({ "Always prefer pure functions and early returns." }, proj_dir .. "/.nvim-ai.md")
  local sample_src = proj_dir .. "/src/app.lua"
  vim.fn.writefile({ "return {}" }, sample_src)
  local rbuf = vim.fn.bufadd(sample_src)
  vim.fn.bufload(rbuf)
  local loaded_rules = rules.load(rbuf)
  assert(loaded_rules and loaded_rules:find("pure functions and early returns", 1, true), "project rules failed to load from .git root")
  vim.api.nvim_buf_delete(rbuf, { force = true })
  vim.fn.delete(proj_dir, "rf")

  -- 4C. stdio JSON-RPC MCP client handshake, tools/list, and tools/call integration
  local mcp_py = [[
import sys, json

for raw in sys.stdin:
    raw = raw.strip()
    if not raw or raw.startswith("Content-Length"):
        continue
    msg = json.loads(raw)
    mid = msg.get("id")
    method = msg.get("method", "")
    if method == "initialize":
        resp = {"jsonrpc": "2.0", "id": mid, "result": {"protocolVersion": "2024-11-05", "capabilities": {"tools": {}}, "serverInfo": {"name": "demo", "version": "1.0"}}}
    elif method == "tools/list":
        resp = {"jsonrpc": "2.0", "id": mid, "result": {"tools": [{"name": "echo_upper", "description": "Uppercase text", "inputSchema": {"type": "object", "required": ["text"], "properties": {"text": {"type": "string"}}}}]}}
    elif method == "tools/call":
        txt = msg.get("params", {}).get("arguments", {}).get("text", "")
        resp = {"jsonrpc": "2.0", "id": mid, "result": {"content": [{"type": "text", "text": txt.upper()}]}}
    else:
        if mid is None:
            continue
        resp = {"jsonrpc": "2.0", "id": mid, "result": {}}
    sys.stdout.write(json.dumps(resp) + "\n")
    sys.stdout.flush()
]]

  local connected = false
  mcp.connect("demo", { command = { "python3", "-u", "-c", mcp_py } }, function(ok)
    connected = ok
  end)
  assert(vim.wait(3000, function() return connected end, 20), "MCP stdio handshake/tools/list failed")

  local found_schema = false
  for _, s in ipairs(tools.schemas()) do
    if s["function"] and s["function"].name == "mcp__demo__echo_upper" then
      found_schema = true
    end
  end
  assert(found_schema, "MCP tool schema not bridged into agent.tools.schemas()")

  local tool_output = nil
  tools.execute({
    name = "mcp__demo__echo_upper",
    arguments = { text = "hola mcp" },
  }, {}, function(res)
    tool_output = res
  end)
  assert(vim.wait(2000, function() return tool_output ~= nil end, 20), "MCP tools/call timed out")
  assert(tool_output == "HOLA MCP", "unexpected MCP tool result: " .. tostring(tool_output))

  mcp.stop_all()
end)

-- 19. T5: Unified "At the Cursor" (virtual answer below line without modifying buffer +
--     unsaved buffer code insertion reversible with single `u`), plus `pi-(<modelo>)`
--     side chat with `/model`, `/thinking` (`/thiking`), `/session` and `/` popup autocomplete.
check("t5_at_cursor_and_pi_model_chat_e2e", function()
  local inline_edit = require("pi_agent.inline_edit")
  local chat = require("pi_agent.chat")
  local agents = require("pi_agent.agents")
  local cfg = require("pi_agent.config").current

  local py_server = [[
import http.server, socketserver, json

class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args): pass
    def do_POST(self):
        length = int(self.headers.get("Content-Length", "0"))
        body = self.rfile.read(length).decode("utf-8", "replace")
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        if "PREGUNTA_CURSOR" in body:
            chunks = ["<<ANSWER>>\\n", "Multiplica x por 2\\ny guarda el resultado."]
        else:
            chunks = ["<<INSERT>>\\n", "print(y)"]
        for c in chunks:
            pkt = 'data: {"choices":[{"delta":{"content":"' + c + '"}}]}\n\n'
            self.wfile.write(pkt.encode())
            self.wfile.flush()
        self.wfile.write(b"data: [DONE]\n\n")
        self.wfile.flush()

httpd = socketserver.ThreadingTCPServer(("127.0.0.1", 0), Handler)
httpd.daemon_threads = True
print("PORT=" + str(httpd.server_address[1]), flush=True)
httpd.serve_forever()
]]

  local port = nil
  local srv = vim.system({ "python3", "-u", "-c", py_server }, {
    text = true,
    stdout = function(_, data)
      if data and not port then
        local p = data:match("PORT=(%d+)")
        if p then port = tonumber(p) end
      end
    end,
  })
  assert(vim.wait(3000, function() return port ~= nil end, 20), "T5 mock server failed to bind")

  local ok_run, run_err = pcall(function()
    cfg.completion.provider = "t5_mock"
    cfg.api.providers.t5_mock = {
      api_type = "openai",
      endpoint = string.format("http://127.0.0.1:%d/v1/chat/completions", port),
      model = "mock-cursor",
      api_key = "test-key",
    }

    -- A. At-the-Cursor QUESTION: renders virt_lines below cursor line WITHOUT modifying buffer!
    local buf = vim.api.nvim_create_buf(true, false)
    local tmp_path = vim.fn.tempname() .. "_cursor.lua"
    local orig = { "local x = 10", "local y = x * 2", "return y" }
    vim.fn.writefile(orig, tmp_path)
    vim.cmd("edit " .. vim.fn.fnameescape(tmp_path))
    buf = vim.api.nvim_get_current_buf()
    vim.bo[buf].filetype = "lua"
    vim.api.nvim_win_set_cursor(0, { 2, 0 })

    inline_edit.prompt({ args = "PREGUNTA_CURSOR: ¿qué hace esta línea?" })
    local ans_done = vim.wait(3000, function()
      return not inline_edit.is_streaming() and inline_edit.has_virtual_answer(buf)
    end, 20)
    assert(ans_done, "At-the-Cursor virtual answer did not render")
    assert(vim.bo[buf].modified == false, "asking a question at cursor MUST NOT mark buffer modified")
    assert(vim.deep_equal(vim.api.nvim_buf_get_lines(buf, 0, -1, false), orig), "asking a question MUST NOT change buffer lines")

    local ans_marks = vim.api.nvim_buf_get_extmarks(buf, inline_edit.namespace(), 0, -1, { details = true })
    assert(#ans_marks == 1 and ans_marks[1][2] == 1 and ans_marks[1][4].virt_lines ~= nil, "expected virt_lines below line 2")
    inline_edit.clear_highlights(buf)
    assert(not inline_edit.has_virtual_answer(buf), "clear_highlights must dismiss virtual answer")

    -- B. At-the-Cursor CODE INSERTION: writes new code into buffer unsaved, reversible with 1 `u`!
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    inline_edit.prompt({ args = "Agregá un print de y debajo" })
    local ins_done = vim.wait(3000, function()
      return not inline_edit.is_streaming() and vim.api.nvim_buf_line_count(buf) == 4
    end, 20)
    assert(ins_done, "At-the-Cursor <<INSERT>> did not insert line into buffer")
    assert(vim.bo[buf].modified == true, "suggested changes must stay unsaved in buffer for review")
    assert(vim.deep_equal(vim.fn.readfile(tmp_path), orig), "disk file must remain untouched (unsaved)")
    local after_ins = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    assert(after_ins[2] == "local y = x * 2" and after_ins[3] == "print(y)", "expected print(y) inserted below line 2 without overwriting line 2")

    vim.cmd("silent undo")
    assert(vim.deep_equal(vim.api.nvim_buf_get_lines(buf, 0, -1, false), orig), "single `u` must revert At-the-Cursor insertion")

    -- C. Side Chat `pi-(<modelo>)` + `/` autocomplete + `/thinking` (`/thiking`), `/model`, `/session`
    agents.set_provider_model("google", "gemini-2.5-flash")
    chat.reset()
    chat.open({ focus = false })
    assert(chat.title() == "pi-(gemini-2.5-flash)", "expected chat title 'pi-(gemini-2.5-flash)', got " .. tostring(chat.title()))
    assert(table.concat(chat.transcript_lines(), "\n"):find("pi-(gemini-2.5-flash)", 1, true), "transcript header must show pi-(modelo)")

    -- Slash autocomplete matching (including `/thiking` typo alias) and floating popup
    local all_slash = chat.slash_matches("/")
    assert(#all_slash >= 3, "expected at least /model, /thinking, /session in '/' autocomplete")
    local thik_match = chat.slash_matches("/thik")
    assert(#thik_match == 1 and thik_match[1].cmd == "/thinking", "'/thik' must autocomplete to /thinking")

    local ibuf = chat.input_buf()
    vim.api.nvim_set_current_win(chat.input_win())
    vim.api.nvim_buf_set_lines(ibuf, 0, -1, false, { "/" })
    vim.api.nvim_win_set_cursor(chat.input_win(), { 1, 1 })
    chat.update_slash_popup()
    assert(chat.is_slash_popup_open() == true, "typing '/' in chat composer must open floating autocomplete menu")
    chat.close_slash_popup()
    assert(chat.is_slash_popup_open() == false, "close_slash_popup failed")

    -- Execute `/thiking high` & `/model nvidia/kimi-k3.1-pro`
    chat.send("/thiking high")
    assert(agents.selection().thinking == "high", "'/thiking high' must update active thinking level")

    chat.send("/model nvidia/kimi-k3.1-pro")
    assert(agents.selection().provider == "nvidia" and agents.selection().model == "kimi-k3.1-pro", "'/model' must update active model")
    assert(chat.title() == "pi-(kimi-k3.1-pro)", "chat title must dynamically update to 'pi-(kimi-k3.1-pro)'")

    -- `/session` save & switch round-trip
    local first_sid = chat.save_current_session("Sesión prueba")
    assert(type(first_sid) == "string" and first_sid ~= "", "save_current_session must return session id")
    chat.send("/session new")
    assert(chat.current_session_id() ~= first_sid, "'/session new' must start a fresh session")
    assert(chat.load_session(first_sid) == true, "load_session must restore saved session")
    assert(chat.current_session_id() == first_sid, "restored session id mismatch")

    chat.close()
    vim.api.nvim_buf_delete(buf, { force = true })
    vim.fn.delete(tmp_path)
  end)

  pcall(function() srv:kill(9) end)
  if not ok_run then
    error(run_err)
  end
end)

-- 20. T6: E21 read-only guards, NotifyBackground fallback, Quick-Menu Keyboard Cheatsheet,
--     and 10-language OS-auto-detected i18n (`zh`, `en`, `pt`, `es`, `ja`, `ko`, `fr`, `de`, `it`, `ru`).
check("t6_e21_guard_cheatsheet_and_i18n_e2e", function()
  local i18n = require("pi_agent.i18n")
  local commands = require("pi_agent.commands")

  -- A. System language auto-detection & 10 major languages
  local langs = i18n.languages()
  local by_code = {}
  for _, l in ipairs(langs) do
    by_code[l.code] = l
  end
  for _, required_code in ipairs({ "zh", "en", "pt", "es", "ja", "ko", "fr", "de", "it", "ru" }) do
    assert(by_code[required_code], "missing i18n language: " .. required_code)
  end

  assert(i18n.detect_system_lang("zh_CN.UTF-8") == "zh", "zh_CN detection failed")
  assert(i18n.detect_system_lang("pt_BR.UTF-8") == "pt", "pt_BR detection failed")
  assert(i18n.detect_system_lang("es_AR.UTF-8") == "es", "es_AR detection failed")
  assert(i18n.detect_system_lang("en_US.UTF-8") == "en", "en_US detection failed")
  assert(i18n.detect_system_lang("ja_JP.UTF-8") == "ja", "ja_JP detection failed")
  assert(i18n.detect_system_lang("ko_KR.UTF-8") == "ko", "ko_KR detection failed")
  assert(i18n.detect_system_lang("fr_FR.UTF-8") == "fr", "fr_FR detection failed")
  assert(i18n.detect_system_lang("de_DE.UTF-8") == "de", "de_DE detection failed")

  i18n.set_lang("zh")
  assert(i18n.current() == "zh", "failed switching lang to zh")
  local zh_cheat = i18n.t("menu_cheatsheet")
  i18n.set_lang("pt")
  local pt_cheat = i18n.t("menu_cheatsheet")
  i18n.set_lang("en")
  local en_cheat = i18n.t("menu_cheatsheet")
  i18n.set_lang("es")
  local es_cheat = i18n.t("menu_cheatsheet")
  assert(zh_cheat ~= en_cheat and pt_cheat ~= en_cheat and es_cheat ~= en_cheat, "translations must differ across zh/pt/en/es")

  -- B. Quick Menu contains Keyboard Cheatsheet & Language Switcher + :Pi keys / :Pi lang completions
  local completions = vim.fn.getcompletion("Pi ", "cmdline")
  local cset = {}
  for _, c in ipairs(completions) do cset[c] = true end
  assert(cset.keys and cset.lang, "missing :Pi keys or :Pi lang completion")

  local menu_items = commands.menu_items()
  local has_cheat, has_lang = false, false
  for _, it in ipairs(menu_items) do
    if it.id == "cheatsheet" then has_cheat = true end
    if it.id == "lang" then has_lang = true end
  end
  assert(has_cheat and has_lang, "Quick Menu must include both Keyboard Cheatsheet and Language options")

  local rows = commands.cheatsheet_rows()
  assert(type(rows) == "table" and #rows >= 8, "cheatsheet_rows must list all core plugin keybindings")

  -- C. NotifyBackground safety fallback & E21 protection on chat transcript
  local nb = vim.api.nvim_get_hl(0, { name = "NotifyBackground", link = false })
  assert(nb and nb.bg ~= nil, "NotifyBackground must have a non-nil RGB background to prevent nvim-notify warnings")

  local chat = require("pi_agent.chat")
  chat.open({ focus = false })
  vim.v.errmsg = ""
  vim.api.nvim_set_current_win(chat.transcript_win())
  vim.api.nvim_feedkeys("xdpu.", "mx", false)
  assert(vim.v.errmsg == "", "mutating keys on read-only chat transcript raised error: " .. tostring(vim.v.errmsg))
  vim.api.nvim_feedkeys("i", "mx", false)
  assert(vim.v.errmsg == "", "insert key on read-only chat transcript raised error: " .. tostring(vim.v.errmsg))
  assert(vim.api.nvim_get_current_win() == chat.input_win(), "pressing 'i' on transcript must redirect focus to editable composer")
  chat.close()
end)

-- 21. Phase 2 UX: All Normal & Visual keymaps carry descriptive `desc`, rich Visual sub-shortcuts
--     preserve selection range, and optional which-key integration registers "Pi Agent" in n & v.
check("phase2_visual_keymaps_and_which_key", function()
  local keys = require("pi_agent.keys")
  local cmds = vim.api.nvim_get_commands({ builtin = false })
  assert(cmds.PiAbort, "missing :PiAbort command")

  local x_maps = {}
  for _, m in ipairs(vim.api.nvim_get_keymap("x")) do
    x_maps[m.lhs] = m.desc or ""
  end
  for _, lhs in ipairs({ " a ", " aa", " ae", " af", " aC", " av", " ax", " a?" }) do
    assert(x_maps[lhs] and x_maps[lhs] ~= "", "missing visual keymap or desc for '" .. lhs .. "'")
  end

  local n_maps = {}
  for _, m in ipairs(vim.api.nvim_get_keymap("n")) do
    n_maps[m.lhs] = m.desc or ""
  end
  assert(n_maps[" ax"] and n_maps[" ax"] ~= "", "missing normal abort keymap ' ax'")

  -- Verify optional which-key v3 `add` integration registers group in both Normal and Visual modes.
  local recorded_specs = nil
  local prev_wk = package.loaded["which-key"]
  package.loaded["which-key"] = {
    add = function(spec)
      recorded_specs = spec
    end,
  }
  keys.setup()
  package.loaded["which-key"] = prev_wk
  assert(type(recorded_specs) == "table" and #recorded_specs >= 1, "which-key.add was not called with group spec")
  local found_n, found_v = false, false
  for _, entry in ipairs(recorded_specs) do
    if entry.group and entry.group:find("Pi", 1, true) then
      local modes = type(entry.mode) == "table" and entry.mode or { entry.mode or "n" }
      for _, md in ipairs(modes) do
        if md == "n" then found_n = true end
        if md == "v" or md == "x" then found_v = true end
      end
    end
  end
  assert(found_n and found_v, "which-key group 'Pi Agent' must be registered for both Normal and Visual modes")
end)

-- 22. Phase 3 UX: Animated cursor/selection loading spinner (`lua/pi_agent/ui/spinner.lua`)
--     with `pi_agent_spinner` extmarks, 80-100ms frame rotation, and strict cleanup on stop & buffer wipe.
check("phase3_cursor_spinner_lifecycle", function()
  local spinner = require("pi_agent.ui.spinner")
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "line 1", "line 2", "line 3" })

  spinner.start(buf, 3, { interval_ms = 80, text = "Pensando..." })
  assert(spinner.is_active() == true, "spinner should be active after start()")

  local marks1 = vim.api.nvim_buf_get_extmarks(buf, spinner.namespace(), 0, -1, { details = true })
  assert(#marks1 == 1 and marks1[1][2] == 2, "spinner extmark must sit on 0-indexed row 2 (line 3)")
  local vt1 = marks1[1][4].virt_text[1][1]
  assert(vt1:find("Pensando...", 1, true), "spinner virt_text missing label: " .. tostring(vt1))

  local rotated = vim.wait(350, function()
    local m = vim.api.nvim_buf_get_extmarks(buf, spinner.namespace(), 0, -1, { details = true })
    return #m == 1 and m[1][4].virt_text[1][1] ~= vt1
  end, 25)
  assert(rotated, "spinner frame did not rotate within 350ms")

  spinner.stop()
  assert(spinner.is_active() == false, "spinner should be inactive after stop()")
  local marks_cleared = vim.api.nvim_buf_get_extmarks(buf, spinner.namespace(), 0, -1, {})
  assert(#marks_cleared == 0, "spinner extmark namespace must be completely cleared on stop()")

  -- Buffer wipeout must automatically stop timer without leaking handles.
  spinner.start(buf, 2, { interval_ms = 80 })
  assert(spinner.is_active() == true, "spinner failed second start")
  vim.api.nvim_buf_delete(buf, { force = true })
  assert(spinner.is_active() == false, "spinner must auto-stop when target buffer is closed/wiped")
end)

-- 23. Phase 4 UX: Progressive UTF-8 typewriter (`lua/pi_agent/ui/typewriter.lua`) with
--     `nvim_buf_set_text`, active-line highlight, buffer-switch safety, `<Esc>` instant flush,
--     `:PiAbort` clean cancellation, and single-step native `u` undo.
check("phase4_typewriter_streaming_flush_and_abort", function()
  local typewriter = require("pi_agent.ui.typewriter")
  local cfg = require("pi_agent.config").current
  local orig_speed = cfg.animation.speed
  local orig_tick = cfg.animation.tick_ms

  local buf = vim.api.nvim_create_buf(true, false)
  local other_buf = vim.api.nvim_create_buf(true, false)
  local orig_lines = { "-- top", "local old = 1", "-- bottom" }
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, orig_lines)
  vim.api.nvim_set_current_buf(buf)
  local win = vim.api.nvim_get_current_win()

  cfg.animation.tick_ms = 10
  cfg.animation.speed = 2

  local completed = false
  local sess = typewriter.start({
    bufnr = buf,
    winid = win,
    start_row0 = 1,
    end_row0 = 2,
    on_complete = function()
      completed = true
    end,
  })
  sess:push("local msg = 'áéíóú'\n")
  sess:push("return msg")
  sess:finish()

  assert(typewriter.is_active() == true, "typewriter should be actively animating queued chars")
  -- Switch current window to `other_buf` mid-animation to prove zero buffer-switch errors!
  vim.api.nvim_win_set_buf(win, other_buf)
  local ok_done = vim.wait(1500, function()
    return completed and not typewriter.is_active()
  end, 15)
  vim.api.nvim_win_set_buf(win, buf)
  assert(ok_done, "typewriter did not finish progressive typing after buffer switch")

  local typed_lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  assert(typed_lines[1] == "-- top", "top line corrupted")
  assert(typed_lines[2] == "local msg = 'áéíóú'", "UTF-8 line 2 mismatch: " .. tostring(typed_lines[2]))
  assert(typed_lines[3] == "return msg", "line 3 mismatch: " .. tostring(typed_lines[3]))
  assert(typed_lines[4] == "-- bottom", "bottom line corrupted")

  local tw_marks = vim.api.nvim_buf_get_extmarks(buf, typewriter.namespace(), 0, -1, {})
  assert(#tw_marks == 0, "typewriter active-line highlight must be cleared on completion")

  -- Single `u` undo must revert the entire multi-tick typewriter insertion atomically!
  vim.cmd("silent undo")
  assert(vim.deep_equal(vim.api.nvim_buf_get_lines(buf, 0, -1, false), orig_lines), "single undo failed after typewriter")

  -- Instant `<Esc>` flush test: long string dumped immediately without waiting for ticks.
  cfg.animation.tick_ms = 25
  cfg.animation.speed = 1
  local long_code = "local fast_flush = '" .. string.rep("abcdefghij", 8) .. "'"
  local s2 = typewriter.start({ bufnr = buf, winid = win, start_row0 = 1, end_row0 = 2 })
  s2:push(long_code)
  s2:finish()
  assert(typewriter.is_active() == true, "s2 should be active before flush")
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "mx", false)
  assert(typewriter.is_active() == false, "<Esc> must immediately flush & finish active typewriter")
  assert(vim.api.nvim_buf_get_lines(buf, 1, 2, false)[1] == long_code, "<Esc> flush did not dump full remaining queue")

  -- `:PiAbort` cancellation test mid-animation: stops cleanly without corrupting buffer.
  local s3 = typewriter.start({ bufnr = buf, winid = win, start_row0 = 1, end_row0 = 2 })
  s3:push(string.rep("x = x + 1\n", 20))
  assert(typewriter.is_active() == true, "s3 should be active before :PiAbort")
  vim.cmd("PiAbort")
  assert(typewriter.is_active() == false, ":PiAbort must immediately stop active typewriter")
  assert(#vim.api.nvim_buf_get_extmarks(buf, typewriter.namespace(), 0, -1, {}) == 0, ":PiAbort must clear typewriter extmarks")

  cfg.animation.speed = orig_speed
  cfg.animation.tick_ms = orig_tick
  vim.api.nvim_buf_delete(buf, { force = true })
  vim.api.nvim_buf_delete(other_buf, { force = true })
end)

-- 24. Phase 5 UX: Standalone `lua/pi_agent/completion/ghost_text.lua` configurable via `opts.ghost_text`,
--     `PiGhostText` dim italic highlight, `TextChangedI` debounce, inline + multiline extmarks,
--     `expr = true` `<Tab>` smart accept/fallback, and immediate cleanup on `CursorMovedI`/`InsertLeave`/`BufLeave`.
check("phase5_standalone_ghost_text_module", function()
  local ghost_text = require("pi_agent.completion.ghost_text")
  local ghost = require("pi_agent.ui.ghost")
  local cfg = require("pi_agent.config").current

  assert(type(cfg.ghost_text) == "table" and cfg.ghost_text.enabled == true, "opts.ghost_text.enabled default must be true")
  assert(type(cfg.ghost_text.debounce_ms) == "number", "opts.ghost_text.debounce_ms must be numeric")
  assert(cfg.ghost_text.keymap_accept == "<Tab>", "opts.ghost_text.keymap_accept default must be '<Tab>'")

  local hl = vim.api.nvim_get_hl(0, { name = "PiGhostText", link = false })
  assert(hl and (hl.italic == true or hl.fg ~= nil), "PiGhostText highlight group must be defined")

  local buf = vim.api.nvim_create_buf(true, false)
  vim.bo[buf].filetype = "lua"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "local function greet()", "end" })
  vim.api.nvim_set_current_buf(buf)
  vim.api.nvim_win_set_cursor(0, { 1, 22 })

  -- Smart <Tab> expression: when no ghost text is active, returns literal <Tab> without breaking indentation.
  ghost.clear(buf)
  local tab_map = vim.fn.maparg("<Tab>", "i", false, true)
  assert(type(tab_map) == "table" and tab_map.expr == 1 and type(tab_map.callback) == "function", "<Tab> must be an expr=true Insert mapping")
  local fallback_key = tab_map.callback()
  assert(fallback_key == vim.api.nvim_replace_termcodes("<Tab>", true, true, true), "when no ghost text is visible, <Tab> expr must return literal <Tab>")

  -- Render inline + multiline suggestion with PiGhostText and verify <Tab> expr accepts & returns "".
  ghost.render(buf, 1, 22, "\n  return 'hola'")
  assert(ghost.has_suggestion(buf) == true, "ghost suggestion should be active")
  local gmarks = vim.api.nvim_buf_get_extmarks(buf, ghost.namespace(), 0, -1, { details = true })
  assert(#gmarks == 1 and gmarks[1][4].virt_lines ~= nil, "expected virt_lines extmark for multiline ghost text")
  local accepted_ret = tab_map.callback()
  assert(accepted_ret == "", "when ghost text is active, <Tab> expr must return ''")
  vim.wait(100, function() return not ghost.has_suggestion(buf) end, 10)
  local after_accept = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  assert(after_accept[2] == "  return 'hola'", "<Tab> expr failed to insert ghost text into buffer")

  -- Immediate cleanup on InsertLeave and BufLeave.
  ghost.render(buf, 2, 16, " -- comment")
  assert(ghost.has_suggestion(buf) == true, "ghost should be active before InsertLeave")
  vim.api.nvim_exec_autocmds("InsertLeave", { buffer = buf })
  assert(ghost.has_suggestion(buf) == false, "InsertLeave must clear ghost text immediately")

  ghost.render(buf, 2, 16, " -- comment2")
  vim.api.nvim_exec_autocmds("BufLeave", { buffer = buf })
  assert(ghost.has_suggestion(buf) == false, "BufLeave must clear ghost text immediately")

  assert(type(ghost_text.trigger) == "function" and type(ghost_text.accept) == "function", "ghost_text module API incomplete")
  vim.api.nvim_buf_delete(buf, { force = true })
end)

vim.fn.delete(tmp_chat_sessions)
vim.fn.delete(tmp_state)
if #failures > 0 then
  io.stderr:write("SMOKE FAIL\n  - " .. table.concat(failures, "\n  - ") .. "\n")
  vim.cmd("cquit 1")
else
  print("SMOKE OK")
  vim.cmd("qa!")
end
