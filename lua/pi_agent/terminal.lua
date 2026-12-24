-- Zero-dependency persistent floating/split terminal manager + live channel sender.
-- Uses modern `jobstart(..., { term = true })` (Neovim 0.10+), keeps the agent
-- TUI alive across toggles, and supports optional `snacks.terminal` delegation.
local config = require("pi_agent.config")
local theme = require("pi_agent.theme")
local icons = require("pi_agent.icons")

local M = {}

local session = {
  buf = nil,
  win = nil,
  job_id = nil,
  title = nil,
}

local resize_augroup = nil

local function has_ui()
  return #vim.api.nvim_list_uis() > 0
end

local function use_snacks()
  if config.current.terminal.provider ~= "snacks" then
    return false
  end
  local ok, snacks = pcall(require, "snacks")
  return ok and snacks.terminal ~= nil
end

local function float_geometry(title)
  local t = config.current.terminal
  local width = math.max(24, math.floor(vim.o.columns * (t.width or 0.86)))
  local height = math.max(8, math.floor(vim.o.lines * (t.height or 0.84)))
  width = math.min(width, math.max(20, vim.o.columns - 2))
  height = math.min(height, math.max(6, vim.o.lines - 2))
  local row = math.max(0, math.floor((vim.o.lines - height) / 2) - 1)
  local col = math.max(0, math.floor((vim.o.columns - width) / 2))

  local toggle_key = (config.current.keys.prefix or "<leader>a")
    .. ((config.current.keys.mappings and config.current.keys.mappings.toggle) or "t")
  local ic = icons.prefix("agent")

  return {
    relative = "editor",
    width = width,
    height = height,
    row = row,
    col = col,
    style = "minimal",
    border = t.border or "rounded",
    title = " " .. ic .. (title or "pi") .. " ",
    title_pos = "center",
    footer = " " .. toggle_key .. " ocultar · C-\\ C-n normal ",
    footer_pos = "right",
  }
end

local function style_terminal_win(win)
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].signcolumn = "no"
  vim.wo[win].foldcolumn = "0"
  vim.wo[win].spell = false
  vim.wo[win].list = false
  vim.wo[win].cursorline = false
  local whl = theme.get_winhighlight()
  if whl ~= "" then
    vim.wo[win].winhighlight = whl
  end
end

local function open_window(buf, title)
  theme.apply()
  local t = config.current.terminal
  local layout = t.layout or "float"
  local win

  if layout == "right" then
    local w = math.max(30, math.floor(vim.o.columns * (t.split_width or 0.42)))
    vim.cmd("botright vertical " .. w .. "split")
    win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(win, buf)
  elseif layout == "bottom" then
    local h = math.max(8, math.floor(vim.o.lines * (t.split_height or 0.35)))
    vim.cmd("botright " .. h .. "split")
    win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(win, buf)
  else
    win = vim.api.nvim_open_win(buf, true, float_geometry(title))
  end

  style_terminal_win(win)
  return win
end

local function ensure_resize_autocmd()
  if resize_augroup then
    return
  end
  resize_augroup = vim.api.nvim_create_augroup("PiAgentTerminalResize", { clear = true })
  vim.api.nvim_create_autocmd("VimResized", {
    group = resize_augroup,
    callback = function()
      if M.is_visible() and (config.current.terminal.layout or "float") == "float" then
        pcall(vim.api.nvim_win_set_config, session.win, float_geometry(session.title))
      end
    end,
  })
end

--- Snapshot of persistent terminal state.
function M.state()
  return {
    buf = session.buf,
    win = session.win,
    job_id = session.job_id,
    title = session.title,
  }
end

--- Whether the persistent terminal process is alive.
function M.is_running()
  if not (session.buf and vim.api.nvim_buf_is_valid(session.buf)) then
    return false
  end
  if not (session.job_id and session.job_id > 0) then
    return false
  end
  return vim.fn.jobwait({ session.job_id }, 0)[1] == -1
end

--- Whether the persistent terminal window is currently displayed.
function M.is_visible()
  return session.win ~= nil and vim.api.nvim_win_is_valid(session.win)
end

--- Hide the persistent terminal window without stopping its process.
function M.hide()
  if not M.is_visible() then
    session.win = nil
    return
  end
  local win = session.win
  session.win = nil
  if #vim.api.nvim_tabpage_list_wins(0) > 1 then
    pcall(vim.api.nvim_win_close, win, true)
  else
    vim.cmd("enew")
  end
end

--- Stop and clean up the persistent terminal session.
function M.reset()
  M.hide()
  if session.job_id and session.job_id > 0 then
    pcall(vim.fn.jobstop, session.job_id)
  end
  if session.buf and vim.api.nvim_buf_is_valid(session.buf) then
    pcall(vim.api.nvim_buf_delete, session.buf, { force = true })
  end
  session.buf = nil
  session.win = nil
  session.job_id = nil
  session.title = nil
