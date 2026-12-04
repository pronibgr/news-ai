local M = {
    id = "telegram_control",
    name = "Telegram Control",
    version = "1.0.0",
    author = "NewsAI",
    description = "Полный удаленный контроль бота через Telegram: уведомления об объявлениях, админах, проверках, упоминаниях и вылетах, статистика по дням, скриншоты F8, смена ИИ и закрытие игры.",
    icon_kind = "telegram",
    icon_url = ""
}

local ctx = nil
local cfg = nil
local state = {
    tab = 1,
    running = false,
    starting = false,
    poll_inflight = false,
    poll_gen = 0,
    update_offset = 0,
    next_poll_at = 0,
    last_error = "",
    bot_username = "",
    await_input = nil,
    pending_quit_at = nil,
    auto_start_at = nil,
    auto_retry_count = 0,
    kb_sent_session = false,
    show_token = false,
    ui_synced = false
}

local bufs = {}

local DEFAULT_TEMPLATES = {
    ad = "📰 Новое объявление от {author}\n📝 Текст: {raw}\n🤖 ИИ ({model}): {ai}",
    admin_msg = "🛡 Сообщение от администратора:\n{text}",
    admin_check = "⚠️ ПОДОЗРЕНИЕ НА ПРОВЕРКУ ({reason})!\n{text}",
    mention = "💬 Упоминание в чате ({matched}):\n{text}",
    nearby_chat = "🗣 Чат рядом с игроком:\n{text}",
    reward = "🎁 Награда / достижение:\n{text}",
    error = "❌ Ошибка бота (код {code}):\n{error}",
    anti_admin = "🚨 СРАБОТАЛ АНТИ-АДМИН ({mode})!\nИсточник: {source}\n{text}",
    crash = "💥 Скрипт экстренно завершил работу (возможен вылет/краш)!",
    disconnect = "🔌 Потеряно соединение с сервером!\n{text}"
}

local TEMPLATE_ITEMS = {
    { key = "ad",          cfg_key = "notify_ad",          label = "Пришедшее объявление",        vars = "{author}, {raw}, {ai}, {model}" },
    { key = "admin_msg",   cfg_key = "notify_admin_msg",   label = "Сообщение от администратора", vars = "{text}, {source}" },
    { key = "admin_check", cfg_key = "notify_admin_check", label = "Подозрение на проверку",      vars = "{reason}, {text}, {source}" },
    { key = "mention",     cfg_key = "notify_mention",     label = "Упоминание в чате (@id/@ник)",vars = "{matched}, {text}, {nick}, {id}" },
    { key = "nearby_chat", cfg_key = "notify_nearby_chat", label = "Сообщения рядом в чате",      vars = "{text}, {nick}" },
    { key = "reward",      cfg_key = "notify_reward",      label = "Награды и достижения",        vars = "{text}" },
    { key = "error",       cfg_key = "notify_error",       label = "Ошибки бота и таймауты",      vars = "{code}, {error}, {model}" },
    { key = "anti_admin",  cfg_key = "notify_anti_admin",  label = "Срабатывание Анти-Админ",     vars = "{mode}, {source}, {text}" },
    { key = "crash",       cfg_key = "notify_crash",       label = "Вылет / завершение скрипта",  vars = "{nick}, {server}" },
    { key = "disconnect",  cfg_key = "notify_disconnect",  label = "Потеря соединения с сервером",vars = "{text}, {reason}, {nick}" }
}

local function default_cfg()
    local tpls = {}
    for k, v in pairs(DEFAULT_TEMPLATES) do tpls[k] = v end
    return {
        bot_token = "",
        owner_chat_id = "",
        owner_label = "",
        auto_start = true,
        use_script_proxy = false,
        notifications_enabled = true,
        notify_ad = true,
        notify_admin_msg = true,
        notify_admin_check = true,
        notify_mention = true,
        notify_nearby_chat = true,
        notify_reward = true,
        notify_error = true,
        notify_anti_admin = true,
        notify_crash = true,
        notify_disconnect = true,
        extra_settings = false,
        templates = tpls,
        allow_pause = true,
        allow_screenshot = true,
        allow_ai_edit = true,
        allow_quit = true
    }
end

local function ensure_bufs()
    if not ctx or state.ui_synced then return end
    local imgui = ctx.imgui
    local ffi = ctx.ffi
    bufs.token = imgui.new.char[256](cfg.bot_token or "")
    bufs.tpl = {}
    for _, it in ipairs(TEMPLATE_ITEMS) do
        local val = (cfg.templates and cfg.templates[it.key]) or DEFAULT_TEMPLATES[it.key]
        bufs.tpl[it.key] = imgui.new.char[1024](val)
    end
    state.ui_synced = true
    local _ = ffi
end

local function save_cfg()
    if ctx then ctx.save_config(cfg) end
end

local function tg_http_opts(timeout_sec)
    local opts = { timeout = timeout_sec or 18 }
    if cfg.use_script_proxy then
        opts.force_proxy = true
    else
        opts.bypass_proxy = true
    end
    return opts
end

