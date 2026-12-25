-- Copilot-Chat style side-by-side split panel (`:PiChat` / `:Pi chat` / `<leader>aC`).
-- Keeps the user's code buffer open on the left while streaming multi-turn conversation
-- and live green/red `SEARCH/REPLACE` hunk diffs on the paired code buffer.
local config = require("pi_agent.config")
local context = require("pi_agent.context")
local icons = require("pi_agent.icons")
local theme = require("pi_agent.theme")
local mentions = require("pi_agent.agent.mentions")
local loop = require("pi_agent.agent.loop")
local ui = require("pi_agent.ui")

local M = {}

local state = {
  tbuf = nil,       -- transcript markdown buffer
  twin = nil,       -- transcript top-right window
  ibuf = nil,       -- prompt composer bottom-right buffer
  iwin = nil,       -- prompt composer window
  code_win = nil,   -- paired code window on the left
  code_buf = nil,   -- paired code buffer
  pending_sel = nil,
  history = {},     -- multi-turn LLM message history
  active_job = nil,
}

local function has_ui()
  return #vim.api.nvim_list_uis() > 0
end

local function is_normal_code_buf(bufnr)
  return bufnr
    and vim.api.nvim_buf_is_valid(bufnr)
    and vim.bo[bufnr].buftype == ""
    and bufnr ~= state.tbuf
    and bufnr ~= state.ibuf
end

local function capture_paired_code_window()
  local cur_win = vim.api.nvim_get_current_win()
  local cur_buf = vim.api.nvim_get_current_buf()
  if is_normal_code_buf(cur_buf) then
    state.code_win = cur_win
    state.code_buf = cur_buf
    return
  end
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local b = vim.api.nvim_win_get_buf(w)
    if is_normal_code_buf(b) then
      state.code_win = w
      state.code_buf = b
      return
    end
  end
end

function M.is_open()
  return (state.twin ~= nil and vim.api.nvim_win_is_valid(state.twin))
    or (state.iwin ~= nil and vim.api.nvim_win_is_valid(state.iwin))
end

function M.is_busy()
  return state.active_job ~= nil
end

function M.transcript_lines()
  if not (state.tbuf and vim.api.nvim_buf_is_valid(state.tbuf)) then
    return {}
  end
  return vim.api.nvim_buf_get_lines(state.tbuf, 0, -1, false)
end

local function update_winbars()
  local fname = (state.code_buf and vim.api.nvim_buf_is_valid(state.code_buf))
      and (context.relpath(state.code_buf) or context.filename(state.code_buf))
    or "workspace"
  local status_tag = M.is_busy() and " · pensando..." or ""

  if state.twin and vim.api.nvim_win_is_valid(state.twin) then
    vim.wo[state.twin].winbar = string.format(
      " %%#PiAgentFloatTitle# %sChat · %s%s %%#PiAgentMuted#  (:AgentAccept / :AgentReject en código)",
      icons.prefix("ask"),
      fname:gsub("%%", "%%%%"),
      status_tag
    )
  end
  if state.iwin and vim.api.nvim_win_is_valid(state.iwin) then
    local sel_tag = state.pending_sel
        and string.format(" [%s L%d-%d adjunto]", state.pending_sel.filename, state.pending_sel.start_line, state.pending_sel.end_line)
      or ""
    vim.wo[state.iwin].winbar = string.format(
      " %%#PiAgentMuted# %sMensaje%s · @buffer @selection @diagnostics @diff @file: · ⏎ enviar · C-j línea",
      icons.prefix("edit"),
      sel_tag:gsub("%%", "%%%%")
    )
  end
end

local function scroll_transcript_bottom()
  if not (state.twin and vim.api.nvim_win_is_valid(state.twin) and state.tbuf and vim.api.nvim_buf_is_valid(state.tbuf)) then
    return
  end
  local count = vim.api.nvim_buf_line_count(state.tbuf)
  pcall(vim.api.nvim_win_set_cursor, state.twin, { count, 0 })
