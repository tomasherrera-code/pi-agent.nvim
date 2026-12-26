-- Side-by-side `pi-(<modelo>)` chat panel (`:PiChat` / `:Pi chat` / `<leader>aC`).
-- Features:
--   * Dynamic `pi-(<modelo>)` title & header reflecting the active model in real time
--   * Slash commands `/model`, `/thinking` (`/thiking`), `/session`, `/clear`
--   * Automatic floating `/` (and `@`) autocomplete popup while typing in the composer
--   * Persisted chat sessions (`chat_sessions.json`) + live green/red code buffer hunk diffs
local config = require("pi_agent.config")
local agents = require("pi_agent.agents")
local api = require("pi_agent.api")
local providers = require("pi_agent.providers")
local context = require("pi_agent.context")
local icons = require("pi_agent.icons")
local theme = require("pi_agent.theme")
local mentions = require("pi_agent.agent.mentions")
local loop = require("pi_agent.agent.loop")
local i18n = require("pi_agent.i18n")
local ui = require("pi_agent.ui")

local M = {}

local ns_popup = vim.api.nvim_create_namespace("pi_agent_chat_popup")
local session_seq = 0

local function next_session_id()
  session_seq = session_seq + 1
  return string.format("chat_%d_%d", os.time(), session_seq)
end

local state = {
  session_id = next_session_id(),
  session_title = nil,
  resolved_model = nil,
  tbuf = nil,
  twin = nil,
  ibuf = nil,
  iwin = nil,
  code_win = nil,
  code_buf = nil,
  pending_sel = nil,
  history = {},
  active_job = nil,
}

local popup = {
  win = nil,
  buf = nil,
  items = {},
  idx = 1,
  kind = nil, -- "slash" | "mention"
}

local function build_slash_commands()
  return {
    { cmd = "/model", aliases = { "/models" }, icon = "model", desc = i18n.t("slash_model") },
    { cmd = "/thinking", aliases = { "/thiking", "/think" }, icon = "thinking", desc = i18n.t("slash_thinking") },
    { cmd = "/session", aliases = { "/sessions" }, icon = "resume", desc = i18n.t("slash_session") },
    { cmd = "/lang", aliases = { "/language", "/idioma" }, icon = "lang", desc = i18n.t("slash_lang") },
    { cmd = "/clear", aliases = { "/reset" }, icon = "reset", desc = i18n.t("slash_clear") },
  }
end

local MENTION_ITEMS = {
  { cmd = "@buffer", icon = "ask", desc = "Adjuntar archivo activo" },
  { cmd = "@selection", icon = "selection", desc = "Adjuntar selección visual" },
  { cmd = "@diagnostics", icon = "status", desc = "Adjuntar errores/warnings LSP" },
  { cmd = "@diff", icon = "edit", desc = "Adjuntar git diff actual" },
  { cmd = "@file:", icon = "edit", desc = "Adjuntar archivo por ruta" },
}

local function has_ui()
  return #vim.api.nvim_list_uis() > 0
end

local function sessions_file_path()
  if vim.env.PI_AGENT_CHAT_SESSIONS_FILE and vim.env.PI_AGENT_CHAT_SESSIONS_FILE ~= "" then
    return vim.env.PI_AGENT_CHAT_SESSIONS_FILE
  end
  return vim.fn.stdpath("data") .. "/pi-agent/chat_sessions.json"
end

local function read_all_sessions()
  local path = sessions_file_path()
  if vim.fn.filereadable(path) == 0 then
    return {}
  end
  local ok, decoded = pcall(vim.json.decode, table.concat(vim.fn.readfile(path), "\n"))
  return (ok and type(decoded) == "table") and decoded or {}
end

local function write_all_sessions(list)
  local path = sessions_file_path()
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  vim.fn.writefile({ vim.json.encode(list) }, path)
end

function M.active_model_short()
  local sel = agents.selection()
  local m = (sel.model and sel.model ~= "") and sel.model or state.resolved_model
  if not m or m == "" then
    return "auto"
  end
  return m:match("([^/]+)$") or m