local function tg_api(method, payload_tbl, on_done, timeout_sec)
    local tok = tostring(cfg.bot_token or ""):match("^%s*(.-)%s*$")
    if tok == "" then
        if on_done then on_done(false, 0, nil, "missing_token") end
        return
    end
    local url = "https://api.telegram.org/bot" .. tok .. "/" .. method
    local body = payload_tbl and ctx.json_encode(payload_tbl) or "{}"
    ctx.http.request("POST", url, body, function(ok, code, data, raw)
        if ok and type(data) == "table" and data.ok == true then
            if on_done then on_done(true, code, data.result, nil) end
        else
            local desc = raw
            if type(data) == "table" and data.description then
                desc = tostring(data.description)
            end
            if on_done then on_done(false, code, data, tostring(desc or "tg_error")) end
        end
    end, nil, tg_http_opts(timeout_sec))
end

local function format_money(n)
    local neg = (tonumber(n) or 0) < 0
    local abs_n = math.abs(math.floor(tonumber(n) or 0))
    local s = tostring(abs_n)
    local pos = #s % 3
    if pos == 0 then pos = 3 end
    local res = s:sub(1, pos)
    for i = pos + 1, #s, 3 do
        res = res .. "," .. s:sub(i, i + 2)
    end
    return (neg and "-$" or "$") .. res
end

local function render_template(tpl, vars)
    local s = tostring(tpl or "")
    s = s:gsub("{(%w+)}", function(k)
        if vars[k] ~= nil then return tostring(vars[k]) end
        return ""
    end)
    return s
end

local BOTTOM_REPLY_KB = {
    keyboard = {
        { { text = "🏠 Меню" }, { text = "📊 Статистика" } }
    },
    resize_keyboard = true,
    is_persistent = true
}

local function send_tg_text(chat_id, text, reply_markup, on_done)
    if not chat_id or tostring(chat_id) == "" then return end
    local payload = {
        chat_id = tostring(chat_id),
        text = tostring(text or ""),
        disable_web_page_preview = true
    }
    if reply_markup then
        payload.reply_markup = reply_markup
    end
    tg_api("sendMessage", payload, on_done, 15)
end

local function edit_tg_text(chat_id, msg_id, text, reply_markup)
    local payload = {
        chat_id = tostring(chat_id),
        message_id = msg_id,
        text = tostring(text or ""),
        disable_web_page_preview = true
    }
    if reply_markup then
        payload.reply_markup = reply_markup
    end
    tg_api("editMessageText", payload, function(ok)
        if not ok then
            send_tg_text(chat_id, text, reply_markup)
        end
    end, 15)
end

local function build_main_menu_view()
    local bs = ctx.get_bot_state() or {}
    local st = ctx.get_stats() or {}
    local sess = st.session or {}

    local status_str = "⏸ На паузе"
    if bs.is_paused_by_aa then
        status_str = "🚨 Пауза (Анти-Админ)"
    elseif bs.script_enabled then
        status_str = bs.auto_catch and "▶️ Активен (AUTO)" or "▶️ Активен (MANUAL)"
    end

    local api_lbl = (bs.ai_api_type == "openai")
        and ("OpenAI (" .. tostring(bs.openai_model or "-") .. ")")
        or ("Gemini (" .. tostring(bs.model or "-") .. ")")

    local text = table.concat({
        "🤖 NewsAI — Панель управления",
        "",
        string.format("👤 Игрок: %s [%s]", tostring(bs.my_nick or "?"), tostring(bs.my_id or "?")),
        string.format("📡 Статус: %s", status_str),
        string.format("🧠 ИИ: %s", api_lbl),
        string.format("💰 Наличные: %s · В час: %s", format_money(bs.cash), format_money(bs.per_hour)),
        string.format("📰 Сессия: ✅ %d  |  ❌ %d  |  💵 %s",
            tonumber(sess.published) or 0, tonumber(sess.rejected) or 0, format_money(sess.net_profit))
    }, "\n")

    local rows = {}
    if cfg.allow_pause then
        local pause_btn = bs.script_enabled
            and { text = "⏸ Пауза бота", callback_data = "act:pause" }
            or  { text = "▶️ Запустить бота", callback_data = "act:resume" }
        local catch_btn = {
            text = bs.auto_catch and "⚡ Ловля: ВКЛ" or "⚡ Ловля: ВЫКЛ",
            callback_data = "act:toggle_catch"
        }
        table.insert(rows, { pause_btn, catch_btn })
    end

    local row2 = { { text = "📊 Статистика", callback_data = "nav:stats:0" } }
    if cfg.allow_screenshot then
        table.insert(row2, { text = "📸 Скриншот", callback_data = "act:screen" })
    end
    table.insert(rows, row2)

    local row3 = {}
    if cfg.allow_ai_edit then
        table.insert(row3, { text = "🧠 Настройка ИИ", callback_data = "nav:ai" })
    end
    table.insert(row3, { text = "🔄 Обновить", callback_data = "nav:menu" })
    table.insert(rows, row3)

    if cfg.allow_quit then
        table.insert(rows, { { text = "🛑 Закрыть игру", callback_data = "nav:quit_ask" } })
    end

    return text, { inline_keyboard = rows }
