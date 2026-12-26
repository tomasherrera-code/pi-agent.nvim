-- Multi-language internationalization (i18n) with automatic OS locale detection.
-- Supports: English (en), Español (es), Português (pt), 简体中文 (zh), 日本語 (ja),
-- 한국어 (ko), Français (fr), Deutsch (de), Italiano (it), and Русский (ru).
local config = require("pi_agent.config")
local state = require("pi_agent.state")

local M = {}

local LANGUAGES = {
  { code = "en", name = "English", hint = "English" },
  { code = "es", name = "Español", hint = "Spanish" },
  { code = "pt", name = "Português", hint = "Portuguese" },
  { code = "zh", name = "简体中文", hint = "Chinese" },
  { code = "ja", name = "日本語", hint = "Japanese" },
  { code = "ko", name = "한국어", hint = "Korean" },
  { code = "fr", name = "Français", hint = "French" },
  { code = "de", name = "Deutsch", hint = "German" },
  { code = "it", name = "Italiano", hint = "Italian" },
  { code = "ru", name = "Русский", hint = "Russian" },
}

local SUPPORTED = {}
for _, l in ipairs(LANGUAGES) do
  SUPPORTED[l.code] = l
end

local DICT = {
  en = {
    footer_select = " ⏎ select · j/k · / search · ? keys · Esc ",
    footer_card = " q / Esc close ",
    menu_chat_open = "Open %s side chat",
    menu_chat_close = "Close %s side chat",
    menu_cursor = "AI at Cursor (ask or edit code)",
    menu_tui_open = "Open agent TUI terminal",
    menu_tui_show = "Show agent TUI terminal",
    menu_tui_hide = "Hide agent TUI terminal",
    menu_fim_pause = "Pause inline FIM completion",
    menu_fim_enable = "Enable inline FIM completion",
    menu_model = "Change model",
    menu_thinking = "Thinking level",
    menu_resume = "Resume session",
    menu_providers = "Providers & local models",
    menu_cheatsheet = "Keyboard shortcuts (Cheatsheet)",
    menu_lang = "Language / Idioma",
    menu_status = "Agent status",
    menu_reset_tui = "Restart terminal session",
    cheatsheet_title = "Keyboard Cheatsheet",
    lang_picker_title = "Language",
    lang_auto = "Auto (System language: %s)",
    lang_updated = "Language -> %s",
    key_menu = "Quick menu",
    key_chat = "Side chat pi-(model)",
    key_cursor = "AI at cursor (ask or edit)",
    key_selection = "AI on selection (ask or edit)",
    key_send_tui = "Send selection (TUI)",
    key_toggle = "Toggle agent terminal",
    key_complete = "Toggle inline completion",
    key_resume = "Resume session",
    key_models = "Change model",
    key_providers = "Providers & auth",
    key_thinking = "Thinking level",
    key_status = "Agent status",
    key_lang = "Change language",
    key_cheatsheet = "Keyboard cheatsheet",
    chat_intro = "_Type `/` for `/model`, `/thinking`, `/session`, `/lang` or `@` for `@buffer`, `@selection`, `@diagnostics`, `@diff`._",
    chat_you = "You",
    slash_model = "Change active model",
    slash_thinking = "Change thinking level",
    slash_session = "New or resume chat session",
    slash_lang = "Change UI language",
    slash_clear = "Clear current conversation",
    cs_quick_menu = "Open quick menu & actions",
    cs_side_chat = "Toggle side-by-side pi-(model) chat",
    cs_at_cursor = "At the Cursor: virtual answer or unsaved edit (`u` undo)",
    cs_fim_accept = "Accept full ghost text / next word / dismiss (Insert)",
    cs_nes = "Jump & apply Next Edit Suggestion (NES)",
    cs_hunks = "Accept / reject live diff hunk in code buffer",
    cs_tui = "Toggle persistent floating agent TUI",
    cs_fim_toggle = "Toggle inline ghost-text completion",
    cs_model_think = "Change active model / thinking level",
    cs_chat_slash = "Inside side chat: model, thinking, session, language",
  },
  es = {
    footer_select = " ⏎ elegir · j/k · / buscar · ? atajos · Esc ",
    footer_card = " q / Esc cerrar ",
    menu_chat_open = "Abrir %s lateral",
    menu_chat_close = "Cerrar %s lateral",
    menu_cursor = "Agente en el cursor (preguntar o editar)",
    menu_tui_open = "Abrir terminal TUI",
    menu_tui_show = "Mostrar terminal TUI",
    menu_tui_hide = "Ocultar terminal TUI",
    menu_fim_pause = "Pausar autocompletado inline",
    menu_fim_enable = "Activar autocompletado inline",
    menu_model = "Cambiar modelo",
    menu_thinking = "Nivel de thinking",
    menu_resume = "Reanudar sesión",
    menu_providers = "Proveedores y modelos locales",
    menu_cheatsheet = "Atajos de teclado (Cheatsheet)",
    menu_lang = "Idioma / Language",
    menu_status = "Estado del agente",
    menu_reset_tui = "Reiniciar sesión de terminal",
    cheatsheet_title = "Atajos de Teclado (Cheatsheet)",
    lang_picker_title = "Idioma",
    lang_auto = "Automático (Idioma del sistema: %s)",
    lang_updated = "Idioma -> %s",
    key_menu = "Menú rápido",
    key_chat = "Chat lateral pi-(modelo)",
    key_cursor = "Agente en el cursor (preguntar o editar)",
    key_selection = "Agente en selección (preguntar o editar)",
    key_send_tui = "Enviar selección (TUI)",
    key_toggle = "Alternar terminal",
    key_complete = "Alternar autocompletado inline",
    key_resume = "Reanudar sesión",
    key_models = "Cambiar modelo",
    key_providers = "Proveedores y auth",
    key_thinking = "Nivel de thinking",
    key_status = "Estado del agente",
    key_lang = "Cambiar idioma",
    key_cheatsheet = "Atajos de teclado",
    chat_intro = "_Escribí `/` para `/model`, `/thinking`, `/session`, `/lang` o `@` para `@buffer`, `@selection`, `@diagnostics`, `@diff`._",
    chat_you = "Vos",
    slash_model = "Cambiar modelo activo",
    slash_thinking = "Cambiar nivel de pensamiento",
    slash_session = "Nueva o reanudar sesión de chat",
    slash_lang = "Cambiar idioma de la interfaz",
    slash_clear = "Limpiar conversación actual",
    cs_quick_menu = "Abrir menú rápido de acciones",
    cs_side_chat = "Abrir/cerrar chat lateral pi-(modelo)",
    cs_at_cursor = "En el cursor: respuesta virtual o edición (`u` deshace)",
    cs_fim_accept = "Aceptar ghost text / por palabra / descartar (Insert)",
    cs_nes = "Saltar y aplicar Next Edit Suggestion (NES)",
    cs_hunks = "Aceptar / rechazar bloque diff verde/rojo en código",
    cs_tui = "Mostrar/ocultar terminal flotante persistente",
    cs_fim_toggle = "Activar/pausar autocompletado inline",
    cs_model_think = "Cambiar modelo activo / nivel de thinking",
    cs_chat_slash = "En el chat lateral: modelo, thinking, sesión, idioma",
  },
  pt = {
    footer_select = " ⏎ escolher · j/k · / buscar · ? atalhos · Esc ",
    footer_card = " q / Esc fechar ",
    menu_chat_open = "Abrir %s lateral",
    menu_chat_close = "Fechar %s lateral",
    menu_cursor = "Agente no cursor (perguntar ou editar)",
    menu_tui_open = "Abrir terminal TUI",
    menu_tui_show = "Mostrar terminal TUI",
    menu_tui_hide = "Ocultar terminal TUI",
    menu_fim_pause = "Pausar autocompletar inline",
    menu_fim_enable = "Ativar autocompletar inline",
    menu_model = "Alterar modelo",
    menu_thinking = "Nível de raciocínio (thinking)",
    menu_resume = "Retomar sessão",
    menu_providers = "Provedores e modelos locais",
    menu_cheatsheet = "Atalhos de teclado (Cheatsheet)",
    menu_lang = "Idioma / Language",
    menu_status = "Status do agente",
    menu_reset_tui = "Reiniciar sessão de terminal",
    cheatsheet_title = "Atalhos de Teclado (Cheatsheet)",
    lang_picker_title = "Idioma",
    lang_auto = "Automático (Idioma do sistema: %s)",
    lang_updated = "Idioma -> %s",
    key_menu = "Menu rápido",
    key_chat = "Chat lateral pi-(modelo)",
    key_cursor = "Agente no cursor (perguntar ou editar)",
    key_selection = "Agente na seleção (perguntar ou editar)",
    key_send_tui = "Enviar seleção (TUI)",
    key_toggle = "Alternar terminal",
    key_complete = "Alternar autocompletar inline",
    key_resume = "Retomar sessão",
    key_models = "Alterar modelo",
    key_providers = "Provedores e auth",
    key_thinking = "Nível de thinking",
    key_status = "Status do agente",
    key_lang = "Alterar idioma",
    key_cheatsheet = "Atalhos de teclado",
    chat_intro = "_Digite `/` para `/model`, `/thinking`, `/session`, `/lang` ou `@` para `@buffer`, `@selection`, `@diagnostics`, `@diff`._",
    chat_you = "Você",
    slash_model = "Alterar modelo ativo",
    slash_thinking = "Alterar nível de raciocínio",
    slash_session = "Nova ou retomar sessão de chat",
    slash_lang = "Alterar idioma da interface",
    slash_clear = "Limpar conversa atual",
    cs_quick_menu = "Abrir menu rápido de ações",
    cs_side_chat = "Alternar chat lateral pi-(modelo)",
    cs_at_cursor = "No cursor: resposta virtual ou edição (`u` desfaz)",
    cs_fim_accept = "Aceitar ghost text / por palavra / descartar (Insert)",
    cs_nes = "Pular e aplicar Next Edit Suggestion (NES)",
    cs_hunks = "Aceitar / rejeitar bloco diff no código",
    cs_tui = "Alternar terminal flutuante persistente",
    cs_fim_toggle = "Ativar/pausar autocompletar inline",
    cs_model_think = "Alterar modelo / nível de thinking",
    cs_chat_slash = "No chat lateral: modelo, thinking, sessão, idioma",
  },
  zh = {
    footer_select = " ⏎ 选择 · j/k · / 搜索 · ? 快捷键 · Esc ",
    footer_card = " q / Esc 关闭 ",
    menu_chat_open = "打开侧边栏 %s",
    menu_chat_close = "关闭侧边栏 %s",
    menu_cursor = "光标处 AI（提问或修改代码）",
    menu_tui_open = "打开代理终端 TUI",
    menu_tui_show = "显示代理终端 TUI",
    menu_tui_hide = "隐藏代理终端 TUI",
    menu_fim_pause = "暂停行内幽灵补全",
    menu_fim_enable = "启用行内幽灵补全",
    menu_model = "切换模型",
    menu_thinking = "思考深度 (Thinking)",
    menu_resume = "恢复会话",
    menu_providers = "服务商与本地模型",
    menu_cheatsheet = "快捷键速查表 (Cheatsheet)",
    menu_lang = "切换语言 / Language",
    menu_status = "代理状态",
    menu_reset_tui = "重启终端会话",
    cheatsheet_title = "快捷键速查表",
    lang_picker_title = "语言设置",
    lang_auto = "自动检测（系统语言：%s）",
    lang_updated = "语言 -> %s",
    key_menu = "快捷菜单",
    key_chat = "侧边聊天 pi-(模型)",
    key_cursor = "光标处 AI（提问或编辑）",
    key_selection = "选区 AI（提问或编辑）",
    key_send_tui = "发送选区到终端",
    key_toggle = "切换代理终端",
    key_complete = "切换行内自动补全",
    key_resume = "恢复会话",
    key_models = "切换模型",
    key_providers = "服务商管理",
    key_thinking = "思考深度",
    key_status = "代理状态",
    key_lang = "切换语言",
    key_cheatsheet = "快捷键速查表",
    chat_intro = "_输入 `/` 使用 `/model`、`/thinking`、`/session`、`/lang`，或输入 `@` 引用 `@buffer`、`@selection`、`@diagnostics`、`@diff`。_",
    chat_you = "你",
    slash_model = "切换当前模型",
    slash_thinking = "调整思考深度",
    slash_session = "新建或恢复聊天会话",
    slash_lang = "切换界面语言",
    slash_clear = "清空当前对话",
    cs_quick_menu = "打开快捷动作菜单",
    cs_side_chat = "打开/关闭侧边 pi-(模型) 聊天栏",
    cs_at_cursor = "光标处提问（虚拟行回答）或直接改码（`u` 撤销）",
    cs_fim_accept = "接受全部补全 / 按词接受 / 取消 (插入模式)",
    cs_nes = "跳转并应用下一处编辑建议 (NES)",
    cs_hunks = "接受 / 拒绝代码缓冲区中的红绿差异块",
    cs_tui = "显示/隐藏悬浮代理终端",
    cs_fim_toggle = "开启/暂停行内代码补全",
    cs_model_think = "切换模型 / 调整思考级别",
    cs_chat_slash = "侧边聊天内命令：模型、思考、会话、语言",
  },
  ja = {
    footer_select = " ⏎ 選択 · j/k · / 検索 · ? キー一覧 · Esc ",
    footer_card = " q / Esc 閉じる ",
    menu_chat_open = "サイドチャット %s を開く",
    menu_chat_close = "サイドチャット %s を閉じる",
    menu_cursor = "カーソル位置 AI（質問・コード編集）",
    menu_tui_open = "エージェント TUI を開く",
    menu_tui_show = "エージェント TUI を表示",
    menu_tui_hide = "エージェント TUI を隠す",
    menu_fim_pause = "インライン補完を一時停止",
    menu_fim_enable = "インライン補完を有効化",
    menu_model = "モデル変更",
    menu_thinking = "思考レベル (Thinking)",
    menu_resume = "セッション再開",
    menu_providers = "プロバイダーとローカルモデル",
    menu_cheatsheet = "キーボードショートカット一覧",
    menu_lang = "言語 / Language",
    menu_status = "エージェント状態",
    menu_reset_tui = "端末セッションを再起動",
    cheatsheet_title = "キーボードショートカット一覧",
    lang_picker_title = "言語選択",
    lang_auto = "自動（システム言語: %s）",
    lang_updated = "言語 -> %s",
    chat_intro = "_`/` で `/model`, `/thinking`, `/session`, `/lang`、`@` で `@buffer`, `@selection`, `@diagnostics`, `@diff` を指定できます。_",
    chat_you = "あなた",
    slash_model = "モデルを変更",
    slash_thinking = "思考レベルを変更",
    slash_session = "新規・過去のチャットセッション",
    slash_lang = "表示言語を変更",
    slash_clear = "現在の会話をクリア",
  },
  ko = {
    footer_select = " ⏎ 선택 · j/k · / 검색 · ? 단축키 · Esc ",
    footer_card = " q / Esc 닫기 ",
    menu_chat_open = "%s 사이드 채팅 열기",
    menu_chat_close = "%s 사이드 채팅 닫기",
    menu_cursor = "커서 AI (질문 또는 코드 수정)",
    menu_tui_open = "에이전트 TUI 열기",
    menu_tui_show = "에이전트 TUI 표시",
    menu_tui_hide = "에이전트 TUI 숨기기",
    menu_fim_pause = "인라인 자동완성 일시정지",
    menu_fim_enable = "인라인 자동완성 활성화",
    menu_model = "모델 변경",
    menu_thinking = "사고 깊이 (Thinking)",
    menu_resume = "세션 다시 시작",
    menu_providers = "제공자 및 로컬 모델",
    menu_cheatsheet = "키보드 단축키 요약표",
    menu_lang = "언어 / Language",
    menu_status = "에이전트 상태",
    menu_reset_tui = "터미널 세션 재시작",
    cheatsheet_title = "키보드 단축키 요약표",
    lang_picker_title = "언어 설정",
    lang_auto = "자동 (시스템 언어: %s)",
    lang_updated = "언어 -> %s",
    chat_intro = "_`/`를 입력해 `/model`, `/thinking`, `/session`, `/lang` 또는 `@`로 `@buffer`, `@selection`, `@diagnostics`, `@diff`를 사용하세요._",
    chat_you = "나",
    slash_model = "활성 모델 변경",
    slash_thinking = "사고 수준 변경",
    slash_session = "새 채팅 또는 이전 세션 복원",
    slash_lang = "인터페이스 언어 변경",
    slash_clear = "현재 대화 지우기",
  },
  fr = {
    footer_select = " ⏎ choisir · j/k · / filtrer · ? raccourcis · Esc ",
    footer_card = " q / Esc fermer ",
    menu_chat_open = "Ouvrir le chat latéral %s",
    menu_chat_close = "Fermer le chat latéral %s",
    menu_cursor = "IA sous le curseur (question ou édition)",
    menu_tui_open = "Ouvrir le terminal TUI",
    menu_tui_show = "Afficher le terminal TUI",
    menu_tui_hide = "Masquer le terminal TUI",
    menu_fim_pause = "Suspendre la complétion inline",
    menu_fim_enable = "Activer la complétion inline",
    menu_model = "Changer de modèle",
    menu_thinking = "Niveau de réflexion (Thinking)",
    menu_resume = "Reprendre une session",
    menu_providers = "Fournisseurs et modèles locaux",
    menu_cheatsheet = "Raccourcis clavier (Cheatsheet)",
    menu_lang = "Langue / Language",
    menu_status = "État de l'agent",
    menu_reset_tui = "Redémarrer le terminal",
    cheatsheet_title = "Raccourcis Clavier",
    lang_picker_title = "Langue",
    lang_auto = "Automatique (Langue système : %s)",
    lang_updated = "Langue -> %s",
    chat_intro = "_Tapez `/` pour `/model`, `/thinking`, `/session`, `/lang` ou `@` pour `@buffer`, `@selection`, `@diagnostics`, `@diff`._",
    chat_you = "Vous",
    slash_model = "Changer le modèle actif",
    slash_thinking = "Changer le niveau de réflexion",
    slash_session = "Nouvelle session ou reprendre",
    slash_lang = "Changer la langue",
    slash_clear = "Effacer la conversation",
  },
  de = {
    footer_select = " ⏎ wählen · j/k · / suchen · ? Tasten · Esc ",
    footer_card = " q / Esc schließen ",
    menu_chat_open = "Seiten-Chat %s öffnen",
    menu_chat_close = "Seiten-Chat %s schließen",
    menu_cursor = "KI am Cursor (Frage oder Code ändern)",
    menu_tui_open = "Agent-TUI öffnen",
    menu_tui_show = "Agent-TUI anzeigen",
    menu_tui_hide = "Agent-TUI ausblenden",
    menu_fim_pause = "Inline-Vervollständigung pausieren",
    menu_fim_enable = "Inline-Vervollständigung aktivieren",
    menu_model = "Modell wechseln",
    menu_thinking = "Denktiefe (Thinking)",
    menu_resume = "Sitzung fortsetzen",
    menu_providers = "Anbieter & lokale Modelle",
    menu_cheatsheet = "Tastenkürzel-Übersicht (Cheatsheet)",
    menu_lang = "Sprache / Language",
    menu_status = "Agent-Status",
    menu_reset_tui = "Terminal-Sitzung neu starten",
    cheatsheet_title = "Tastenkürzel-Übersicht",
    lang_picker_title = "Sprache",
    lang_auto = "Automatisch (Systemsprache: %s)",
    lang_updated = "Sprache -> %s",
    chat_intro = "_Tippe `/` für `/model`, `/thinking`, `/session`, `/lang` oder `@` für `@buffer`, `@selection`, `@diagnostics`, `@diff`._",
    chat_you = "Du",
    slash_model = "Aktives Modell wechseln",
    slash_thinking = "Denktiefe ändern",
    slash_session = "Neue oder gespeicherte Sitzung",
    slash_lang = "Sprache ändern",
    slash_clear = "Verlauf leeren",
  },
  it = {
    footer_select = " ⏎ scegli · j/k · / cerca · ? scorciatoie · Esc ",
    footer_card = " q / Esc chiudi ",
    menu_chat_open = "Apri chat laterale %s",
    menu_chat_close = "Chiudi chat laterale %s",
    menu_cursor = "IA al cursore (domanda o modifica)",
    menu_tui_open = "Apri terminale TUI",
    menu_tui_show = "Mostra terminale TUI",
    menu_tui_hide = "Nascondi terminale TUI",
    menu_fim_pause = "Pausa completamento inline",
    menu_fim_enable = "Attiva completamento inline",
    menu_model = "Cambia modello",
    menu_thinking = "Livello di thinking",
    menu_resume = "Riprendi sessione",
    menu_providers = "Provider e modelli locali",
    menu_cheatsheet = "Scorciatoie da tastiera (Cheatsheet)",
    menu_lang = "Lingua / Language",
    menu_status = "Stato agente",
    menu_reset_tui = "Riavvia sessione terminale",
    cheatsheet_title = "Scorciatoie da Tastiera",
    lang_picker_title = "Lingua",
    lang_auto = "Automatico (Lingua di sistema: %s)",
    lang_updated = "Lingua -> %s",
    chat_intro = "_Digita `/` per `/model`, `/thinking`, `/session`, `/lang` o `@` per `@buffer`, `@selection`, `@diagnostics`, `@diff`._",
    chat_you = "Tu",
    slash_model = "Cambia modello attivo",
    slash_thinking = "Cambia livello di thinking",
    slash_session = "Nuova o riprendi sessione",
    slash_lang = "Cambia lingua interfaccia",
    slash_clear = "Pulisci conversazione",
  },
  ru = {
    footer_select = " ⏎ выбрать · j/k · / поиск · ? клавиши · Esc ",
    footer_card = " q / Esc закрыть ",
    menu_chat_open = "Открыть боковой чат %s",
    menu_chat_close = "Закрыть боковой чат %s",
    menu_cursor = "ИИ у курсора (вопрос или правка кода)",
    menu_tui_open = "Открыть терминал TUI",
    menu_tui_show = "Показать терминал TUI",
    menu_tui_hide = "Скрыть терминал TUI",
    menu_fim_pause = "Пауза автодополнения",
    menu_fim_enable = "Включить автодополнение",
    menu_model = "Сменить модель",
    menu_thinking = "Уровень размышления (Thinking)",
    menu_resume = "Возобновить сессию",
    menu_providers = "Провайдеры и локальные модели",
    menu_cheatsheet = "Горячие клавиши (Cheatsheet)",
    menu_lang = "Язык / Language",
    menu_status = "Статус агента",
    menu_reset_tui = "Перезапустить терминал",
    cheatsheet_title = "Горячие Клавиши",
    lang_picker_title = "Язык интерфейса",
    lang_auto = "Авто (Язык системы: %s)",
    lang_updated = "Язык -> %s",
    chat_intro = "_Введите `/` для `/model`, `/thinking`, `/session`, `/lang` или `@` для `@buffer`, `@selection`, `@diagnostics`, `@diff`._",
    chat_you = "Вы",
    slash_model = "Сменить активную модель",
    slash_thinking = "Изменить уровень thinking",
    slash_session = "Новая или сохранённая сессия",
    slash_lang = "Сменить язык интерфейса",
    slash_clear = "Очистить текущий диалог",
  },
}