end

--- Dynamic chat title: `pi-(<modelo>)`.
--- @return string
function M.title()
  return string.format("pi-(%s)", M.active_model_short())
end

function M.current_session_id()
  return state.session_id
end

function M.input_buf()
  return state.ibuf
end

function M.input_win()
  return state.iwin
end

function M.transcript_buf()
  return state.tbuf
end

function M.transcript_win()
  return state.twin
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

--- Return matching `/` slash commands (supports `/thiking` typo alias for `/thinking`).
--- @param prefix string
--- @return table[]
function M.slash_matches(prefix)
  local p = vim.trim(tostring(prefix or "")):lower()
  if p:sub(1, 1) ~= "/" then
    return {}
  end
  local out = {}
  for _, item in ipairs(build_slash_commands()) do
    local matched = (item.cmd:find(p, 1, true) == 1)
    if not matched then
      for _, al in ipairs(item.aliases or {}) do
        if al:find(p, 1, true) == 1 then
          matched = true
          break
        end
      end
    end
    if matched then
      table.insert(out, item)
    end
  end
  return out
end

local function mention_matches(prefix)
  local p = vim.trim(tostring(prefix or "")):lower()
  if p:sub(1, 1) ~= "@" then
    return {}
  end
  local out = {}
  for _, item in ipairs(MENTION_ITEMS) do
    if item.cmd:find(p, 1, true) == 1 then
      table.insert(out, item)
    end
  end
  return out
end

function M.is_slash_popup_open()
  return popup.win ~= nil and vim.api.nvim_win_is_valid(popup.win)
end

function M.close_slash_popup()
  if popup.win and vim.api.nvim_win_is_valid(popup.win) then
    pcall(vim.api.nvim_win_close, popup.win, true)
  end
  popup.win = nil
  popup.items = {}
  popup.idx = 1
  popup.kind = nil
end

local function render_popup(items, kind)
  if not (state.iwin and vim.api.nvim_win_is_valid(state.iwin)) or #items == 0 then
    M.close_slash_popup()
    return
  end

  popup.items = items
  popup.kind = kind
  if popup.idx < 1 or popup.idx > #items then
    popup.idx = 1
  end

  if not (popup.buf and vim.api.nvim_buf_is_valid(popup.buf)) then
    popup.buf = vim.api.nvim_create_buf(false, true)
    vim.bo[popup.buf].buftype = "nofile"
    vim.bo[popup.buf].bufhidden = "hide"
    vim.bo[popup.buf].swapfile = false
  end

  local lines = {}
  local max_w = 34
  for i, it in ipairs(items) do
    local ic = icons.prefix(it.icon)
    local line = string.format(" %s%s ", ic, it.cmd)
    lines[i] = line
    local w = vim.fn.strdisplaywidth(line) + vim.fn.strdisplaywidth(it.desc or "") + 5
    if w > max_w then
      max_w = w
    end
  end

  vim.bo[popup.buf].modifiable = true
  vim.api.nvim_buf_set_lines(popup.buf, 0, -1, false, lines)
  vim.bo[popup.buf].modifiable = false

  vim.api.nvim_buf_clear_namespace(popup.buf, ns_popup, 0, -1)
  for i, it in ipairs(items) do
    local row0 = i - 1
    if i == popup.idx then
      vim.api.nvim_buf_set_extmark(popup.buf, ns_popup, row0, 0, {
        line_hl_group = "PiAgentCursorLine",
        priority = 200,
      })
    end
    local ic_str = icons.get(it.icon)
    if ic_str ~= "" then
      local s, e = lines[i]:find(ic_str, 1, true)
      if s and e then
        vim.api.nvim_buf_set_extmark(popup.buf, ns_popup, row0, s - 1, {
          end_col = e,
          hl_group = "PiAgentIcon",
        })
      end
    end
    if it.desc then
      vim.api.nvim_buf_set_extmark(popup.buf, ns_popup, row0, 0, {
        virt_text = { { it.desc .. " ", "PiAgentMuted" } },
        virt_text_pos = "right_align",
      })
    end
  end

  local iwin_w = vim.api.nvim_win_get_width(state.iwin)
  local width = math.min(math.max(max_w, 36), math.max(26, iwin_w - 2))
  local height = #items
  local win_cfg = {
    relative = "win",
    win = state.iwin,
    row = -(height + 2),
    col = 0,
    width = width,
    height = height,
    focusable = false,
    style = "minimal",
    border = "rounded",
    title = kind == "slash" and " / opciones " or " @ contexto ",
    title_pos = "left",
  }

  if M.is_slash_popup_open() then
    pcall(vim.api.nvim_win_set_config, popup.win, win_cfg)
  else
    local ok, w = pcall(vim.api.nvim_open_win, popup.buf, false, win_cfg)
    if ok then
      popup.win = w
      local whl = theme.get_winhighlight()
      if whl ~= "" then
        vim.wo[w].winhighlight = whl
      end
    end
  end