end

local function build_stats_view(day_offset)
    local st = ctx.get_stats() or {}
    local days = st.days or {}
    local n = #days
    local idx = math.max(1, n - (tonumber(day_offset) or 0))
    local d = days[idx]

    local lines = { "📊 Статистика NewsAI" }
    if d then
        table.insert(lines, "📅 Период: " .. tostring(d.label or d.key))
        table.insert(lines, "")
        table.insert(lines, "✅ Опубликовано: " .. tostring(d.published or 0))
        table.insert(lines, "❌ Отклонено: " .. tostring(d.rejected or 0))
        table.insert(lines, "💵 Наличные: " .. format_money(d.cash_earned))
        table.insert(lines, "🏦 Банк / ЗП: " .. format_money(d.bank_earned))
        table.insert(lines, "💸 Расходы: " .. format_money(d.spent))
        table.insert(lines, "📈 Чистая прибыль: " .. format_money(d.net_profit))
    else
        table.insert(lines, "Нет данных за выбранный день.")
    end

    local day_btns = {}
    local count = math.min(4, n)
    for off = 0, count - 1 do
        local di = days[n - off]
        if di then
            local lbl = (off == 0 and "Сегодня") or (off == 1 and "Вчера") or tostring(di.short or di.key)
            if off == (tonumber(day_offset) or 0) then
                lbl = "• " .. lbl .. " •"
            end
            table.insert(day_btns, { text = lbl, callback_data = "nav:stats:" .. tostring(off) })
        end
    end

    local rows = {}
    if #day_btns > 0 then table.insert(rows, day_btns) end
    table.insert(rows, {
        { text = "🔄 Обновить", callback_data = "nav:stats:" .. tostring(day_offset or 0) },
        { text = "◀️ Меню", callback_data = "nav:menu" }
    })

    return table.concat(lines, "\n"), { inline_keyboard = rows }
end

local function build_ai_view()
    local bs = ctx.get_bot_state() or {}
    local is_oai = (bs.ai_api_type == "openai")
    local lines = {
        "🧠 Настройка ИИ на горячую",
        "",
        "Тип API: " .. (is_oai and "OpenAI-совместимый" or "Google Gemini"),
        "Модель: " .. tostring(is_oai and bs.openai_model or bs.model),
        "Токен: " .. tostring(is_oai and bs.openai_key_masked or bs.gemini_key_masked),
        "URL: " .. (is_oai
            and ((bs.openai_url_mode == "custom") and tostring(bs.openai_custom_url or "-") or "api.openai.com (стандарт)")
            or "generativelanguage.googleapis.com")
    }

    local kb = {
        { { text = is_oai and "Переключить на Gemini" or "Переключить на OpenAI", callback_data = "ai:toggle_type" } },
        {
            { text = "🔑 Сменить токен", callback_data = "ai:ask_key" },
            { text = "📦 Сменить модель", callback_data = "ai:ask_model" }
        },
        {
            { text = "🔗 Сменить API URL", callback_data = "ai:ask_url" },
            { text = "◀️ Назад", callback_data = "nav:menu" }
        }
    }
    return table.concat(lines, "\n"), { inline_keyboard = kb }
end

local function handle_screenshot(chat_id)
    if not cfg.allow_screenshot then
        send_tg_text(chat_id, "⛔ Отправка скриншотов отключена в настройках плагина.")
        return
    end
    send_tg_text(chat_id, "📸 Делаю скриншот (F8)...")
    ctx.take_screenshot(function(ok, path_or_err)
        if not ok or not path_or_err then
            send_tg_text(chat_id, "❌ Не удалось сделать скриншот: " .. tostring(path_or_err or "unknown"))
            return
        end
        local tok = tostring(cfg.bot_token or ""):match("^%s*(.-)%s*$")
        if tok == "" then return end
        local url = "https://api.telegram.org/bot" .. tok .. "/sendPhoto"
        local opts = tg_http_opts(30)
        opts.multipart = {
            { name = "chat_id", value = tostring(chat_id) },
            { name = "caption", value = "📸 Скриншот из игры (" .. os.date("%H:%M:%S") .. ")" },
            { name = "photo", file = path_or_err }
        }
        ctx.http.request("POST", url, nil, function(mok, mcode, mdata, mraw)
            pcall(os.remove, path_or_err)
            if not mok or type(mdata) ~= "table" or mdata.ok ~= true then
                send_tg_text(chat_id, "❌ Ошибка отправки фото (" .. tostring(mcode) .. "): " .. tostring(mraw))
            end
        end, nil, opts)
    end)
end