end

local function append_transcript_lines(new_lines)
  if not (state.tbuf and vim.api.nvim_buf_is_valid(state.tbuf)) then
    return
  end
  vim.bo[state.tbuf].modifiable = true
  local cur = vim.api.nvim_buf_get_lines(state.tbuf, 0, -1, false)
  if #cur == 1 and cur[1] == "" then
    vim.api.nvim_buf_set_lines(state.tbuf, 0, -1, false, new_lines)
  else
    vim.api.nvim_buf_set_lines(state.tbuf, #cur, #cur, false, new_lines)
  end
  vim.bo[state.tbuf].modifiable = false
  scroll_transcript_bottom()
end

local function append_transcript_delta(delta)
  if not (state.tbuf and vim.api.nvim_buf_is_valid(state.tbuf)) or not delta or delta == "" then
    return
  end
  vim.bo[state.tbuf].modifiable = true
  local total = vim.api.nvim_buf_line_count(state.tbuf)
  local last_line = vim.api.nvim_buf_get_lines(state.tbuf, total - 1, total, false)[1] or ""
  local chunks = vim.split(delta:gsub("\r\n", "\n"), "\n", { plain = true })
  chunks[1] = last_line .. chunks[1]
  vim.api.nvim_buf_set_lines(state.tbuf, total - 1, total, false, chunks)
  vim.bo[state.tbuf].modifiable = false
  scroll_transcript_bottom()
end

local function ensure_buffers()
  if not (state.tbuf and vim.api.nvim_buf_is_valid(state.tbuf)) then
    state.tbuf = vim.api.nvim_create_buf(false, true)
    vim.bo[state.tbuf].buftype = "nofile"
    vim.bo[state.tbuf].bufhidden = "hide"
    vim.bo[state.tbuf].swapfile = false
    vim.bo[state.tbuf].filetype = "markdown"
    vim.bo[state.tbuf].modifiable = false
    append_transcript_lines({
      "# " .. icons.prefix("agent") .. "Copilot Chat",
      "",
      "_Conversá o pedí cambios directos en tu código de al lado. Menciones: `@buffer`, `@selection`, `@diagnostics`, `@diff`, `@file:ruta`._",
      "",
    })
  end

  if not (state.ibuf and vim.api.nvim_buf_is_valid(state.ibuf)) then
    state.ibuf = vim.api.nvim_create_buf(false, true)
    vim.bo[state.ibuf].buftype = "nofile"
    vim.bo[state.ibuf].bufhidden = "hide"
    vim.bo[state.ibuf].swapfile = false
    vim.bo[state.ibuf].filetype = "markdown"

    -- Simple `@` mention omnifunc (`<C-x><C-o>`).
    _G._pi_agent_chat_omnifunc = function(findstart, base)
      if findstart == 1 then
        local line = vim.api.nvim_get_current_line()
        local col = vim.api.nvim_win_get_cursor(0)[2]
        local s = line:sub(1, col):match("()@[%w_:%./%-]*$")
        return s and (s - 1) or -3
      end
      local out = {}
      for _, tok in ipairs(mentions.tokens) do
        if tok:find(base, 1, true) == 1 then
          table.insert(out, tok)
        end
      end
      return out
    end
    vim.bo[state.ibuf].omnifunc = "v:lua._pi_agent_chat_omnifunc"
  end
end

local function style_side_win(win, wrap)
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].signcolumn = "no"
  vim.wo[win].foldcolumn = "0"
  vim.wo[win].spell = false
  vim.wo[win].wrap = wrap
  vim.wo[win].linebreak = wrap
  local whl = theme.get_winhighlight()
  if whl ~= "" then
    vim.wo[win].winhighlight = whl
  end
end

function M.stop()
  if state.active_job then
    local j = state.active_job
    state.active_job = nil
    pcall(j.cancel)
    append_transcript_lines({ "", "_[generación cancelada]_", "" })
    update_winbars()
  end