end

--- Inspect composer line and show/update/close the `/` or `@` floating autocomplete menu.
function M.update_slash_popup()
  if not (state.ibuf and vim.api.nvim_buf_is_valid(state.ibuf)) then
    M.close_slash_popup()
    return
  end
  local line1 = vim.api.nvim_buf_get_lines(state.ibuf, 0, 1, false)[1] or ""
  local col = #line1
  if state.iwin and vim.api.nvim_win_is_valid(state.iwin) and vim.api.nvim_get_current_win() == state.iwin then
    local c = vim.api.nvim_win_get_cursor(state.iwin)[2]
    col = (vim.fn.mode():sub(1, 1) == "i") and c or math.min(#line1, c + 1)
  end
  local before = line1:sub(1, col)

  local slash_tok = before:match("^%s*(/[%w_%-]*)$")
  if slash_tok then
    local matches = M.slash_matches(slash_tok)
    if #matches > 0 then
      render_popup(matches, "slash")
      return
    end
  end

  local mention_tok = before:match("(@[%w_:%./%-]*)$")
  if mention_tok then
    local matches = mention_matches(mention_tok)
    if #matches > 0 then
      render_popup(matches, "mention")
      return
    end
  end

  M.close_slash_popup()
end

local function is_normal_code_buf(bufnr)
  return bufnr
    and vim.api.nvim_buf_is_valid(bufnr)
    and vim.bo[bufnr].buftype == ""
    and bufnr ~= state.tbuf
    and bufnr ~= state.ibuf
    and bufnr ~= popup.buf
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

local function update_winbars()
  local fname = (state.code_buf and vim.api.nvim_buf_is_valid(state.code_buf))
      and (context.relpath(state.code_buf) or context.filename(state.code_buf))
    or "workspace"
  local sel = agents.selection()
  local think_lvl = (sel.thinking and sel.thinking ~= "") and sel.thinking or "off"
  local think_ic = icons.thinking_prefix(think_lvl)
  local status_tag = M.is_busy() and " · pensando..." or ""

  if state.twin and vim.api.nvim_win_is_valid(state.twin) then
    vim.wo[state.twin].winbar = string.format(
      " %%#PiAgentFloatTitle# %s%s %%#PiAgentMuted#· %s%s · %s%s",
      icons.prefix("agent"),
      M.title():gsub("%%", "%%%%"),
      think_ic,
      think_lvl,
      fname:gsub("%%", "%%%%"),
      status_tag
    )
  end
  if state.iwin and vim.api.nvim_win_is_valid(state.iwin) then
    local sel_tag = state.pending_sel
        and string.format(" [%s L%d-%d]", state.pending_sel.filename, state.pending_sel.start_line, state.pending_sel.end_line)
      or ""
    vim.wo[state.iwin].winbar = string.format(
      " %%#PiAgentMuted# %sMensaje%s · /model /thinking /session · @buffer · ⏎ enviar",
      icons.prefix("edit"),
      sel_tag:gsub("%%", "%%%%")
    )
  end
end

function M.refresh_header()
  if state.tbuf and vim.api.nvim_buf_is_valid(state.tbuf) then
    vim.bo[state.tbuf].modifiable = true
    local first = vim.api.nvim_buf_get_lines(state.tbuf, 0, 1, false)[1] or ""
    if first:match("^#%s") or first == "" then
      vim.api.nvim_buf_set_lines(state.tbuf, 0, 1, false, { "# " .. icons.prefix("agent") .. M.title() })
    end
    vim.bo[state.tbuf].modifiable = false
  end
  update_winbars()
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
      "# " .. icons.prefix("agent") .. M.title(),
      "",
      i18n.t("chat_intro"),
      "",
    })
  end

  if not (state.ibuf and vim.api.nvim_buf_is_valid(state.ibuf)) then
    state.ibuf = vim.api.nvim_create_buf(false, true)
    vim.bo[state.ibuf].buftype = "nofile"
    vim.bo[state.ibuf].bufhidden = "hide"
    vim.bo[state.ibuf].swapfile = false
    vim.bo[state.ibuf].filetype = "markdown"

    -- Disable nvim-cmp on the chat input buffer so `/` uses our clean floating command popup.
    if package.loaded["cmp"] then
      pcall(function()
        require("cmp").setup.buffer({ enabled = false })
      end)
    end

    vim.api.nvim_create_autocmd({ "TextChangedI", "CursorMovedI" }, {
      buffer = state.ibuf,
      callback = function()
        M.update_slash_popup()
      end,
    })
    vim.api.nvim_create_autocmd({ "InsertLeave", "BufLeave" }, {
      buffer = state.ibuf,
      callback = function()
        M.close_slash_popup()
      end,
    })
  end