local function handle_callback_query(cq)
    local chat_id = cq.message and cq.message.chat and tostring(cq.message.chat.id) or ""
    local msg_id = cq.message and cq.message.message_id
    local data = tostring(cq.data or "")

    tg_api("answerCallbackQuery", { callback_query_id = cq.id })

    if cfg.owner_chat_id == "" or chat_id ~= tostring(cfg.owner_chat_id) then
        return
    end

    state.await_input = nil

    if data == "nav:menu" then
        local txt, kb = build_main_menu_view()
        edit_tg_text(chat_id, msg_id, txt, kb)
    elseif data:find("^nav:stats:") then
        local off = tonumber(data:match("^nav:stats:(%d+)")) or 0
        local txt, kb = build_stats_view(off)
        edit_tg_text(chat_id, msg_id, txt, kb)
    elseif data == "nav:ai" then
        if not cfg.allow_ai_edit then return end
        local txt, kb = build_ai_view()
        edit_tg_text(chat_id, msg_id, txt, kb)
    elseif data == "act:pause" and cfg.allow_pause then
        ctx.set_bot_state({ script_enabled = false })
        local txt, kb = build_main_menu_view()
        edit_tg_text(chat_id, msg_id, txt, kb)
    elseif data == "act:resume" and cfg.allow_pause then
        ctx.set_bot_state({ script_enabled = true, anti_admin_reset = true })
        local txt, kb = build_main_menu_view()
        edit_tg_text(chat_id, msg_id, txt, kb)
    elseif data == "act:toggle_catch" and cfg.allow_pause then
        local bs = ctx.get_bot_state() or {}
        ctx.set_bot_state({ auto_catch = not bs.auto_catch })
        local txt, kb = build_main_menu_view()
        edit_tg_text(chat_id, msg_id, txt, kb)
    elseif data == "act:screen" then
        handle_screenshot(chat_id)
    elseif data == "ai:toggle_type" and cfg.allow_ai_edit then
        local bs = ctx.get_bot_state() or {}
        local next_type = (bs.ai_api_type == "openai") and "gemini" or "openai"
        ctx.set_bot_state({ ai_api_type = next_type })
        local txt, kb = build_ai_view()
        edit_tg_text(chat_id, msg_id, txt, kb)
    elseif data == "ai:ask_key" and cfg.allow_ai_edit then
        state.await_input = "ai_key"
        local bs = ctx.get_bot_state() or {}
        local hint = (bs.ai_api_type == "openai") and "OpenAI" or "Gemini"
        send_tg_text(chat_id, "🔑 Отправьте новый API ключ для " .. hint .. " ответным сообщением:", {
            inline_keyboard = { { { text = "❌ Отмена", callback_data = "ai:cancel_input" } } }
        })
    elseif data == "ai:ask_model" and cfg.allow_ai_edit then
        state.await_input = "ai_model"
        send_tg_text(chat_id, "📦 Отправьте точное название модели (например gemini-3.5-flash-lite или gpt-4o-mini):", {
            inline_keyboard = { { { text = "❌ Отмена", callback_data = "ai:cancel_input" } } }
        })
    elseif data == "ai:ask_url" and cfg.allow_ai_edit then
        state.await_input = "ai_url"
        send_tg_text(chat_id, "🔗 Отправьте новую API ссылку (для OpenAI-совместимого API) или слово default для сброса:", {
            inline_keyboard = { { { text = "❌ Отмена", callback_data = "ai:cancel_input" } } }
        })
    elseif data == "ai:cancel_input" then
        state.await_input = nil
        local txt, kb = build_ai_view()
        edit_tg_text(chat_id, msg_id, txt, kb)
    elseif data == "nav:quit_ask" and cfg.allow_quit then
        edit_tg_text(chat_id, msg_id, "⚠️ Вы уверены, что хотите полностью закрыть игру (GTA SA / SAMP)?", {
            inline_keyboard = {
                { { text = "✅ Да, закрыть игру", callback_data = "act:quit_confirm" } },
                { { text = "❌ Отмена", callback_data = "nav:menu" } }
            }
        })
    elseif data == "act:quit_confirm" and cfg.allow_quit then
        edit_tg_text(chat_id, msg_id, "🛑 Команда принята. Закрываю игру...", nil)
        state.pending_quit_at = os.clock() + 0.8
    end
end