end

function M.reset()
  M.stop()
  state.history = {}
  state.pending_sel = nil
  if state.tbuf and vim.api.nvim_buf_is_valid(state.tbuf) then
    vim.bo[state.tbuf].modifiable = true
    vim.api.nvim_buf_set_lines(state.tbuf, 0, -1, false, {})
    vim.bo[state.tbuf].modifiable = false
    append_transcript_lines({
      "# " .. icons.prefix("agent") .. "Copilot Chat",
      "",
      "_Conversación reiniciada._",
      "",
    })
  end
  update_winbars()
end

--- Send a message in the side-by-side chat and run the autonomous agent/chat stream.
--- @param raw_text string|nil reads composer buffer when omitted
function M.send(raw_text)
  ensure_buffers()
  if not raw_text and state.ibuf and vim.api.nvim_buf_is_valid(state.ibuf) then
    local lines = vim.api.nvim_buf_get_lines(state.ibuf, 0, -1, false)
    raw_text = vim.trim(table.concat(lines, "\n"))
    vim.api.nvim_buf_set_lines(state.ibuf, 0, -1, false, { "" })
  end
  local text = vim.trim(raw_text or "")
  if text == "" then
    return
  end

  if M.is_busy() then
    M.stop()
  end

  if not (state.code_buf and vim.api.nvim_buf_is_valid(state.code_buf)) then
    capture_paired_code_window()
  end

  local attached_sel = state.pending_sel
  state.pending_sel = nil

  append_transcript_lines({
    "---",
    "### Vos",
    text,
    "",
    "### " .. icons.prefix("agent") .. "Agente",
    "",
  })

  mentions.resolve(text, {
    source_buf = state.code_buf,
    selection = attached_sel,
  }, function(expanded_prompt)
    table.insert(state.history, { role = "user", content = expanded_prompt })
    local ccfg = config.current.chat or {}

    state.active_job = loop.run(state.history, {
      source_buf = state.code_buf,
      code_win = state.code_win,
      enable_tools = (ccfg.enable_tools ~= false),
    }, {
      on_delta = function(delta)
        vim.schedule(function()
          append_transcript_delta(delta)
        end)
      end,
      on_tool = function(tool_name, status)
        vim.schedule(function()
          if status == "running" then
            append_transcript_lines({
              string.format("> %s`%s`...", icons.prefix("default"), tool_name),
              "",
            })
          end
        end)
      end,
      on_done = function()
        state.active_job = nil
        append_transcript_lines({ "" })
        update_winbars()
      end,
      on_error = function(err)
        state.active_job = nil
        append_transcript_lines({ "", "> Error: " .. tostring(err), "" })
        update_winbars()
      end,
    })
    update_winbars()
  end)
end

local function bind_chat_buffers()
  local t_opts = { buffer = state.tbuf, nowait = true, silent = true }
  vim.keymap.set("n", "q", function() M.close() end, t_opts)
  vim.keymap.set("n", "<C-c>", function() M.stop() end, t_opts)
  vim.keymap.set("n", "C", function() M.reset() end, t_opts)
  vim.keymap.set("n", "i", function()
    if state.iwin and vim.api.nvim_win_is_valid(state.iwin) then
      vim.api.nvim_set_current_win(state.iwin)
      if has_ui() then
        vim.cmd("startinsert")
      end
    end
  end, t_opts)

  local i_opts = { buffer = state.ibuf, nowait = true, silent = true }
  vim.keymap.set({ "n", "i" }, "<CR>", function()
    if has_ui() then
      vim.cmd("stopinsert")
    end
    M.send()
  end, i_opts)
  vim.keymap.set("i", "<C-j>", "<CR>", { buffer = state.ibuf, nowait = true })
  vim.keymap.set({ "n", "i" }, "<C-s>", function()
    M.send()
  end, i_opts)
  vim.keymap.set({ "n", "i" }, "<C-c>", function()
    M.stop()
  end, i_opts)
  vim.keymap.set("n", "q", function()
    M.close()
  end, i_opts)