end

--- Persist the current chat session to `chat_sessions.json`.
--- @param title_override string|nil
--- @return string session_id
function M.save_current_session(title_override)
  ensure_buffers()
  if title_override and title_override ~= "" then
    state.session_title = title_override
  elseif not state.session_title then
    for _, m in ipairs(state.history) do
      if m.role == "user" and type(m.content) == "string" then
        local first_line = vim.trim(vim.split(m.content, "\n", { plain = true })[1] or "")
        if first_line ~= "" then
          state.session_title = (#first_line > 42) and (first_line:sub(1, 39) .. "...") or first_line
          break
        end
      end
    end
  end

  local sel = agents.selection()
  local record = {
    id = state.session_id,
    title = state.session_title or ("Sesión " .. os.date("%H:%M")),
    updated_at = os.time(),
    provider = sel.provider,
    model = sel.model or state.resolved_model,
    thinking = sel.thinking or "off",
    history = state.history,
    transcript = M.transcript_lines(),
  }

  local all = read_all_sessions()
  local replaced = false
  for i, s in ipairs(all) do
    if s.id == record.id then
      all[i] = record
      replaced = true
      break
    end
  end
  if not replaced then
    table.insert(all, 1, record)
  end
  while #all > 25 do
    table.remove(all)
  end
  write_all_sessions(all)
  return state.session_id
end

--- Restore a saved chat session by `session_id`.
--- @param session_id string
--- @return boolean ok
function M.load_session(session_id)
  local all = read_all_sessions()
  for _, s in ipairs(all) do
    if s.id == session_id then
      M.stop()
      ensure_buffers()
      state.session_id = s.id
      state.session_title = s.title
      state.history = type(s.history) == "table" and s.history or {}
      if s.provider or s.model then
        agents.set_provider_model(s.provider, s.model)
      end
      if s.thinking then
        agents.set_thinking(s.thinking)
      end
      vim.bo[state.tbuf].modifiable = true
      vim.api.nvim_buf_set_lines(state.tbuf, 0, -1, false, type(s.transcript) == "table" and s.transcript or {})
      vim.bo[state.tbuf].modifiable = false
      M.refresh_header()
      scroll_transcript_bottom()
      return true
    end
  end
  return false
end

local function select_session_picker()
  if #state.history > 0 then
    M.save_current_session()
  end
  local all = read_all_sessions()
  local items = {
    {
      action = "new",
      label = "Nueva sesión limpia",
      icon = "add",
      hint = "empezar de cero",
    },
  }
  for _, s in ipairs(all) do
    local msg_count = type(s.history) == "table" and #s.history or 0
    local m_short = (s.model and s.model ~= "") and (s.model:match("([^/]+)$") or s.model) or "auto"
    table.insert(items, {
      action = "load",
      id = s.id,
      label = s.title or s.id,
      icon = "resume",
      hint = string.format("%s · %d msgs", m_short, msg_count),
      active = (s.id == state.session_id),
    })
  end

  ui.select(items, {
    title = "Sesiones · " .. M.title(),
    icon = "resume",
  }, function(choice)
    if not choice then
      return
    end
    if choice.action == "new" then
      M.new_session()
    elseif choice.action == "load" and choice.id then
      M.load_session(choice.id)
    end
  end)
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
  M.close_slash_popup()
  state.history = {}
  state.session_title = nil
  state.pending_sel = nil
  if state.tbuf and vim.api.nvim_buf_is_valid(state.tbuf) then
    vim.bo[state.tbuf].modifiable = true
    vim.api.nvim_buf_set_lines(state.tbuf, 0, -1, false, {})
    vim.bo[state.tbuf].modifiable = false
    append_transcript_lines({
      "# " .. icons.prefix("agent") .. M.title(),
      "",
      i18n.t("chat_intro"),
      "",
    })
  end
  update_winbars()
end

function M.new_session()
  if #state.history > 0 then
    M.save_current_session()
  end
  state.session_id = next_session_id()
  M.reset()
end

local function handle_slash_command(text)
  local raw_cmd, rest = text:match("^/(%S+)%s*(.*)$")
  if not raw_cmd then
    return false
  end
  local cmd = raw_cmd:lower()
  rest = vim.trim(rest or "")

  if cmd == "model" or cmd == "models" then
    if rest ~= "" then
      local prov, mod = rest:match("^([^/]+)/(.+)$")
      if not prov then
        prov = agents.selection().provider or "google"
        mod = rest
      end
      agents.set_provider_model(prov, mod)
      state.resolved_model = mod
      M.refresh_header()
      append_transcript_lines({ string.format("> _%sModelo activo → `%s/%s`_", icons.prefix("model"), prov, mod), "" })
    else
      providers.select_model(false, function(prov, mod)
        state.resolved_model = mod
        M.refresh_header()
        local label = (prov and mod) and (prov .. "/" .. mod) or "default"
        append_transcript_lines({ string.format("> _%sModelo activo → `%s`_", icons.prefix("model"), label), "" })
      end)
    end
    return true
  end

  if cmd == "thinking" or cmd == "thiking" or cmd == "think" then
    if rest ~= "" then
      agents.set_thinking(rest)
      M.refresh_header()
      append_transcript_lines({
        string.format("> _%sThinking → `%s`_", icons.thinking_prefix(rest), rest),
        "",
      })
    else
      providers.select_thinking(function(lvl)
        M.refresh_header()
        append_transcript_lines({
          string.format("> _%sThinking → `%s`_", icons.thinking_prefix(lvl), lvl),
          "",
        })
      end)
    end
    return true
  end

  if cmd == "session" or cmd == "sessions" then
    if rest == "new" then
      M.new_session()
    elseif rest == "save" then
      M.save_current_session()
      append_transcript_lines({ "> _Sesión guardada._", "" })
    else
      select_session_picker()
    end
    return true
  end

  if cmd == "lang" or cmd == "language" or cmd == "idioma" then
    if rest ~= "" and i18n.set_lang(rest) then
      append_transcript_lines({
        string.format("> _%s%s_", icons.prefix("lang"), i18n.t("lang_updated", i18n.current_label())),
        "",
      })
    else
      i18n.select_language(function()
        append_transcript_lines({
          string.format("> _%s%s_", icons.prefix("lang"), i18n.t("lang_updated", i18n.current_label())),
          "",
        })
      end)
    end
    return true
  end

  if cmd == "clear" or cmd == "reset" then
    M.reset()
    return true
  end

  return false
end

--- Send a message (or execute a `/model`, `/thinking`, `/session` command) in the side chat.
--- @param raw_text string|nil
function M.send(raw_text)
  ensure_buffers()
  M.close_slash_popup()
  if not raw_text and state.ibuf and vim.api.nvim_buf_is_valid(state.ibuf) then
    local lines = vim.api.nvim_buf_get_lines(state.ibuf, 0, -1, false)
    raw_text = vim.trim(table.concat(lines, "\n"))
    vim.api.nvim_buf_set_lines(state.ibuf, 0, -1, false, { "" })
  end
  local text = vim.trim(raw_text or "")
  if text == "" then
    return
  end

  if text:sub(1, 1) == "/" and handle_slash_command(text) then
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
    "### " .. i18n.t("chat_you"),
    text,
    "",
    "### " .. icons.prefix("agent") .. M.title(),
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
        M.save_current_session()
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

local function accept_popup_selection()
  if not M.is_slash_popup_open() or #popup.items == 0 then
    return false
  end
  local chosen = popup.items[popup.idx]
  local kind = popup.kind
  M.close_slash_popup()
  if not chosen then
    return false
  end

  if kind == "slash" then
    vim.api.nvim_buf_set_lines(state.ibuf, 0, -1, false, { "" })
    if has_ui() then
      vim.cmd("stopinsert")
    end
    M.send(chosen.cmd)
    return true
  end

  -- Complete `@mention` token in place and keep typing.
  local line1 = vim.api.nvim_buf_get_lines(state.ibuf, 0, 1, false)[1] or ""
  local col = vim.api.nvim_win_get_cursor(state.iwin)[2]
  local before = line1:sub(1, col)
  local after = line1:sub(col + 1)
  local replaced = before:gsub("@[%w_:%./%-]*$", chosen.cmd .. (chosen.cmd:sub(-1) == ":" and "" or " "))
  vim.api.nvim_buf_set_lines(state.ibuf, 0, 1, false, { replaced .. after })
  vim.api.nvim_win_set_cursor(state.iwin, { 1, #replaced })
  return true
end

local function move_popup(delta)
  if not M.is_slash_popup_open() or #popup.items == 0 then
    return false
  end
  popup.idx = ((popup.idx - 1 + delta) % #popup.items) + 1
  render_popup(popup.items, popup.kind)
  return true
end

local function bind_chat_buffers()
  local function topts(desc)
    return { buffer = state.tbuf, nowait = true, silent = true, desc = desc }
  end
  vim.keymap.set("n", "q", function() M.close() end, topts("pi-agent: Close side chat"))
  vim.keymap.set("n", "<C-c>", function() M.stop() end, topts("pi-agent: Stop chat generation"))
  vim.keymap.set("n", "C", function() M.reset() end, topts("pi-agent: Clear chat conversation"))

  -- Redirect insert-entry keys from read-only transcript straight into composer (prevents E21!).
  local function focus_composer_insert()
    if state.iwin and vim.api.nvim_win_is_valid(state.iwin) then
      vim.api.nvim_set_current_win(state.iwin)
      if has_ui() and state.ibuf and vim.bo[state.ibuf].modifiable then
        vim.cmd("startinsert")
      end
    end
  end
  for _, k in ipairs({ "i", "I", "a", "A", "o", "O" }) do
    vim.keymap.set("n", k, focus_composer_insert, topts("pi-agent: Focus chat message input"))
  end
  -- Swallow mutating normal/visual keys on read-only transcript so stray keys never raise E21
  -- (while keeping y/Y yank, motions, and / search completely native).
  local guard_opts = topts("pi-agent: Read-only transcript guard")
  for _, k in ipairs({ "c", "s", "S", "r", "R", "x", "X", "<Del>", "d", "D", "u", "U", "<C-r>", "p", "P", "J", "~", "=", ">", "<", "." }) do
    vim.keymap.set("n", k, "<Nop>", guard_opts)
  end
  for _, k in ipairs({ "c", "C", "s", "S", "r", "R", "x", "X", "<Del>", "d", "D", "u", "U", "p", "P", "J", "~", "=", ">", "<" }) do
    vim.keymap.set("x", k, "<Nop>", guard_opts)
  end

  local function iopts(desc)
    return { buffer = state.ibuf, nowait = true, silent = true, desc = desc }
  end
  vim.keymap.set({ "n", "i" }, "<CR>", function()
    if M.is_slash_popup_open() then
      accept_popup_selection()
      return
    end
    if has_ui() then
      vim.cmd("stopinsert")
    end
    M.send()
  end, iopts("pi-agent: Send chat message or accept autocomplete"))

  for _, k in ipairs({ "<Tab>", "<Down>", "<C-n>" }) do
    vim.keymap.set("i", k, function()
      if M.is_slash_popup_open() then
        vim.schedule(function() move_popup(1) end)
        return ""
      end
      return vim.api.nvim_replace_termcodes(k, true, true, true)
    end, { buffer = state.ibuf, expr = true, replace_keycodes = false, silent = true, desc = "pi-agent: Next slash/mention item" })
  end

  for _, k in ipairs({ "<S-Tab>", "<Up>", "<C-p>" }) do
    vim.keymap.set("i", k, function()
      if M.is_slash_popup_open() then
        vim.schedule(function() move_popup(-1) end)
        return ""
      end
      return vim.api.nvim_replace_termcodes(k, true, true, true)
    end, { buffer = state.ibuf, expr = true, replace_keycodes = false, silent = true, desc = "pi-agent: Previous slash/mention item" })
  end

  vim.keymap.set("i", "<Esc>", function()
    if M.is_slash_popup_open() then
      vim.schedule(M.close_slash_popup)
      return ""
    end
    return vim.api.nvim_replace_termcodes("<Esc>", true, true, true)
  end, { buffer = state.ibuf, expr = true, replace_keycodes = false, silent = true, desc = "pi-agent: Close autocomplete popup or exit Insert" })

  vim.keymap.set("i", "<C-j>", "<CR>", { buffer = state.ibuf, nowait = true, desc = "pi-agent: Insert newline in chat message" })
  vim.keymap.set({ "n", "i" }, "<C-s>", function() M.send() end, iopts("pi-agent: Send chat message"))
  vim.keymap.set({ "n", "i" }, "<C-c>", function() M.stop() end, iopts("pi-agent: Stop chat generation"))
  vim.keymap.set("n", "q", function() M.close() end, iopts("pi-agent: Close side chat"))
end

local function warm_resolved_model()
  local sel = agents.selection()
  if sel.model and sel.model ~= "" then
    state.resolved_model = sel.model
    return
  end
  api.resolve_fim_provider(function(p)
    if p and p.model then
      state.resolved_model = p.model
      vim.schedule(function()
        M.refresh_header()
      end)
    end
  end)
end

--- Open (or focus) the side-by-side `pi-(<modelo>)` chat panel on the right side of the code.
--- @param opts table|nil { selection?: table|nil, focus?: boolean }
function M.open(opts)
  opts = opts or {}
  capture_paired_code_window()
  if opts.selection then
    state.pending_sel = opts.selection
  end

  warm_resolved_model()
  theme.apply()
  ensure_buffers()
  bind_chat_buffers()
  M.refresh_header()

  if M.is_open() then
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
  M.close_slash_popup()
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
    desc = "Toggle side-by-side pi-(model) chat panel alongside your code",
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