function M.languages()
  return vim.deepcopy(LANGUAGES)
end

--- Detect ISO 639-1 language code from system locale string or OS environment.
--- @param locale_override string|nil
--- @return string
function M.detect_system_lang(locale_override)
  local candidates = {}
  if locale_override and locale_override ~= "" then
    table.insert(candidates, locale_override)
  else
    for _, v in ipairs({
      vim.env.LC_ALL,
      vim.env.LC_MESSAGES,
      vim.env.LANG,
      vim.env.LANGUAGE,
      vim.v.lang,
    }) do
      if v and v ~= "" then
        table.insert(candidates, v)
      end
    end
  end

  for _, raw in ipairs(candidates) do
    local first_entry = tostring(raw):match("^([^:]+)") or tostring(raw)
    local lower = first_entry:lower()
    if lower ~= "c" and not lower:match("^c%.") and not lower:match("^posix") then
      local code = lower:match("^([a-z][a-z])")
      if code and SUPPORTED[code] then
        return code
      end
    end
  end
  return "en"
end

--- Active language code (`"es"`, `"en"`, `"pt"`, `"zh"`, ...).
--- @return string
function M.current()
  local saved = state.get("lang")
  if saved and saved ~= "" and saved ~= "auto" and SUPPORTED[saved] then
    return saved
  end
  local cfg_lang = config.current and config.current.lang
  if cfg_lang and cfg_lang ~= "" and cfg_lang ~= "auto" and SUPPORTED[cfg_lang] then
    return cfg_lang
  end
  return M.detect_system_lang()