end

--- Open (or focus) the side-by-side Copilot Chat split on the right side of the code.
--- @param opts table|nil { selection?: table|nil, focus?: boolean }
function M.open(opts)
  opts = opts or {}
  capture_paired_code_window()
  if opts.selection then
    state.pending_sel = opts.selection
  end

  theme.apply()
  ensure_buffers()
  bind_chat_buffers()

  if M.is_open() then
    update_winbars()
    if opts.focus ~= false and state.iwin and vim.api.nvim_win_is_valid(state.iwin) then
      vim.api.nvim_set_current_win(state.iwin)
      if has_ui() then
        vim.cmd("startinsert")
      end
    end
    return
  end

  local ccfg = config.current.chat or {}
  local ratio = ccfg.width or 0.42
  local cols = math.max(36, math.floor(vim.o.columns * ratio))
  local input_h = ccfg.input_height or 4

  vim.cmd("botright vertical " .. cols .. "split")
  state.twin = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(state.twin, state.tbuf)
  vim.wo[state.twin].winfixwidth = true
  style_side_win(state.twin, true)

  vim.cmd("belowright " .. input_h .. "split")
  state.iwin = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(state.iwin, state.ibuf)
  vim.wo[state.iwin].winfixheight = true
  vim.wo[state.iwin].winfixwidth = true
  style_side_win(state.iwin, true)

  update_winbars()
  scroll_transcript_bottom()

  if opts.focus ~= false and has_ui() then
    vim.cmd("startinsert")
  end
end

function M.close()
  if state.iwin and vim.api.nvim_win_is_valid(state.iwin) and #vim.api.nvim_tabpage_list_wins(0) > 1 then
    pcall(vim.api.nvim_win_close, state.iwin, true)
  end
  state.iwin = nil
  if state.twin and vim.api.nvim_win_is_valid(state.twin) and #vim.api.nvim_tabpage_list_wins(0) > 1 then
    pcall(vim.api.nvim_win_close, state.twin, true)
  end
  state.twin = nil
  if state.code_win and vim.api.nvim_win_is_valid(state.code_win) then
    pcall(vim.api.nvim_set_current_win, state.code_win)
  end
end

function M.toggle()
  local mode = vim.fn.mode()
  if mode == "v" or mode == "V" or mode == "\22" then
    local buf = vim.api.nvim_get_current_buf()
    local sel = context.capture_selection(buf)
    M.open({ selection = sel })
    return
  end
  if M.is_open() then
    M.close()
  else
    M.open()
  end
end

function M.setup()
  vim.api.nvim_create_user_command("PiChat", function(cmd)
    local arg = vim.trim(cmd.args or "")
    if cmd.range and cmd.range > 0 then
      local buf = vim.api.nvim_get_current_buf()
      local sel = context.selection_from_marks(buf)
      M.open({ selection = sel })
      if arg ~= "" then
        M.send(arg)
      end
      return
    end
    if arg == "close" then
      M.close()
    elseif arg == "reset" then
      M.reset()
    elseif arg == "stop" then
      M.stop()
    elseif arg ~= "" then
      M.open({ focus = false })
      M.send(arg)
    else
      M.toggle()
    end
  end, {
    nargs = "*",
    range = true,
    complete = function()
      return { "toggle", "open", "close", "reset", "stop" }
    end,
    desc = "Toggle side-by-side Copilot Chat panel alongside your code",
  })

  local group = vim.api.nvim_create_augroup("PiAgentSideChat", { clear = true })
  vim.api.nvim_create_autocmd({ "BufEnter", "WinEnter" }, {
    group = group,
    callback = function()
      local b = vim.api.nvim_get_current_buf()
      if is_normal_code_buf(b) then
        state.code_buf = b
        state.code_win = vim.api.nvim_get_current_win()
        if M.is_open() then
          update_winbars()
        end
      end
    end,
  })
end

return M