end

local function start_persistent(cmd, title)
  ensure_resize_autocmd()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].swapfile = false

  local win = open_window(buf, title)
  local job_id = vim.fn.jobstart(cmd, {
    term = true,
    on_exit = function()
      vim.schedule(function()
        if session.buf == buf then
          session.job_id = nil
        end
      end)
    end,
  })
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].buflisted = false

  session.buf = buf
  session.win = win
  session.job_id = job_id
  session.title = title or "pi"

  if has_ui() then
    vim.cmd("startinsert")
  end
end

local function start_ephemeral(cmd, title)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  local win = open_window(buf, title)
  vim.fn.jobstart(cmd, {
    term = true,
    on_exit = function(_, code)
      if code == 0 then
        vim.schedule(function()
          if vim.api.nvim_win_is_valid(win) and #vim.api.nvim_tabpage_list_wins(0) > 1 then
            pcall(vim.api.nvim_win_close, win, true)
          end
        end)
      end
    end,
  })
  vim.bo[buf].buflisted = false
  if has_ui() then
    vim.cmd("startinsert")
  end
end

--- Toggle the persistent agent TUI window (hide if open, re-show if running, spawn if none).
--- @param cmd string[]
--- @param opts table|nil { title = string|nil }
function M.toggle(cmd, opts)
  opts = opts or {}
  if use_snacks() then
    local snacks = require("snacks")
    snacks.terminal.toggle(cmd, {
      win = {
        position = "float",
        border = config.current.terminal.border,
        width = config.current.terminal.width,
        height = config.current.terminal.height,
        title = " " .. icons.prefix("agent") .. (opts.title or "pi") .. " ",
        title_pos = "center",
        wo = { winhighlight = theme.get_winhighlight() },
      },
    })
    return
  end

  if M.is_visible() then
    M.hide()
    return
  end

  if M.is_running() then
    session.win = open_window(session.buf, opts.title or session.title)
    if has_ui() then
      vim.cmd("startinsert")
    end
    return
  end

  -- Clean up any exited dead buffer before spawning fresh.
  if session.buf and vim.api.nvim_buf_is_valid(session.buf) then
    pcall(vim.api.nvim_buf_delete, session.buf, { force = true })
  end
  start_persistent(cmd, opts.title or "pi")
end

--- Open a terminal running `cmd`.
--- @param cmd string[] command argv
--- @param title string|nil window title
--- @param toggle boolean|nil toggle persistent window when true
--- @param opts table|nil { ephemeral = boolean|nil, replace = boolean|nil }
function M.open(cmd, title, toggle, opts)
  opts = opts or {}
  if toggle then
    M.toggle(cmd, { title = title })
    return
  end

  if use_snacks() then
    local snacks = require("snacks")
    snacks.terminal(cmd, {
      win = {
        position = "float",
        border = config.current.terminal.border,
        width = config.current.terminal.width,
        height = config.current.terminal.height,
        title = " " .. icons.prefix("agent") .. (title or "pi") .. " ",
        title_pos = "center",
        wo = { winhighlight = theme.get_winhighlight() },
      },
    })
    return
  end

  if opts.ephemeral then
    start_ephemeral(cmd, title)
    return
  end

  if opts.replace or not M.is_running() then
    M.reset()
    start_persistent(cmd, title)
    return
  end

  if not M.is_visible() then
    session.win = open_window(session.buf, title or session.title)
  else
    vim.api.nvim_set_current_win(session.win)
  end
  if has_ui() then
    vim.cmd("startinsert")
  end
end

--- Send a prompt into the running TUI session (via bracketed paste), or start a new session with `fallback_cmd`.
--- @param text string
--- @param fallback_cmd string[]
--- @param title string|nil
function M.send_or_open(text, fallback_cmd, title)
  if config.current.terminal.reuse_session and M.is_running() and not use_snacks() then
    if not M.is_visible() then
      session.win = open_window(session.buf, title or session.title)
    else
      vim.api.nvim_set_current_win(session.win)
    end
    -- Bracketed paste keeps multi-line blocks intact in modern TUIs before submitting.
    local payload = "\27[200~" .. text .. "\27[201~"
    vim.api.nvim_chan_send(session.job_id, payload)
    vim.defer_fn(function()
      if M.is_running() then
        pcall(vim.api.nvim_chan_send, session.job_id, "\r")
      end
    end, 45)
    if has_ui() then
      vim.cmd("startinsert")
    end
    return
  end

  M.open(fallback_cmd, title, false, { replace = not M.is_running() })
end

return M