end

function M.current_label()
  local code = M.current()
  return (SUPPORTED[code] and SUPPORTED[code].name) or code
end

--- Set and persist active UI language (`"auto"` restores OS auto-detection).
--- @param code string|nil
function M.set_lang(code)
  if not code or code == "" or code == "auto" then
    state.set("lang", nil)
  elseif SUPPORTED[code] then
    state.set("lang", code)
  else
    return false
  end

  if package.loaded["pi_agent.keys"] then
    pcall(function()
      require("pi_agent.keys").setup()
    end)
  end
  if package.loaded["pi_agent.chat"] then
    pcall(function()
      require("pi_agent.chat").refresh_header()
    end)
  end
  return true
end

local PHASE_UX_I18N = {
  en = {
    spinner_thinking = "Thinking...",
    key_visual_menu = "Selection actions menu",
    key_explain = "Explain selected code",
    key_refactor = "Refactor selected code",
    key_abort = "Abort active AI generation",
    menu_abort = "Abort active generation",
    cs_abort = "Flush typewriter (<Esc>) / Abort generation (:PiAbort)",
  },
  es = {
    spinner_thinking = "Pensando...",
    key_visual_menu = "Menú de acciones sobre selección",
    key_explain = "Explicar código seleccionado",
    key_refactor = "Refactorizar código seleccionado",
    key_abort = "Abortar generación activa",
    menu_abort = "Abortar generación activa",
    cs_abort = "Volcar tipeo (<Esc>) / Abortar generación (:PiAbort)",
  },
  pt = {
    spinner_thinking = "Pensando...",
    key_visual_menu = "Menu de ações da seleção",
    key_explain = "Explicar código selecionado",
    key_refactor = "Refatorar código selecionado",
    key_abort = "Abortar geração ativa",
    menu_abort = "Abortar geração ativa",
    cs_abort = "Completar digitação (<Esc>) / Abortar (:PiAbort)",
  },
  zh = {
    spinner_thinking = "思考中...",
    key_visual_menu = "选区操作菜单",
    key_explain = "解释选中代码",
    key_refactor = "重构选中代码",
    key_abort = "中止当前生成",
    menu_abort = "中止当前生成",
    cs_abort = "立即输出动画 (<Esc>) / 中止生成 (:PiAbort)",
  },
  ja = {
    spinner_thinking = "思考中...",
    key_visual_menu = "選択範囲アクションメニュー",
    key_explain = "選択コードを解説",
    key_refactor = "選択コードをリファクタリング",
    key_abort = "生成を中止",
    menu_abort = "生成を中止",
    cs_abort = "即時出力 (<Esc>) / 生成中止 (:PiAbort)",
  },
  ko = {
    spinner_thinking = "생각 중...",
    key_visual_menu = "선택 영역 작업 메뉴",
    key_explain = "선택한 코드 설명",
    key_refactor = "선택한 코드 리팩터링",
    key_abort = "활성 생성 중단",
    menu_abort = "활성 생성 중단",
    cs_abort = "즉시 출력 (<Esc>) / 생성 중단 (:PiAbort)",
  },
  fr = {
    spinner_thinking = "Réflexion...",
    key_visual_menu = "Menu d'actions sur la sélection",
    key_explain = "Expliquer le code sélectionné",
    key_refactor = "Refactoriser le code sélectionné",
    key_abort = "Interrompre la génération",
    menu_abort = "Interrompre la génération",
    cs_abort = "Terminer la frappe (<Esc>) / Interrompre (:PiAbort)",
  },
  de = {
    spinner_thinking = "Denke nach...",
    key_visual_menu = "Auswahl-Aktionsmenü",
    key_explain = "Ausgewählten Code erklären",
    key_refactor = "Ausgewählten Code refaktorieren",
    key_abort = "Aktive Generierung abbrechen",
    menu_abort = "Aktive Generierung abbrechen",
    cs_abort = "Sofort ausgeben (<Esc>) / Abbrechen (:PiAbort)",
  },
  it = {
    spinner_thinking = "Elaborazione...",
    key_visual_menu = "Menu azioni selezione",
    key_explain = "Spiega codice selezionato",
    key_refactor = "Refactoring codice selezionato",
    key_abort = "Interrompi generazione attiva",
    menu_abort = "Interrompi generazione attiva",
    cs_abort = "Completa scrittura (<Esc>) / Interrompi (:PiAbort)",
  },
  ru = {
    spinner_thinking = "Думаю...",
    key_visual_menu = "Меню действий с выделением",
    key_explain = "Объяснить выделенный код",
    key_refactor = "Рефакторинг выделенного кода",
    key_abort = "Прервать генерацию",
    menu_abort = "Прервать генерацию",
    cs_abort = "Мгновенный вывод (<Esc>) / Прервать (:PiAbort)",
  },
}