local function handle_text_message(msg)
    local chat_id = msg.chat and tostring(msg.chat.id) or ""
    local text = tostring(msg.text or ""):match("^%s*(.-)%s*$")
    if chat_id == "" or text == "" then return end

    if text == "/start" then
        if cfg.owner_chat_id == "" then
            cfg.owner_chat_id = chat_id
            local from = msg.from or {}
            local uname = from.username and ("@" .. tostring(from.username)) or tostring(from.first_name or chat_id)
            cfg.owner_label = uname
            save_cfg()
            ctx.toast("Telegram Control", "Владелец привязан: " .. uname, { kind = "success", duration = 5.0 })
            send_tg_text(chat_id, "✅ Бот успешно привязан к вашему аккаунту!", BOTTOM_REPLY_KB)
            local mtxt, mkb = build_main_menu_view()
            send_tg_text(chat_id, mtxt, mkb)
            return
        elseif chat_id ~= tostring(cfg.owner_chat_id) then
            send_tg_text(chat_id, "⛔ Бот уже привязан к другому владельцу.")
            return
        else
            state.await_input = nil
            state.kb_sent_session = true
            local mtxt, mkb = build_main_menu_view()
            send_tg_text(chat_id, mtxt, mkb)
            return
        end
    end

    if cfg.owner_chat_id == "" then
        send_tg_text(chat_id, "Напишите /start для привязки бота.")
        return
    end
    if chat_id ~= tostring(cfg.owner_chat_id) then
        send_tg_text(chat_id, "⛔ Доступ запрещен.")
        return
    end

    if state.await_input and not text:find("^/") then
        local mode = state.await_input
        state.await_input = nil
        local bs = ctx.get_bot_state() or {}
        if mode == "ai_key" then
            if bs.ai_api_type == "openai" then
                ctx.set_bot_state({ openai_api_key = text })
            else
                ctx.set_bot_state({ api_key = text })
            end
            send_tg_text(chat_id, "✅ API токен обновлен на горячую!")
        elseif mode == "ai_model" then
            if bs.ai_api_type == "openai" then
                ctx.set_bot_state({ openai_model = text })
            else
                ctx.set_bot_state({ model = text })
            end
            send_tg_text(chat_id, "✅ Модель изменена на: " .. text)
        elseif mode == "ai_url" then
            if text:lower() == "default" then
                ctx.set_bot_state({ openai_url_mode = "default" })
                send_tg_text(chat_id, "✅ Восстановлена стандартная OpenAI ссылка.")
            else
                ctx.set_bot_state({ ai_api_type = "openai", openai_url_mode = "custom", openai_custom_url = text })
                send_tg_text(chat_id, "✅ API ссылка обновлена: " .. text)
            end
        end
        local atxt, akb = build_ai_view()
        send_tg_text(chat_id, atxt, akb)
        return
    end

    local cmd = text:lower():match("^(/[%w_]+)") or text:lower()
    if cmd == "/menu" or cmd == "/status" or cmd == "/kb" or text == "🏠 Меню" or cmd == "меню" then
        if cmd == "/kb" then
            state.kb_sent_session = true
            send_tg_text(chat_id, "✅ Нижняя клавиатура включена.", BOTTOM_REPLY_KB)
        end
        local txt, kb = build_main_menu_view()
        send_tg_text(chat_id, txt, kb)
    elseif cmd == "/stats" or text == "📊 Статистика" or cmd == "статистика" then
        local txt, kb = build_stats_view(0)
        send_tg_text(chat_id, txt, kb)
    elseif cmd == "/pause" and cfg.allow_pause then
        ctx.set_bot_state({ script_enabled = false })
        send_tg_text(chat_id, "⏸ Бот поставлен на паузу.")
    elseif cmd == "/resume" and cfg.allow_pause then
        ctx.set_bot_state({ script_enabled = true, anti_admin_reset = true })
        send_tg_text(chat_id, "▶️ Бот снят с паузы!")
    elseif cmd == "/screen" then
        handle_screenshot(chat_id)
    elseif cmd == "/ai" and cfg.allow_ai_edit then
        local txt, kb = build_ai_view()
        send_tg_text(chat_id, txt, kb)
    elseif cmd == "/quit" and cfg.allow_quit then
        send_tg_text(chat_id, "⚠️ Вы уверены, что хотите закрыть игру?", {
            inline_keyboard = {
                { { text = "✅ Да, закрыть игру", callback_data = "act:quit_confirm" } },
                { { text = "❌ Отмена", callback_data = "nav:menu" } }
            }
        })
    else
        local txt, kb = build_main_menu_view()
        send_tg_text(chat_id, txt, kb)
    end
end

local function poll_once()
    if not state.running or state.poll_inflight then return end
    local gen = state.poll_gen
    state.poll_inflight = true

    tg_api("getUpdates", {
        offset = state.update_offset,
        timeout = 20,
        allowed_updates = { "message", "callback_query" }
    }, function(ok, code, result, err)
        if gen ~= state.poll_gen then return end
        state.poll_inflight = false
        if not state.running then return end

        if ok and type(result) == "table" then
            state.last_error = ""
            for _, upd in ipairs(result) do
                if type(upd) == "table" and tonumber(upd.update_id) then
                    state.update_offset = math.max(state.update_offset, tonumber(upd.update_id) + 1)
                    if upd.callback_query then
                        handle_callback_query(upd.callback_query)
                    elseif upd.message then
                        handle_text_message(upd.message)
                    end
                end
            end
            state.next_poll_at = os.clock() + 0.1
        else
            state.last_error = tostring(err or ("HTTP " .. tostring(code)))
            state.next_poll_at = os.clock() + 3.0
        end
    end, 26)
end

local function stop_bot()
    state.running = false
    state.starting = false
    state.poll_inflight = false
    state.poll_gen = state.poll_gen + 1
    state.await_input = nil
end