for code, extra in pairs(PHASE_UX_I18N) do
  if DICT[code] then
    for k, v in pairs(extra) do
      DICT[code][k] = v
    end
  end
end

--- Translate `key` into the current active language (falling back to English).
--- @param key string
--- @return string
function M.t(key, ...)
  local lang = M.current()
  local tbl = DICT[lang] or DICT.en
  local template = tbl[key] or DICT.en[key] or key
  if select("#", ...) > 0 then
    local ok, formatted = pcall(string.format, template, ...)
    if ok then
      return formatted
    end
  end
  return template
end

--- Open the interactive floating language picker.
--- @param on_selected fun(code: string)|nil
function M.select_language(on_selected)
  local ui = require("pi_agent.ui")
  local saved = state.get("lang")
  local sys_code = M.detect_system_lang()
  local sys_name = (SUPPORTED[sys_code] and SUPPORTED[sys_code].name) or sys_code

  local items = {
    {
      code = "auto",
      label = M.t("lang_auto", sys_name),
      icon = "default",
      hint = sys_code,
      active = (not saved or saved == "auto"),
    },
  }

  for _, l in ipairs(LANGUAGES) do
    table.insert(items, {
      code = l.code,
      label = l.name,
      icon = "lang",
      hint = l.hint .. " (" .. l.code .. ")",
      active = (saved == l.code),
    })
  end

  ui.select(items, {
    title = M.t("lang_picker_title"),
    icon = "lang",
  }, function(choice)
    if not choice then
      return
    end
    M.set_lang(choice.code)
    ui.echo("check", M.t("lang_updated", M.current_label()), "PiAgentActive")
    if on_selected then
      on_selected(M.current())
    end
  end)
end

return M