local function start_bot(is_auto)
    local tok = tostring(cfg.bot_token or ""):match("^%s*(.-)%s*$")
    if tok == "" then
        state.last_error = "Укажите токен Telegram бота"
        if not is_auto then
            ctx.toast("Telegram Control", "Сначала введите токен бота.", { kind = "warn", duration = 4.0 })
        end
        return
    end
    if state.starting or state.running then return end
    state.starting = true
    state.last_error = ""
    local gen = state.poll_gen + 1
    state.poll_gen = gen

    tg_api("getMe", nil, function(ok, code, res, err)
        if gen ~= state.poll_gen then return end
        state.starting = false
        if ok and type(res) == "table" then
            state.bot_username = tostring(res.username or "")
            state.running = true
            state.auto_retry_count = 0
            state.next_poll_at = os.clock() + 0.1
            state.last_error = ""
            if cfg.owner_chat_id == "" then
                ctx.chat_log(0x22C55E, "[NewsAI] Telegram бот @%s успешно инициализирован! Напишите ему /start.", state.bot_username)
                ctx.toast("Telegram Бот инициализирован", "Перейдите к @" .. state.bot_username .. " и отправьте /start для привязки.", {
                    kind = "success",
                    duration = 8.0
                })
            else
                ctx.chat_log(0x22C55E, "[NewsAI] Telegram бот @%s успешно инициализирован и запущен!", state.bot_username)
                ctx.toast("Telegram Бот инициализирован", "@" .. state.bot_username .. " успешно запущен (" .. tostring(cfg.owner_label or cfg.owner_chat_id) .. ").", {
                    kind = "success",
                    duration = 4.5
                })
            end
        else
            state.last_error = "Ошибка запуска (" .. tostring(code) .. "): " .. tostring(err)
            if is_auto and (state.auto_retry_count or 0) < 3 then
                state.auto_retry_count = (state.auto_retry_count or 0) + 1
                state.auto_start_at = os.clock() + 6.0
            else
                ctx.toast("Ошибка запуска TG", state.last_error, { kind = "error", duration = 5.5 })
            end
        end
    end, 15)
end

local function send_notification(key, vars)
    if not state.running or not cfg.notifications_enabled then return end
    if cfg.owner_chat_id == "" then return end

    local cfg_key = nil
    for _, it in ipairs(TEMPLATE_ITEMS) do
        if it.key == key then cfg_key = it.cfg_key; break end
    end
    if cfg_key and not cfg[cfg_key] then return end

    local tpl = (cfg.templates and cfg.templates[key]) or DEFAULT_TEMPLATES[key] or ""
    if tpl == "" then return end
    local msg = render_template(tpl, vars or {})
    if msg ~= "" then
        send_tg_text(cfg.owner_chat_id, msg)
    end
end

function M.on_load(plugin_ctx)
    ctx = plugin_ctx
    cfg = ctx.load_config(default_cfg())
    state.ui_synced = false
    state.kb_sent_session = false
    state.auto_retry_count = 0
    if cfg.auto_start and tostring(cfg.bot_token or "") ~= "" then
        state.auto_start_at = os.clock() + 5.0
    else
        state.auto_start_at = nil
    end
end

function M.on_unload()
    state.auto_start_at = nil
    stop_bot()
end

function M.on_tick()
    if state.pending_quit_at and os.clock() >= state.pending_quit_at then
        state.pending_quit_at = nil
        ctx.quit_game()
        return
    end
    if state.auto_start_at and os.clock() >= state.auto_start_at then
        state.auto_start_at = nil
        if not state.running and not state.starting and cfg.auto_start then
            start_bot(true)
        end
    end
    if state.running and not state.poll_inflight and os.clock() >= (state.next_poll_at or 0) then
        poll_once()
    end
end

function M.on_event(ev, data)
    data = data or {}
    local bs = ctx.get_bot_state() or {}
    if ev == "ad_ai_ready" then
        send_notification("ad", {
            author = data.author or "Неизвестно",
            raw = data.raw or "",
            ai = data.ai or "",
            model = data.model or (data.from_cache and "кэш" or "")
        })
    elseif ev == "admin_message" then
        send_notification("admin_msg", {
            text = data.text or "",
            source = data.source or "chat"
        })
    elseif ev == "admin_check" then
        send_notification("admin_check", {
            reason = data.reason or "подозрительное событие",
            text = data.text or "",
            source = data.source or "chat"
        })
    elseif ev == "chat_mention" then
        send_notification("mention", {
            matched = data.matched or "",
            text = data.text or "",
            nick = bs.my_nick or "",
            id = bs.my_id or ""
        })
    elseif ev == "nearby_chat" then
        send_notification("nearby_chat", {
            text = data.text or "",
            nick = bs.my_nick or ""
        })
    elseif ev == "reward_message" then
        send_notification("reward", {
            text = data.text or ""
        })
    elseif ev == "ai_error" then
        send_notification("error", {
            code = data.code or 0,
            error = data.error or "unknown",
            model = data.model or ""
        })
    elseif ev == "anti_admin" then
        send_notification("anti_admin", {
            mode = data.mode or "",
            source = data.source or "",
            text = data.text or ""
        })
    elseif ev == "disconnect" then
        send_notification("disconnect", {
            reason = data.reason or "disconnect",
            text = data.text or "",
            nick = bs.my_nick or ""
        })
    elseif ev == "script_terminate" and data.unexpected then
        if state.running and cfg.notifications_enabled and cfg.notify_crash and cfg.owner_chat_id ~= "" then
            local tpl = (cfg.templates and cfg.templates.crash) or DEFAULT_TEMPLATES.crash
            send_tg_text(cfg.owner_chat_id, render_template(tpl, {
                nick = bs.my_nick or "",
                server = bs.server_ip or ""
            }))
        end
    end
end

function M.on_render(avail_w, avail_h, pctx)
    ctx = pctx or ctx
    ensure_bufs()
    local imgui = ctx.imgui
    local ui = ctx.ui
    local ffi = ctx.ffi
    local u8 = ctx.u8
    local ar, ag, ab = ui.get_accent()
    local no_sb = imgui.WindowFlags.NoScrollbar + imgui.WindowFlags.NoScrollWithMouse

    imgui.BeginChild("##TGSide", imgui.ImVec2(170, 0), true, no_sb)
    local tabs = { "Подключение", "Уведомления", "Управление" }
    state.tab = ui.side_tabs_group("tg_sub_tabs", tabs, state.tab, imgui.GetContentRegionAvail().x, 34)
    imgui.EndChild()

    imgui.SameLine()
    imgui.BeginChild("##TGMain", imgui.ImVec2(0, 0), true, imgui.WindowFlags.NoScrollWithMouse)
    local mw = imgui.GetContentRegionAvail().x

    if state.tab == 1 then
        imgui.TextDisabled(u8"Состояние бота")
        if state.running then
            local btxt = "@" .. (state.bot_username ~= "" and state.bot_username or "bot")
            if cfg.owner_chat_id ~= "" then
                ui.dot_label(u8("Запущен (" .. btxt .. ") · Владелец: " .. tostring(cfg.owner_label ~= "" and cfg.owner_label or cfg.owner_chat_id)), { 0.24, 0.90, 0.52, 1.0 }, true)
            else
                ui.dot_label(u8("Запущен (" .. btxt .. ") · Ожидает /start"), { 0.96, 0.72, 0.26, 1.0 }, true)
            end
        elseif state.auto_start_at then
            local left = math.max(1, math.ceil(state.auto_start_at - os.clock()))
            ui.dot_label(u8("Автозапуск через " .. tostring(left) .. " сек..."), { ar, ag, ab, 1.0 }, true)
        elseif state.starting then
            ui.dot_label(u8"Подключение к Telegram API...", { ar, ag, ab, 1.0 }, true)
        else
            ui.dot_label(u8"Бот остановлен", { 0.62, 0.65, 0.72, 1.0 }, false)
        end

        if state.last_error ~= "" then
            imgui.PushTextWrapPos(mw - 8)
            imgui.TextColored(imgui.ImVec4(0.95, 0.38, 0.38, 1.0), "%s", u8(state.last_error))
            imgui.PopTextWrapPos()
        end

        imgui.Spacing()
        imgui.Separator()
        imgui.Spacing()

        imgui.TextDisabled(u8"Токен бота (от @BotFather)")
        imgui.PushItemWidth(-1)
        local tok_flags = state.show_token and 0 or (imgui.InputTextFlags and imgui.InputTextFlags.Password or 32)
        if imgui.InputTextWithHint("##tg_tok", u8"123456:ABC-DEF...", bufs.token, 256, tok_flags) then
            cfg.bot_token = ffi.string(bufs.token):match("^%s*(.-)%s*$")
            save_cfg()
        end
        imgui.PopItemWidth()

        local cs, vs = ui.toggle("tg_show_tok", "Показать токен", state.show_token)
        if cs then state.show_token = vs end

        local ca, va = ui.toggle("tg_autostart", "Автозапуск при старте NewsAI", cfg.auto_start)
        if ca then cfg.auto_start = va; save_cfg() end

        local cp, vp = ui.toggle("tg_use_proxy", "Проводить TG через прокси скрипта", cfg.use_script_proxy)
        if cp then cfg.use_script_proxy = vp; save_cfg() end
        imgui.SameLine(0, 6)
        ui.info_badge("tg_prx_info", u8"Если включено, все запросы Telegram будут идти через прокси из раздела Config -> Прокси. Если выключено — напрямую.")

        imgui.Spacing()
        local btn_w = math.max(120.0, (mw - 10.0) * 0.5)
        if state.running or state.starting then
            if ui.button("tg_stop_btn", imgui.ImVec2(btn_w, 32), u8"Остановить бота", {
                bg = { 0.30, 0.14, 0.17, 0.95 },
                bg_hover = { 0.85, 0.25, 0.28, 1.0 }
            }) then
                stop_bot()
            end
        else
            if ui.button("tg_start_btn", imgui.ImVec2(btn_w, 32), u8"Запустить бота", {
                bg = { ar, ag, ab, 0.90 },
                bg_hover = { math.min(1, ar + 0.08), math.min(1, ag + 0.08), math.min(1, ab + 0.08), 1.0 }
            }) then
                state.auto_start_at = nil
                start_bot(false)
            end
        end

        imgui.SameLine(0, 8)
        if cfg.owner_chat_id ~= "" then
            if ui.button("tg_unlink_btn", imgui.ImVec2(btn_w, 32), u8"Отвязать владельца") then
                cfg.owner_chat_id = ""
                cfg.owner_label = ""
                save_cfg()
                ctx.toast("Telegram Control", "Владелец отвязан. Отправьте /start заново.", { kind = "info", duration = 4.0 })
            end
        else
            imgui.Dummy(imgui.ImVec2(btn_w, 32))
        end

        imgui.Spacing()
        imgui.Separator()
        imgui.Spacing()
        imgui.PushTextWrapPos(mw - 8)
        imgui.TextDisabled(u8"Как подключить: вставьте токен от @BotFather, нажмите «Запустить бота» и напишите боту /start в Telegram.")
        imgui.PopTextWrapPos()

    elseif state.tab == 2 then
        local cm, vm = ui.toggle("tg_notif_all", "Отправлять уведомления в Telegram", cfg.notifications_enabled)
        if cm then cfg.notifications_enabled = vm; save_cfg() end

        imgui.Spacing()
        imgui.Separator()
        imgui.Spacing()

        for _, it in ipairs(TEMPLATE_ITEMS) do
            local c_ev, v_ev = ui.toggle("tg_ev_" .. it.key, it.label, cfg[it.cfg_key])
            if c_ev then cfg[it.cfg_key] = v_ev; save_cfg() end
        end

        imgui.Spacing()
        imgui.Separator()
        imgui.Spacing()

        local cx, vx = ui.toggle("tg_extra_tpl", "Дополнительные настройки (шаблоны сообщений)", cfg.extra_settings)
        if cx then cfg.extra_settings = vx; save_cfg() end

        if cfg.extra_settings then
            imgui.Spacing()
            for _, it in ipairs(TEMPLATE_ITEMS) do
                imgui.TextDisabled("%s", u8(it.label .. " (" .. it.vars .. ")"))
                if imgui.InputTextMultiline("##tpl_" .. it.key, bufs.tpl[it.key], 1024, imgui.ImVec2(-1, 56)) then
                    cfg.templates[it.key] = ffi.string(bufs.tpl[it.key])
                    save_cfg()
                end
                imgui.Spacing()
            end

            if ui.button("tg_reset_tpl", imgui.ImVec2(210, 30), u8"Сбросить шаблоны") then
                for _, it in ipairs(TEMPLATE_ITEMS) do
                    local def = DEFAULT_TEMPLATES[it.key]
                    cfg.templates[it.key] = def
                    imgui.StrCopy(bufs.tpl[it.key], def)
                end
                save_cfg()
                ctx.toast("Telegram Control", "Шаблоны уведомлений сброшены.", { kind = "info", duration = 3.0 })
            end
        end

    elseif state.tab == 3 then
        imgui.TextDisabled(u8"Права удаленного управления")
        imgui.Spacing()

        local c1, v1 = ui.toggle("tg_perm_pause", "Пауза / снятие с паузы и автоловля", cfg.allow_pause)
        if c1 then cfg.allow_pause = v1; save_cfg() end

        local c2, v2 = ui.toggle("tg_perm_scr", "Отправка скриншотов игры (F8)", cfg.allow_screenshot)
        if c2 then cfg.allow_screenshot = v2; save_cfg() end

        local c3, v3 = ui.toggle("tg_perm_ai", "Смена ИИ, токена, модели и URL на горячую", cfg.allow_ai_edit)
        if c3 then cfg.allow_ai_edit = v3; save_cfg() end

        local c4, v4 = ui.toggle("tg_perm_quit", "Закрытие игры из Telegram (с подтверждением)", cfg.allow_quit)
        if c4 then cfg.allow_quit = v4; save_cfg() end

        imgui.Spacing()
        imgui.Separator()
        imgui.Spacing()

        if ui.button("tg_send_menu", imgui.ImVec2(240, 32), u8"Отправить панель в Telegram", {
            bg = { ar, ag, ab, 0.88 }
        }) then
            if state.running and cfg.owner_chat_id ~= "" then
                local txt, kb = build_main_menu_view()
                send_tg_text(cfg.owner_chat_id, txt, kb)
                ctx.toast("Telegram Control", "Панель управления отправлена.", { kind = "success", duration = 3.0 })
            else
                ctx.toast("Telegram Control", "Бот не запущен или владелец не привязан.", { kind = "warn", duration = 3.5 })
            end
        end

        imgui.Spacing()
        imgui.TextDisabled(u8"Доступные команды в боте:")
        imgui.BulletText(u8"/menu  — интерактивная панель управления")
        imgui.BulletText(u8"/stats — статистика за сегодня и прошлые дни")
        imgui.BulletText(u8"/pause, /resume — управление работой бота")
        imgui.BulletText(u8"/screen — скриншот экрана игры (F8)")
        imgui.BulletText(u8"/ai — смена токена, типа ИИ, модели и ссылки")
        imgui.BulletText(u8"/quit — закрытие игры (с подтверждением)")
    end

    ui.smooth_scroll("tg_plugin_main", 72.0)
    imgui.EndChild()
end

return M
