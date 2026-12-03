script_name("NewsAI")
script_author("pronibgr")
script_version("1.1.1")

-- Отключаем JIT-компилятор LuaJIT 2.1.0-beta3 для предотвращения крашей кучи (dlmalloc 0x6008) с FFI/mimgui
if jit and jit.off then
    pcall(jit.off)
    pcall(jit.flush)
end

local sampev = require 'lib.samp.events'
-- Полифилл для старого bitstream_io.lua, если в events.lua используются uint8/uint16/uint32
local ok_bsio, bsio = pcall(require, 'lib.samp.events.bitstream_io')
if ok_bsio and bsio then
    if not bsio.uint8 then
        bsio.uint8 = {
            read = function(bs) return raknetBitStreamReadInt8(bs) % 256 end,
            write = function(bs, value) return raknetBitStreamWriteInt8(bs, value) end
        }
    end
    if not bsio.uint16 then
        bsio.uint16 = {
            read = function(bs) return raknetBitStreamReadInt16(bs) % 65536 end,
            write = function(bs, value) return raknetBitStreamWriteInt16(bs, value) end
        }
    end
    if not bsio.uint32 then
        bsio.uint32 = {
            read = function(bs) local v = raknetBitStreamReadInt32(bs); return v < 0 and (v + 4294967296) or v end,
            write = function(bs, value) return raknetBitStreamWriteInt32(bs, value) end
        }
    end
end

local imgui = require 'mimgui'
local ffi = require 'ffi'
local bit = require 'bit'
local has_memory, memory = pcall(require, 'memory')
local encoding = require 'encoding'
encoding.default = 'CP1251'
local u8 = function(s) return s end
local cp1251 = function(s)
    local ok, res = pcall(function() return encoding.UTF8:decode(s or "") end)
    return ok and (res or "") or tostring(s or "")
end

local has_dkjson, dkjson = pcall(require, 'dkjson')

local GITHUB_RAW_BASE = "https://raw.githubusercontent.com/pronibgr/news-ai/main/NewsAI/"
local REQUIRED_MODULES = { "config.lua", "async_http.lua", "proxy_http.lua", "ui.lua" }

local function check_modules_present()
    local mod_dir = getWorkingDirectory() .. "\\NewsAI"
    for _, fname in ipairs(REQUIRED_MODULES) do
        if not doesFileExist(mod_dir .. "\\" .. fname) then
            return false
        end
    end
    return true
end

local ok_cfg, cfg, ok_http, http, ok_ui, ui
if check_modules_present() then
    ok_cfg, cfg   = pcall(require, 'NewsAI.config')
    ok_http, http = pcall(require, 'NewsAI.async_http')
    ok_ui, ui     = pcall(require, 'NewsAI.ui')
end

if not (ok_cfg and ok_http and ok_ui and cfg and http and ui) then
    function main()
        while not isSampAvailable() do wait(100) end
        if GITHUB_RAW_BASE:find("USERNAME/REPO", 1, true) then
            sampAddChatMessage(cp1251("{EF4444}[NewsAI]{FFFFFF} Укажите ваш GitHub-репозиторий в переменной GITHUB_RAW_BASE!"), 0xEF4444)
            return
        end

        local mod_dir = getWorkingDirectory() .. "\\NewsAI"
        if not doesDirectoryExist(mod_dir) then createDirectory(mod_dir) end

        sampAddChatMessage(cp1251("{3B82F6}[NewsAI]{FFFFFF} Модули не обнаружены! Скачиваю с GitHub..."), 0x3B82F6)
        local dlstatus = require('moonloader').download_status
        local all_ok = true
        local total = #REQUIRED_MODULES

        for idx, fname in ipairs(REQUIRED_MODULES) do
            local dest = mod_dir .. "\\" .. fname
            if not doesFileExist(dest) then
                sampAddChatMessage(cp1251(string.format("{3B82F6}[NewsAI]{FFFFFF} Скачиваю модуль {93C5FD}%s{FFFFFF} (%d/%d)...", fname, idx, total)), 0x3B82F6)
                local done, dl_ok = false, false
                downloadUrlToFile(GITHUB_RAW_BASE .. fname, dest, function(id, status)
                    if status == dlstatus.STATUS_ENDDOWNLOADDATA or status == dlstatus.STATUSEX_ENDDOWNLOAD then
                        dl_ok = true
                        done = true
                    elseif status == dlstatus.STATUS_DOWNLOADERROR or status == dlstatus.STATUSEX_ERROR then
                        done = true
                    end
                end)
                local deadline = os.clock() + 15.0
                while not done and os.clock() < deadline do
                    wait(50)
                end
                local valid = dl_ok and doesFileExist(dest)
                if valid then
                    local f = io.open(dest, "rb")
                    if f then
                        local head = f:read(64) or ""
                        f:close()
                        if #head < 20 or head:find("^404:") or head:find("^%s*<") then
                            valid = false
                            pcall(os.remove, dest)
                        end
                    else
                        valid = false
                    end
                end
                if not valid then
                    all_ok = false
                    sampAddChatMessage(cp1251("{EF4444}[NewsAI]{FFFFFF} Не удалось скачать модуль: {FCA5A5}" .. fname), 0xEF4444)
                    break
                end
            end
        end

        if all_ok then
            sampAddChatMessage(cp1251("{22C55E}[NewsAI]{FFFFFF} Все модули успешно скачаны! Перезагружаю скрипт..."), 0x22C55E)
            wait(250)
            thisScript():reload()
        end
    end
    return
end

pcall(ffi.cdef, [[
    void* __stdcall ShellExecuteA(void* hwnd, const char* lpOperation, const char* lpFile, const char* lpParameters, const char* lpDirectory, int nShowCmd);
]])
local has_shell32, shell32 = pcall(ffi.load, "shell32")

local function open_url_async(url)
    if has_shell32 and shell32 then
        local ok = pcall(function()
            shell32.ShellExecuteA(nil, "open", url, nil, nil, 1)
        end)
        if ok then return true end
    end
    return false
end

local config = cfg.data
local model_list = cfg.MODEL_LIST

local session = {
    start_time = os.time(),
    published = 0,
    rejected = 0,
    greetings = 0,
    cash_earned = 0,
    bank_earned = 0,
    spent = 0,
    net_profit = 0,
    money_init = false,
    prev_money = 0,
    spawn_settle_until = 0,
    minute_income = {},
    minute_buckets = {},
    hour_income = {},
    last_ai_ms = 0,
    stats_dirty = false,
    last_stats_save = 0.0
}
for i = 1, 60 do session.minute_income[i] = 0 end
for i = 0, 23 do session.hour_income[i] = 0 end

local state = {
    main_open = imgui.new.bool(false),
    main_tab = 1,          -- 1: Editor, 2: Cache, 3: Stats, 4: Visuals, 5: Settings, 6: Learn
    settings_tab = 1,      -- 1: Общее, 2: Таймеры, 3: Оповещения, 4: AI
    ad_popup_open = imgui.new.bool(false),
    active_ad = false,
    dialog_id = 0,
    ad_author = "",
    ad_raw_text = "",
    ad_ai_text = "",
    ad_status = "Ожидание объявления...",
    is_loading = false,
    loading_start = 0,
    auto_pub_active = false,
    auto_pub_paused = false,
    auto_pub_remaining = 0.0,
    ai_worker_state = "ready",
    send_alt_pulse = false,
    last_poll_at = 0.0,
    next_poll_at = 0.0,
    models_loading = false,
    test_loading = false,
    test_result = "",
    test_status = "",
    show_api_key = imgui.new.bool(false),
    confirm_clear_cache_until = 0.0,
    stats_day_idx = nil
}

-- Плавные анимации окна и Dynamic Island
local anim = {
    main_alpha = 0.0,
    popup_alpha = 0.0,
    island_w = 245.0,
    island_h = 34.0,
    island_round = 17.0,
    loading_fade = 0.0,   -- 1 -> видна полоса "Обработка объявления...", 0 -> скрыта
    result_fade = 0.0,    -- 1 -> виден блок результата и кнопки
    pulse_glow = 0.5,
    pulse_dir = 1,
    min_bars = {},
    hour_pts = {},
    min_max = 1.0,
    hour_max = 1.0
}
for i = 1, 60 do anim.min_bars[i] = 0.0 end
for i = 1, 24 do anim.hour_pts[i] = 0.0 end

-- Буферы ввода mimgui
local ad_input_buf = imgui.new.char[512]("")
local api_key_buf = imgui.new.char[256](config.api_key)
local proxy_buf = imgui.new.char[256](config.proxy_addr or "")
local prompt_buf = imgui.new.char[32768]("")
local cache_search_buf = imgui.new.char[256]("")
local test_input_buf = imgui.new.char[256]("продам дом в сф")
local delay_buf = imgui.new.float(config.auto_publish_delay or 3.0)
local catch_delay_buf = imgui.new.int(config.catch_delay_ms or 250)
local poll_interval_buf = imgui.new.int(config.auto_poll_interval or 700)
local island_scale_buf = imgui.new.float(config.island_scale or 1.0)
local day_slider_buf = imgui.new.int(1)

local function safe_str_copy(buf, max_size, str)
    local s = tostring(str or "")
    if #s >= max_size then
        s = s:sub(1, max_size - 1)
    end
    imgui.StrCopy(buf, s)
end
safe_str_copy(prompt_buf, 32768, config.system_prompt or cfg.DEFAULT_PRO_PROMPT)

-- ============================================================================
-- УТИЛИТЫ, ФОРМАТИРОВАНИЕ И РЕАЛЬНЫЙ ТРЕКЕР ПРИБЫЛИ (SALARY)
-- ============================================================================
local function notify_chat(enabled, color, fmt, ...)
    if not enabled then return end
    local msg = string.format(fmt, ...)
    local out = cp1251(msg)
    if #out > 140 then out = out:sub(1, 140) end
    sampAddChatMessage(out, color or 0x3B82F6)
end

local function format_money(n)
    local neg = (n or 0) < 0
    local abs_n = math.abs(math.floor(n or 0))
    local s = tostring(abs_n)
    local pos = #s % 3
    if pos == 0 then pos = 3 end
    local res = s:sub(1, pos)
    for i = pos + 1, #s, 3 do
        res = res .. "," .. s:sub(i, i + 2)
    end
    return (neg and "-$" or "$") .. res
end

local function format_signed_money(n)
    n = math.floor(n or 0)
    if n > 0 then return "+" .. format_money(n) end
    return format_money(n)
end

local function format_duration(sec)
    sec = math.max(0, math.floor(sec))
    local h = math.floor(sec / 3600)
    local m = math.floor((sec % 3600) / 60)
    local s = sec % 60
    return string.format("%02d:%02d:%02d", h, m, s)
end

local CYR_UPPER_TO_LOWER = {
    ["А"]="а",["Б"]="б",["В"]="в",["Г"]="г",["Д"]="д",["Е"]="е",["Ё"]="ё",["Ж"]="ж",
    ["З"]="з",["И"]="и",["Й"]="й",["К"]="к",["Л"]="л",["М"]="м",["Н"]="н",["О"]="о",
    ["П"]="п",["Р"]="р",["С"]="с",["Т"]="т",["У"]="у",["Ф"]="ф",["Х"]="х",["Ц"]="ц",
    ["Ч"]="ч",["Ш"]="ш",["Щ"]="щ",["Ъ"]="ъ",["Ы"]="ы",["Ь"]="ь",["Э"]="э",["Ю"]="ю",["Я"]="я"
}

local function utf8_lower(str)
    if not str or str == "" then return "" end
    local s = str:lower()
    s = s:gsub("[\208\209][\128-\191]", function(c)
        return CYR_UPPER_TO_LOWER[c] or c
    end)
    return s
end

local function normalize_key(str)
    if not str then return "" end
    return utf8_lower(str):gsub("%s+", " "):match("^%s*(.-)%s*$") or ""
end

local function record_income_graph(amount)
    if amount <= 0 then return end
    local now_ts = os.time()
    local cur_min = math.floor(now_ts / 60)
    session.minute_buckets[cur_min] = (session.minute_buckets[cur_min] or 0) + amount
    for mk, _ in pairs(session.minute_buckets) do
        if mk < (cur_min - 65) then
            session.minute_buckets[mk] = nil
        end
    end
    local t = os.date("*t", now_ts)
    local min_idx = (t.min % 60) + 1
    session.minute_income[min_idx] = (session.minute_income[min_idx] or 0) + amount
    session.hour_income[t.hour] = (session.hour_income[t.hour] or 0) + amount
    local day = cfg.ensure_day(cfg.get_today_key())
    day.hour_income[t.hour + 1] = (day.hour_income[t.hour + 1] or 0) + amount
    session.stats_dirty = true
end

local function format_per_hour(val)
    val = math.floor(val or 0)
    local sign = val < 0 and "-" or ""
    local a = math.abs(val)
    if a >= 1000000 then
        local m = string.format("%.1f", a / 1000000):gsub("%.0$", "")
        return sign .. m .. "M$/h"
    elseif a >= 1000 then
        return sign .. string.format("%.0fK$/h", a / 1000)
    end
    return sign .. string.format("%d$/h", a)
end

local function get_current_cash()
    if PLAYER_HANDLE ~= nil then
        local ok, val = pcall(getPlayerMoney, PLAYER_HANDLE)
        if ok and type(val) == "number" then return val end
    end
    if has_memory and memory then
        local ok_m, mval = pcall(memory.getint32, 0xB7CE50, false)
        if ok_m and type(mval) == "number" then return mval end
    end
    return nil
end

local function update_money_tracker()
    if not isSampAvailable() or not sampIsLocalPlayerSpawned() then
        session.money_init = false
        return
    end
    local cur = get_current_cash()
    if type(cur) ~= "number" then return end

    -- Ждем 2.5 секунды после спавна, чтобы стартовый баланс аккаунта не попал в прибыль
    if not session.money_init then
        session.money_init = true
        session.prev_money = cur
        session.spawn_settle_until = os.clock() + 2.5
        return
    end
    if os.clock() < session.spawn_settle_until then
        session.prev_money = cur
        return
    end

    local delta = cur - session.prev_money
    if delta ~= 0 then
        session.prev_money = cur
        local day = cfg.ensure_day(cfg.get_today_key())
        if delta > 0 then
            session.cash_earned = session.cash_earned + delta
            session.net_profit = session.net_profit + delta
            day.cash_earned = day.cash_earned + delta
            day.net_profit = day.net_profit + delta
            record_income_graph(delta)
        else
            local cost = -delta
            session.spent = session.spent + cost
            session.net_profit = session.net_profit - cost
            day.spent = day.spent + cost
            day.net_profit = day.net_profit - cost
        end
        session.stats_dirty = true
    end
end

local function parse_money_from_text(str)
    if not str then return 0 end
    local raw_num = str:match("%$%s*([%d%.,]+)")
    if not raw_num then
        raw_num = str:match("([%d%.,]+)%s*%$")
    end
    if not raw_num then return 0 end
    local digits = raw_num:gsub("[^%d]", "")
    return tonumber(digits) or 0
end

-- ============================================================================
-- РАБОТА В СВЕРНУТОМ РЕЖИМЕ (ANTI-AFK ДЛЯ GTA SA 1.0 US)
-- ============================================================================
local bg_orig_bytes = nil

local function set_work_in_background(enable)
    if not has_memory or not memory then return end
    pcall(function()
        if enable then
            if not bg_orig_bytes then
                local p1, p2 = {}, {}
                for i = 0, 7 do p1[i + 1] = memory.getuint8(7623723 + i, false) end
                for i = 0, 5 do p2[i + 1] = memory.getuint8(5499528 + i, false) end
                bg_orig_bytes = {
                    b1 = memory.getuint8(7634870, false),
                    b2 = memory.getuint8(7635034, false),
                    p1 = p1,
                    p2 = p2
                }
            end
            memory.setuint8(7634870, 1, false)
            memory.setuint8(7635034, 1, false)
            memory.fill(7623723, 0x90, 8, false)
            memory.fill(5499528, 0x90, 6, false)
        elseif bg_orig_bytes then
            memory.setuint8(7634870, bg_orig_bytes.b1, false)
            memory.setuint8(7635034, bg_orig_bytes.b2, false)
            for i = 0, 7 do memory.setuint8(7623723 + i, bg_orig_bytes.p1[i + 1], false) end
            for i = 0, 5 do memory.setuint8(5499528 + i, bg_orig_bytes.p2[i + 1], false) end
        end
    end)
end

function onScriptTerminate(scr, quitGame)
    if scr == thisScript() then
        set_work_in_background(false)
        if session.stats_dirty then
            pcall(cfg.save_stats)
            session.stats_dirty = false
        end
    end
end

local function load_config()
    cfg.load()
    config = cfg.data
    -- Нормализуем старые ключи кэша в нижний регистр (кириллица) без дублей
    if type(config.cache) == "table" then
        local normalized = {}
        local changed = false
        for k, v in pairs(config.cache) do
            if type(k) == "string" and type(v) == "string" then
                local nk = normalize_key(k)
                if nk ~= "" then
                    if nk ~= k then changed = true end
                    normalized[nk] = v
                end
            end
        end
        if changed then
            config.cache = normalized
            cfg.save()
        end
    end
    safe_str_copy(api_key_buf, 256, config.api_key or "")
    safe_str_copy(proxy_buf, 256, config.proxy_addr or "")
    safe_str_copy(prompt_buf, 32768, config.system_prompt or cfg.DEFAULT_PRO_PROMPT)
    delay_buf[0] = config.auto_publish_delay or 3.0
    catch_delay_buf[0] = config.catch_delay_ms or 250
    poll_interval_buf[0] = config.auto_poll_interval or 700
    island_scale_buf[0] = config.island_scale or 1.0
    http.set_proxy(config.proxy_enabled, config.proxy_addr)
    set_work_in_background(config.work_in_background)
end

-- ============================================================================
-- ПОСТ-ОБРАБОТКА ОТВЕТА ИИ И ИЗВЛЕЧЕНИЕ ТЕКСТА ИЗ GEMINI
-- ============================================================================
local function extract_gemini_text(data)
    if not (data and data.candidates and data.candidates[1] and data.candidates[1].content) then
        return nil
    end
    local parts = data.candidates[1].content.parts
    if type(parts) ~= "table" then return nil end

    local chunks = {}
    for _, part in ipairs(parts) do
        if type(part) == "table" and part.text and not part.thought then
            table.insert(chunks, part.text)
        end
    end
    if #chunks == 0 and parts[1] and parts[1].text then
        table.insert(chunks, parts[1].text)
    end
    if #chunks == 0 then return nil end
    return table.concat(chunks, " ")
end

local function is_reject_text(text)
    if type(text) ~= "string" then return false end
    return text == "Отказ ПРО"
        or (text:find("^Отказ%s*ПРО") ~= nil)
        or (text:find("^ПРО%s*||") ~= nil)
end

local function sanitize_ai_response(res_text)
    if not res_text or res_text == "" then
        return "Отказ ПРО"
    end

    local cleaned = res_text:gsub("\r", ""):match("^%s*(.-)%s*$") or ""
    local first_line = cleaned:match("^([^\n]+)") or cleaned

    first_line = first_line:gsub("^Ответ:%s*", ""):gsub("^Результат:%s*", ""):gsub("^Готово:%s*", "")
    first_line = first_line:gsub("^`+", ""):gsub("`+$", "")
    first_line = first_line:gsub('^"(.-)"$', "%1")
    first_line = first_line:match("^%s*(.-)%s*$") or ""

    if first_line:find("Отказ%s*ПРО") or first_line:find("ПРО%s*||") then
        return "Отказ ПРО"
    end

    first_line = first_line:gsub("%s*%[[^%]]-%]", "")
    first_line = first_line:gsub("%s+", " "):match("^%s*(.-)%s*$") or ""

    local lower = first_line:lower()
    if first_line == "" or #first_line > 160
       or lower:find("я не могу") or lower:find("извините")
       or lower:find("к сожалению") or lower:find("неизвестн")
       or lower:find("как ии") or lower:find("уточните, что") then
        return "Отказ ПРО"
    end

    return first_line
end

local function local_pro_fallback(raw)
    local lower = raw:lower()
    if lower:find("укроп") or lower:find("нарко") or lower:find("оружи") or lower:find("патрон") then
        return "Отказ ПРО"
    end
    if lower:find("казино") or lower:find("кости") or lower:find("орел") then
        return "Отказ ПРО"
    end
    if lower:find("привет") then
        if lower:find("штат") then
            return "Передаю пламенный привет всему штату! Удачного дня."
        end
        return "Передаю привет жителю штата. Удачного дня!"
    end
    if lower:find("дом") and lower:find("куплю") and not (lower:find("лс") or lower:find("сф") or lower:find("лв")) then
        return "Куплю дом в любой точке штата. Бюджет: Свободный"
    end
    if lower:find("дом") and lower:find("продам") and not (lower:find("лс") or lower:find("сф") or lower:find("лв")) then
        return "Отказ ПРО"
    end
    return "Отказ ПРО"
end

local function build_gemini_payload(raw_text)
    local sys_prompt = config.system_prompt
    if not sys_prompt or sys_prompt == "" then sys_prompt = cfg.DEFAULT_PRO_PROMPT end

    if config.auto_learn and type(config.learn_log) == "table" and #config.learn_log > 0 then
        local ex_lines = {}
        local seen = {}
        for _, item in ipairs(config.learn_log) do
            if type(item) == "table" and item.raw and item.corrected and item.corrected ~= "" then
                local rk = normalize_key(item.raw)
                if rk ~= "" and not seen[rk] then
                    seen[rk] = true
                    table.insert(ex_lines, string.format('- "%s" -> %s', item.raw, item.corrected))
                    if #ex_lines >= 12 then break end
                end
            end
        end
        if #ex_lines > 0 then
            sys_prompt = sys_prompt .. "\n\n[ИСПРАВЛЕНИЯ ПОЛЬЗОВАТЕЛЯ — ОБЯЗАТЕЛЬНО УЧИТЫВАЙ ДЛЯ ПОХОЖИХ ОБЪЯВЛЕНИЙ]\n" .. table.concat(ex_lines, "\n")
        end
    end

    if has_dkjson and dkjson and dkjson.encode then
        return dkjson.encode({
            systemInstruction = {
                parts = { { text = sys_prompt } }
            },
            contents = {
                {
                    role = "user",
                    parts = { { text = string.format('Входящее объявление: "%s"', raw_text) } }
                }
            },
            generationConfig = {
                temperature = 0.1,
                topP = 0.85,
                maxOutputTokens = 1024
            }
        })
    end
    local prompt_payload = string.format("%s\n\nВходящее объявление: \"%s\"\nОтвет строго одной строкой:", sys_prompt, raw_text)
    return string.format('{"contents":[{"parts":[{"text":%q}]}],"generationConfig":{"temperature":0.1,"maxOutputTokens":1024}}', prompt_payload)
end

-- Асинхронный запрос к Gemini с авто-переключением на резервную модель при 429/503
local function request_gemini_async(raw_text, model_name, allow_retry, on_done)
    local key = (config.api_key or ""):match("^%s*(.-)%s*$")
    if key == "" then
        on_done(false, nil, model_name, 0, "no_api_key (Settings -> AI)")
        return
    end
    local url = string.format("https://generativelanguage.googleapis.com/v1beta/models/%s:generateContent?key=%s",
        model_name, key)
    local payload = build_gemini_payload(raw_text)

    http.request("POST", url, payload, function(ok, code, data, raw_err)
        local text = ok and code == 200 and extract_gemini_text(data) or nil
        if text then
            on_done(true, sanitize_ai_response(text), model_name, code)
            return
        end

        local fallback_m = config.fallback_model or "gemini-3.5-flash-lite"
        if allow_retry and fallback_m ~= "" and fallback_m ~= model_name and (code == 429 or code == 503 or code == 404 or code == 0) then
            request_gemini_async(raw_text, fallback_m, false, on_done)
            return
        end

        on_done(false, nil, model_name, code, raw_err)
    end)
end

-- Обновление списка моделей прямо с API-ключа пользователя
local function fetch_models_from_token()
    if state.models_loading then return end
    local key = (config.api_key or ""):match("^%s*(.-)%s*$")
    if key == "" then
        notify_chat(config.notify_error, 0xEF4444, "[NewsAI] Сначала укажите API ключ в Settings -> AI.")
        return
    end
    state.models_loading = true
    local url = string.format("https://generativelanguage.googleapis.com/v1beta/models?key=%s", key)
    http.request("GET", url, nil, function(ok, code, data)
        state.models_loading = false
        if ok and code == 200 and type(data) == "table" and type(data.models) == "table" then
            local loaded = {}
            for _, m in ipairs(data.models) do
                if type(m.name) == "string" and type(m.supportedGenerationMethods) == "table" then
                    for _, method in ipairs(m.supportedGenerationMethods) do
                        if method == "generateContent" then
                            local short_name = m.name:gsub("^models/", "")
                            if short_name:find("gemini") and not short_name:find("tts") and not short_name:find("image") then
                                table.insert(loaded, short_name)
                            end
                            break
                        end
                    end
                end
            end
            if #loaded > 0 then
                model_list = loaded
                notify_chat(config.notify_catch, 0x3B82F6, "[NewsAI] Загружено моделей с токена: %d", #loaded)
                return
            end
        end
        notify_chat(config.notify_error, 0xEF4444, "[NewsAI] Не удалось обновить список моделей (код %s).", tostring(code))
    end)
end

-- ============================================================================
-- ОТПРАВКА / ОТКЛОНЕНИЕ И АВТО-ОБУЧЕНИЕ
-- ============================================================================
local function record_learn_and_cache(raw_text, ai_text, final_text)
    local norm = normalize_key(raw_text)
    if norm == "" then return end

    if config.auto_learn and final_text ~= "" then
        config.cache[norm] = final_text
        if ai_text ~= "" and ai_text ~= final_text then
            table.insert(config.learn_log, 1, {
                time = os.date("%Y-%m-%d %H:%M:%S"),
                raw = raw_text,
                ai = ai_text,
                corrected = final_text
            })
            if #config.learn_log > 40 then table.remove(config.learn_log) end
        end
        cfg.save()
    end
end

local function finish_ad_dialog()
    state.active_ad = false
    state.dialog_id = 0
    state.is_loading = false
    state.auto_pub_active = false
    state.auto_pub_paused = false
    state.ad_popup_open[0] = false
    state.ad_status = "Ожидание объявления..."
    imgui.StrCopy(ad_input_buf, "")
end

local function publish_or_reject_ad(force_reject_reason)
    if not state.active_ad then return end
    local text = force_reject_reason or ffi.string(ad_input_buf)
    if text == "" then text = state.ad_ai_text end
    if text == "" then text = "Отказ ПРО" end

    local is_sim = (state.dialog_id == 9999)
    local is_reject = (force_reject_reason ~= nil) or is_reject_text(text)

    if is_reject then
        if not is_sim then
            sampSendDialogResponse(state.dialog_id, 0, 0, cp1251(text))
        end
        session.rejected = session.rejected + 1
        local day = cfg.ensure_day(cfg.get_today_key())
        day.rejected = day.rejected + 1
        session.stats_dirty = true
        notify_chat(config.notify_reject, 0xEF4444, "[NewsAI] {EF4444}Отклонено: {FFFFFF}%s", text)
    else
        if not is_sim then
            sampSendDialogResponse(state.dialog_id, 1, 0, cp1251(text))
        end
        session.published = session.published + 1
        local day = cfg.ensure_day(cfg.get_today_key())
        day.published = day.published + 1
        session.stats_dirty = true
        if text:lower():find("привет") then
            session.greetings = session.greetings + 1
        end
        local t_suffix = config.notify_timing and session.last_ai_ms > 0
            and string.format(" {94A3B8}(%.2fs)", session.last_ai_ms / 1000) or ""
        notify_chat(config.notify_publish, 0x22C55E, "[NewsAI] {22C55E}Отправлено: {FFFFFF}%s%s", text, t_suffix)
    end

    record_learn_and_cache(state.ad_raw_text, state.ad_ai_text, text)
    finish_ad_dialog()
end

-- ============================================================================
-- ЗАПУСК РЕДАКТИРОВАНИЯ ПОЙМАННОГО ОБЪЯВЛЕНИЯ (АСИНХРОННО)
-- ============================================================================
local function start_ai_edit(raw_text)
    state.is_loading = true
    state.loading_start = os.clock()
    state.auto_pub_active = false
    state.auto_pub_paused = false
    state.auto_pub_remaining = config.auto_publish_delay
    state.ad_ai_text = ""
    state.ad_status = "Обработка объявления..."
    state.ai_worker_state = "working"
    anim.loading_fade = 1.0
    anim.result_fade = 0.0
    imgui.StrCopy(ad_input_buf, "")

    -- Окно появляется СРАЗУ при поимке объявления
    if config.confirm_edit then
        state.ad_popup_open[0] = true
    end

    local norm = normalize_key(raw_text)
    if norm ~= "" and config.cache[norm] then
        local cached_res = config.cache[norm]
        session.last_ai_ms = 0
        state.is_loading = false
        state.ai_worker_state = "done (cache)"
        state.ad_ai_text = cached_res
        imgui.StrCopy(ad_input_buf, cached_res)
        state.ad_status = "Готово (из кэша)"

        if not config.confirm_edit then
            lua_thread.create(function()
                wait(120)
                publish_or_reject_ad()
            end)
        elseif config.auto_publish then
            state.auto_pub_active = true
            state.auto_pub_paused = false
            state.auto_pub_remaining = config.auto_publish_delay
        end
        return
    end

    request_gemini_async(raw_text, config.model, true, function(ok, res_text, used_model, code)
        if not state.active_ad then return end
        session.last_ai_ms = math.floor((os.clock() - state.loading_start) * 1000)
        state.is_loading = false

        if ok and res_text then
            state.ai_worker_state = "done (" .. used_model .. ")"
            state.ad_ai_text = res_text
            state.ad_status = is_reject_text(res_text) and "Рекомендован отказ ПРО" or "Готово к отправке"
        else
            res_text = local_pro_fallback(raw_text)
            state.ai_worker_state = "fallback"
            state.ad_ai_text = res_text
            state.ad_status = "Локальный резерв (API код " .. tostring(code) .. ")"
            notify_chat(config.notify_error, 0xF59E0B, "[NewsAI] API не ответил (%s), применен резерв.", tostring(code))
        end

        imgui.StrCopy(ad_input_buf, res_text)

        if not config.confirm_edit then
            lua_thread.create(function()
                wait(120)
                publish_or_reject_ad()
            end)
        elseif config.auto_publish then
            state.auto_pub_active = true
            state.auto_pub_paused = false
            state.auto_pub_remaining = config.auto_publish_delay
        end
    end)
end

local function run_ai_test(raw_text)
    if state.test_loading or raw_text == "" then return end
    state.test_loading = true
    state.test_status = "Генерация..."
    state.test_result = ""

    request_gemini_async(raw_text, config.model, true, function(ok, res_text, used_model, code, raw_err)
        state.test_loading = false
        if ok and res_text then
            state.test_result = res_text
            state.test_status = "Успешно (" .. used_model .. ")"
        else
            local extra = (raw_err and raw_err ~= "" and (code == 0 or code == 408)) and (" [" .. tostring(raw_err) .. "]") or ""
            state.test_result = "Ошибка API (код " .. tostring(code) .. ")" .. extra .. ". Проверьте ключ, прокси или выберите другую модель."
            state.test_status = "Ошибка"
        end
    end)
end

-- ============================================================================
-- ПЕРЕХВАТ ДИАЛОГОВ ARIZONA RP
-- ============================================================================
function sampev.onShowDialog(dialogId, style, title, button1, button2, text)
    if not config.script_enabled then return end
    title = encoding.UTF8(title or "")
    text = encoding.UTF8(text or "")

    -- 1A. Диалог выбора типа редакции (и на пикапе ALT, и через /newsredak): [1] Редактирование обычных объявлений
    if config.auto_catch then
        if title:find("Редактирование объявлений") or text:find("Редактирование обычных объявлений") then
            sampSendDialogResponse(dialogId, 1, 0, "")
            return false
        end
    end

    -- 1B. Диалог очереди объявлений ("Редакция") для режимов "pickup" и "/newsredak"
    if config.auto_catch and (title:find("Редакция") or title:find("РЕДАКЦИЯ") or title:find("Выберите об.явление")) then
        if text:find("На данный момент сообщений нет") or text:find("сообщений нет") then
            if config.auto_poll and (os.clock() - state.last_poll_at) < 3.0 then
                sampSendDialogResponse(dialogId, 0, 0, "")
                return false
            end
            return
        end

        local list_idx = 0
        local found_idx = nil
        local is_header_style = (style == 5)

        for raw_line in text:gmatch("[^\r\n]+") do
            local clean = raw_line:gsub("{%x%x%x%x%x%x}", ""):match("^%s*(.-)%s*$") or ""
            if clean ~= "" then
                local is_col_header = (clean:find("Отправитель") and (clean:find("Время") or clean:find("Тип")))
                    or (clean:find("ОТПРАВИТЕЛЬ") and (clean:find("ВРЕМЯ") or clean:find("ТИП")))
                if is_header_style or is_col_header then
                    -- Первая строка-заголовок столбцов не считается индексом списка
                    is_header_style = false
                else
                    local busy = (clean:find("В редакции") ~= nil) or (clean:find("В РЕДАКЦИИ") ~= nil)
                    local is_vip = (clean:upper():find("VIP") ~= nil)
                    if not busy and (not is_vip or config.catch_vip) then
                        found_idx = list_idx
                        break
                    end
                    list_idx = list_idx + 1
                end
            end
        end

        if found_idx ~= nil then
            if (config.catch_delay_ms or 0) > 0 then
                lua_thread.create(function()
                    wait(config.catch_delay_ms)
                    sampSendDialogResponse(dialogId, 1, found_idx, "")
                end)
            else
                sampSendDialogResponse(dialogId, 1, found_idx, "")
            end
            return false
        elseif config.auto_poll then
            -- Все объявления заняты ("[В РЕДАКЦИИ]") или пропущены -> молча закрываем диалог, чтобы auto_poll не останавливался
            sampSendDialogResponse(dialogId, 0, 0, "")
            return false
        end
    end

    -- 2. Перехват диалога редактирования
    if title:find("Редактирование") and text:find("Объявление от") and text:find("Сообщение") then
        state.active_ad = true
        state.dialog_id = dialogId

        local author_match = text:match("Объявление от {?%x*}?([%w_]+)")
        state.ad_author = author_match or "Неизвестный"

        local raw_ad = ""
        for line in text:gmatch("[^\n]+") do
            if line:find("Сообщение:") then
                raw_ad = line:match("Сообщение:%s*{?%x*}?(.+)")
                break
            end
        end

        if raw_ad and #raw_ad > 0 then
            raw_ad = raw_ad:gsub("{%x%x%x%x%x%x}", ""):match("^%s*(.-)%s*$")
            state.ad_raw_text = raw_ad
            notify_chat(config.notify_catch, 0x3B82F6, "[NewsAI] Поймано объявление от %s", state.ad_author)
            start_ai_edit(raw_ad)
            return false
        end
    end
end

-- Эмуляция ALT через пакет синхронизации игрока (1024 = Enter/Alt на пикапе)
function sampev.onSendPlayerSync(data)
    if state.send_alt_pulse then
        data.keysData = bit.bor(data.keysData, 1024)
        state.send_alt_pulse = false
    end
end

-- Реальный учет банковских поступлений и зарплаты (PayDay / депозит / перевод на банк)
function sampev.onServerMessage(color, text)
    if not config.track_bank_chat or not text or text == "" then return end
    local utf_text = encoding.UTF8(text):gsub("{%x%x%x%x%x%x}", "")
    local lower = utf8_lower(utf_text)

    local is_bank_credit =
        lower:find("на ваш банковский счет") or
        lower:find("банковский счет пополн") or
        lower:find("пополнение счета") or
        lower:find("поступило на счет") or
        lower:find("за этот час вы заработали") or
        lower:find("зарплата в организации") or
        lower:find("сумма депозита:") or
        (lower:find("вы получили") and (lower:find("на банк") or lower:find("объявлен") or lower:find("редакт")))

    if is_bank_credit then
        local amt = parse_money_from_text(utf_text)
        if amt > 0 then
            session.bank_earned = session.bank_earned + amt
            session.net_profit = session.net_profit + amt
            local day = cfg.ensure_day(cfg.get_today_key())
            day.bank_earned = day.bank_earned + amt
            day.net_profit = day.net_profit + amt
            session.stats_dirty = true
            record_income_graph(amt)
        end
    end
end

-- ============================================================================
-- ТЕМА И СТИЛЬ MIMGUI
-- ============================================================================
local function apply_base_style()
    local style = imgui.GetStyle()
    local colors = style.Colors
    local clr = imgui.Col

    style.WindowRounding = 11.0
    style.ChildRounding = 8.0
    style.FrameRounding = 6.0
    style.PopupRounding = 7.0
    style.GrabRounding = 5.0
    style.ScrollbarRounding = 5.0
    style.WindowBorderSize = 1.0
    style.ChildBorderSize = 1.0
    style.FrameBorderSize = 0.0
    style.WindowPadding = imgui.ImVec2(14, 14)
    style.FramePadding = imgui.ImVec2(9, 6)
    style.ItemSpacing = imgui.ImVec2(8, 8)
    style.AntiAliasedLines = true
    style.AntiAliasedFill = true
    style.CurveTessellationTol = 0.25

    colors[clr.WindowBg]       = imgui.ImVec4(0.055, 0.068, 0.098, 0.96)
    colors[clr.ChildBg]        = imgui.ImVec4(0.080, 0.096, 0.138, 0.95)
    colors[clr.PopupBg]        = imgui.ImVec4(0.075, 0.090, 0.130, 0.98)
    colors[clr.Border]         = imgui.ImVec4(0.18, 0.22, 0.30, 0.65)
    colors[clr.FrameBg]        = imgui.ImVec4(0.11, 0.135, 0.195, 1.00)
    colors[clr.FrameBgHovered] = imgui.ImVec4(0.15, 0.185, 0.265, 1.00)
    colors[clr.FrameBgActive]  = imgui.ImVec4(0.19, 0.230, 0.320, 1.00)
    colors[clr.TitleBg]        = imgui.ImVec4(0.055, 0.068, 0.098, 1.00)
    colors[clr.TitleBgActive]  = imgui.ImVec4(0.068, 0.084, 0.122, 1.00)
    colors[clr.Text]           = imgui.ImVec4(0.93, 0.95, 0.99, 1.00)
    colors[clr.TextDisabled]   = imgui.ImVec4(0.48, 0.52, 0.61, 1.00)
    colors[clr.Separator]      = imgui.ImVec4(0.20, 0.24, 0.32, 0.50)
end

local function update_dynamic_accent(dt)
    local target = cfg.ACCENT_PRESETS[config.accent] or cfg.ACCENT_PRESETS.Blue
    local ar, ag, ab = ui.step_accent(target, dt)
    local colors = imgui.GetStyle().Colors
    local clr = imgui.Col

    colors[clr.Button]           = imgui.ImVec4(ar, ag, ab, 0.85)
    colors[clr.ButtonHovered]    = imgui.ImVec4(math.min(1, ar + 0.08), math.min(1, ag + 0.08), math.min(1, ab + 0.08), 1.00)
    colors[clr.ButtonActive]     = imgui.ImVec4(math.max(0, ar - 0.08), math.max(0, ag - 0.08), math.max(0, ab - 0.08), 1.00)
    colors[clr.Header]           = imgui.ImVec4(ar, ag, ab, 0.35)
    colors[clr.HeaderHovered]    = imgui.ImVec4(ar, ag, ab, 0.60)
    colors[clr.HeaderActive]     = imgui.ImVec4(ar, ag, ab, 0.85)
    colors[clr.CheckMark]        = imgui.ImVec4(ar, ag, ab, 1.00)
    colors[clr.SliderGrab]       = imgui.ImVec4(ar, ag, ab, 0.90)
    colors[clr.SliderGrabActive] = imgui.ImVec4(ar, ag, ab, 1.00)
    return ar, ag, ab
end

imgui.OnInitialize(function()
    imgui.GetIO().IniFilename = nil
    load_config()
    apply_base_style()
    update_dynamic_accent(1.0)
end)

local function calc_per_hour()
    local earned = (session.cash_earned or 0) + (session.bank_earned or 0)
    local elapsed_h = math.max(180, os.time() - session.start_time) / 3600
    return earned / elapsed_h
end

-- ============================================================================
-- 1. МИНИ-HUD СЛЕВА ВНИЗУ (КАК НА ВИДЕО)
-- ============================================================================
imgui.OnFrame(
    function() return config.show_hud end,
    function()
        local io = imgui.GetIO()
        local dt = io.DeltaTime
        update_dynamic_accent(dt)

        anim.pulse_glow = anim.pulse_glow + dt * 2.2 * anim.pulse_dir
        if anim.pulse_glow > 1.0 then anim.pulse_glow = 1.0; anim.pulse_dir = -1 end
        if anim.pulse_glow < 0.25 then anim.pulse_glow = 0.25; anim.pulse_dir = 1 end

        local sw, sh = io.DisplaySize.x, io.DisplaySize.y
        imgui.SetNextWindowPos(imgui.ImVec2(14, sh - 108), imgui.Cond.Always)
        imgui.SetNextWindowSize(imgui.ImVec2(220, 92), imgui.Cond.Always)

        local flags = imgui.WindowFlags.NoTitleBar + imgui.WindowFlags.NoResize +
                      imgui.WindowFlags.NoMove + imgui.WindowFlags.NoScrollbar +
                      imgui.WindowFlags.NoFocusOnAppearing
        imgui.PushStyleVarFloat(imgui.StyleVar.WindowRounding, 8.0)
        imgui.PushStyleColor(imgui.Col.WindowBg, imgui.ImVec4(0.05, 0.065, 0.095, 0.86))

        if imgui.Begin("##SmiHudOverlay", nil, flags) then
            local per_hour = calc_per_hour()
            local p_col = session.net_profit >= 0 and imgui.ImVec4(0.22, 0.88, 0.50, 1.0) or imgui.ImVec4(0.95, 0.35, 0.35, 1.0)

            imgui.TextColored(p_col, format_signed_money(session.net_profit))
            imgui.SameLine(116)
            imgui.TextDisabled(format_per_hour(per_hour))

            imgui.Text(string.format("Ads: %d", session.published + session.rejected))
            imgui.SameLine(116)
            imgui.TextDisabled(string.format("Cache: %d", cfg.count_cache()))

            imgui.Separator()
            if not config.script_enabled then
                imgui.TextColored(imgui.ImVec4(0.65, 0.68, 0.74, 0.95), u8"○ OFF")
            elseif config.auto_catch then
                imgui.TextColored(imgui.ImVec4(0.20, 0.92, 0.45, anim.pulse_glow), u8"● AUTO")
            else
                imgui.TextColored(imgui.ImVec4(0.92, 0.32, 0.32, 0.95), u8"○ MANUAL")
            end
            imgui.SameLine(116)
            imgui.TextDisabled("[F3] Menu")
        end
        imgui.End()
        imgui.PopStyleColor()
        imgui.PopStyleVar()
    end
).HideCursor = true

local function get_island_scale(io)
    local auto_sc = math.max(0.75, math.min(1.35, io.DisplaySize.y / 1080.0))
    local user_sc = config.island_scale or 1.0
    return auto_sc * user_sc
end

local function get_island_metric()
    local mode = config.island_display_mode
    if not mode then
        mode = config.island_show_profit and "profit" or "off"
    end
    if mode == "off" then return nil, nil end

    if mode == "per_hour" then
        local per_hour = calc_per_hour()
        return format_per_hour(per_hour), ui.col32(0.24, 0.90, 0.52, 1.0)
    elseif mode == "ads" then
        return string.format("Ads: %d", session.published + session.rejected), ui.col32(0.78, 0.85, 0.96, 1.0)
    else
        local col = session.net_profit >= 0
            and ui.col32(0.24, 0.90, 0.52, 1.0)
            or ui.col32(0.95, 0.36, 0.36, 1.0)
        return format_signed_money(session.net_profit), col
    end
end

-- ============================================================================
-- 2A. ОСТРОВОК В ПОКОЕ (ИДЕАЛЬНО ГЛАДКАЯ КАПСУЛА БЕЗ ЗАХВАТА МЫШИ)
-- ============================================================================
imgui.OnFrame(
    function()
        return config.island_always_show and not state.ad_popup_open[0] and anim.popup_alpha < 0.05
    end,
    function()
        local io = imgui.GetIO()
        local dt = io.DeltaTime
        local ar, ag, ab = update_dynamic_accent(dt)

        anim.pulse_glow = anim.pulse_glow + dt * 2.2 * anim.pulse_dir
        if anim.pulse_glow > 1.0 then anim.pulse_glow = 1.0; anim.pulse_dir = -1 end
        if anim.pulse_glow < 0.25 then anim.pulse_glow = 0.25; anim.pulse_dir = 1 end

        local sw, sh = io.DisplaySize.x, io.DisplaySize.y
        local sc = get_island_scale(io)
        local metric_txt, metric_col = get_island_metric()
        local base_w = metric_txt and 272.0 or 148.0
        local target_w = math.min(base_w * sc, sw - 40.0)
        local target_h = 34.0 * sc

        anim.island_w = ui.damp(anim.island_w, target_w, 12.0, dt)
        anim.island_h = ui.damp(anim.island_h, target_h, 12.0, dt)
        anim.island_round = ui.damp(anim.island_round, anim.island_h * 0.5, 12.0, dt)

        local top_y = math.max(10.0, sh * 0.014)
        imgui.SetNextWindowPos(imgui.ImVec2(sw * 0.5, top_y), imgui.Cond.Always, imgui.ImVec2(0.5, 0.0))
        imgui.SetNextWindowSize(imgui.ImVec2(anim.island_w, anim.island_h), imgui.Cond.Always)

        local no_bg = (imgui.WindowFlags and imgui.WindowFlags.NoBackground) or 128
        local flags = imgui.WindowFlags.NoTitleBar + imgui.WindowFlags.NoResize +
                      imgui.WindowFlags.NoMove + imgui.WindowFlags.NoScrollbar +
                      imgui.WindowFlags.NoInputs + imgui.WindowFlags.NoFocusOnAppearing + no_bg
        imgui.PushStyleVarFloat(imgui.StyleVar.WindowBorderSize, 0.0)
        imgui.PushStyleVarVec2(imgui.StyleVar.WindowPadding, imgui.ImVec2(0, 0))
        imgui.PushStyleColor(imgui.Col.WindowBg, imgui.ImVec4(0, 0, 0, 0))

        if imgui.Begin("##DynamicIslandIdle", nil, flags) then
            local dl = imgui.GetWindowDrawList()
            local wp = imgui.GetWindowPos()
            local ws = imgui.GetWindowSize()

            ui.draw_smooth_box(
                dl,
                wp,
                imgui.ImVec2(wp.x + ws.x, wp.y + ws.y),
                anim.island_round,
                ui.col32(0.04, 0.048, 0.072, 0.94),
                ui.col32(ar, ag, ab, 0.55),
                1.1,
                { ar, ag, ab },
                1.0
            )

            local pad_x = math.max(14.0, 16.0 * sc)
            local cy = wp.y + ws.y * 0.5
            local dot_r = math.max(3.4, 4.0 * sc)
            local dot_col = not config.script_enabled
                and ui.col32(0.55, 0.58, 0.64, 0.95)
                or (config.auto_catch
                    and ui.col32(0.20, 0.92, 0.45, anim.pulse_glow)
                    or ui.col32(0.92, 0.32, 0.32, 0.95))
            dl:AddCircleFilled(imgui.ImVec2(wp.x + pad_x + dot_r, cy), dot_r, dot_col, 24)

            local status_txt = (not config.script_enabled) and "OFF" or (config.auto_catch and "NewsAI" or "MANUAL")
            local lh = imgui.GetTextLineHeight()
            dl:AddText(imgui.ImVec2(wp.x + pad_x + dot_r * 2 + 8.0, cy - lh * 0.5), ui.col32(0.94, 0.96, 1.0, 1.0), status_txt)

            if metric_txt then
                local tw = imgui.CalcTextSize(metric_txt).x
                dl:AddText(imgui.ImVec2(wp.x + ws.x - pad_x - tw, cy - lh * 0.5), metric_col, metric_txt)
            end
        end
        imgui.End()

        imgui.PopStyleColor()
        imgui.PopStyleVar(2)
    end
).HideCursor = true

-- ============================================================================
-- 2B. ОСТРОВОК ПРИ ПРИШЕДШЕМ ОБЪЯВЛЕНИИ (ГЛАДКОЕ РАСШИРЕНИЕ + ВЫРАВНИВАНИЕ)
-- ============================================================================
imgui.OnFrame(
    function() return state.ad_popup_open[0] or anim.popup_alpha > 0.01 end,
    function()
        local io = imgui.GetIO()
        local dt = io.DeltaTime
        local ar, ag, ab = update_dynamic_accent(dt)

        anim.popup_alpha  = ui.damp(anim.popup_alpha, state.ad_popup_open[0] and 1.0 or 0.0, 14.0, dt)
        anim.loading_fade = ui.damp(anim.loading_fade, state.is_loading and 1.0 or 0.0, 13.0, dt)
        anim.result_fade  = ui.damp(anim.result_fade, (not state.is_loading and state.active_ad) and 1.0 or 0.0, 13.0, dt)

        local sw, sh = io.DisplaySize.x, io.DisplaySize.y
        local sc = get_island_scale(io)
        local idle_w = math.min((get_island_metric() and 272.0 or 148.0) * sc, sw - 40.0)
        local idle_h = 34.0 * sc

        local active_w = math.min(585.0 * sc, sw - 40.0)
        local active_h = math.min(
            state.is_loading and math.max(204.0, 212.0 * sc) or math.max(298.0, 312.0 * sc),
            sh - 32.0
        )

        local target_w = state.ad_popup_open[0] and active_w or idle_w
        local target_h = state.ad_popup_open[0] and active_h or idle_h
        local target_r = state.ad_popup_open[0] and (22.0 * sc) or (idle_h * 0.5)

        anim.island_w = ui.damp(anim.island_w, target_w, 14.0, dt)
        anim.island_h = ui.damp(anim.island_h, target_h, 15.0, dt)
        anim.island_round = ui.damp(anim.island_round, target_r, 14.0, dt)

        if state.auto_pub_active and not state.auto_pub_paused and state.active_ad and not state.is_loading then
            state.auto_pub_remaining = state.auto_pub_remaining - dt
            if state.auto_pub_remaining <= 0.0 then
                state.auto_pub_remaining = 0.0
                state.auto_pub_active = false
                publish_or_reject_ad()
                return
            end
        end

        local top_y = math.max(10.0, sh * 0.014)
        local pad_x = math.max(12.0, 15.0 * sc)
        local pad_y = math.max(10.0, 11.0 * sc)

        imgui.SetNextWindowPos(imgui.ImVec2(sw * 0.5, top_y), imgui.Cond.Always, imgui.ImVec2(0.5, 0.0))
        imgui.SetNextWindowSize(imgui.ImVec2(anim.island_w, anim.island_h), imgui.Cond.Always)
        imgui.PushStyleVarFloat(imgui.StyleVar.Alpha, anim.popup_alpha)
        imgui.PushStyleVarFloat(imgui.StyleVar.WindowBorderSize, 0.0)
        imgui.PushStyleVarVec2(imgui.StyleVar.WindowPadding, imgui.ImVec2(pad_x, pad_y))
        imgui.PushStyleColor(imgui.Col.WindowBg, imgui.ImVec4(0, 0, 0, 0))

        local no_bg = (imgui.WindowFlags and imgui.WindowFlags.NoBackground) or 128
        local flags = imgui.WindowFlags.NoTitleBar + imgui.WindowFlags.NoResize +
                      imgui.WindowFlags.NoMove + imgui.WindowFlags.NoScrollbar +
                      imgui.WindowFlags.NoCollapse + no_bg
        if imgui.Begin("##DynamicIslandActive", state.ad_popup_open, flags) then
            local dl = imgui.GetWindowDrawList()
            local wp = imgui.GetWindowPos()
            local ws = imgui.GetWindowSize()

            ui.draw_smooth_box(
                dl,
                wp,
                imgui.ImVec2(wp.x + ws.x, wp.y + ws.y),
                anim.island_round,
                ui.col32(0.042, 0.052, 0.078, 0.96 * anim.popup_alpha),
                ui.col32(ar, ag, ab, 0.62 * anim.popup_alpha),
                1.2,
                { ar, ag, ab },
                anim.popup_alpha
            )

            local avail_w = imgui.GetContentRegionAvail().x
            local hdr_y = imgui.GetCursorScreenPos().y
            local lh = imgui.GetTextLineHeight()

            -- Шапка островка с точным вертикальным центрированием
            dl:AddCircleFilled(imgui.ImVec2(wp.x + pad_x + 4.5, hdr_y + 10.0), 4.0, ui.col32(ar, ag, ab, anim.popup_alpha), 20)
            dl:AddText(imgui.ImVec2(wp.x + pad_x + 15.0, hdr_y + (20.0 - lh) * 0.5), ui.col32(0.94, 0.96, 1.0, anim.popup_alpha), u8("Объявление от " .. state.ad_author))

            local id_txt = string.format("#%d", state.dialog_id)
            local id_w = imgui.CalcTextSize(id_txt).x
            dl:AddText(imgui.ImVec2(wp.x + ws.x - pad_x - 28.0 - id_w, hdr_y + (20.0 - lh) * 0.5), ui.col32(0.50, 0.55, 0.64, anim.popup_alpha), id_txt)

            imgui.SetCursorPosX(ws.x - pad_x - 22.0)
            if ui.button("island_close", imgui.ImVec2(22, 20), "x", {
                bg = { 0.16, 0.18, 0.24, 0.75 }, bg_hover = { 0.80, 0.24, 0.28, 1.0 },
                border_col = { 0.80, 0.30, 0.32 }, rounding = 6.0, alpha = anim.popup_alpha
            }) then
                finish_ad_dialog()
            end

            imgui.Spacing()

            -- Исходный текст от игрока
            imgui.BeginChild("##IslandRawBox", imgui.ImVec2(-1, math.max(38.0, 42.0 * sc)), true)
            imgui.PushTextWrapPos(0.0)
            imgui.TextUnformatted(u8(state.ad_raw_text))
            imgui.PopTextWrapPos()
            imgui.EndChild()

            imgui.Spacing()

            -- ПЛАВНОЕ ПОЯВЛЕНИЕ РЕЗУЛЬТАТА В ПОЛЕ ВВОДА (можно срочно править на паузе)
            if anim.result_fade > 0.03 then
                imgui.PushStyleVarFloat(imgui.StyleVar.Alpha, anim.popup_alpha * anim.result_fade)
                imgui.TextDisabled(u8"Результат ИИ (доступно редактирование):")
                imgui.PushItemWidth(-1)
                if imgui.InputText("##IslandEditInput", ad_input_buf, 512) then
                    if state.auto_pub_active then state.auto_pub_paused = true end
                end
                imgui.PopItemWidth()
                imgui.PopStyleVar()
            end

            -- АНИМИРОВАННЫЙ БЛОК ПРОГРУЗКИ (пока грузится — занимает место; при ответе уступает полю ввода)
            if state.is_loading and anim.loading_fade > 0.03 then
                local bar_h = math.max(32.0, 36.0 * sc) * anim.loading_fade
                ui.loading_bar("ad_loader", avail_w, bar_h, os.clock() - state.loading_start, anim.popup_alpha * anim.loading_fade)
                imgui.Spacing()
            end

            -- 3 КНОПКИ (желтая пауза с обратным баром справа налево + Отправить / Отклонить)
            if anim.result_fade > 0.03 then
                local a_btn = anim.popup_alpha * anim.result_fade

                if state.auto_pub_active then
                    local pause_lbl = state.auto_pub_paused
                        and string.format("Пауза — редактируйте текст (нажмите для запуска · %.1fs)", state.auto_pub_remaining)
                        or string.format("Нажмите, чтобы приостановить автопубликацию (%.1fs)", state.auto_pub_remaining)
                    if ui.countdown_pause_button("pause_autopub", avail_w, 34.0 * sc, u8(pause_lbl),
                        state.auto_pub_remaining, config.auto_publish_delay, state.auto_pub_paused, a_btn) then
                        state.auto_pub_paused = not state.auto_pub_paused
                    end
                    imgui.Spacing()
                else
                    local st_col = is_reject_text(state.ad_ai_text)
                        and imgui.ImVec4(0.95, 0.38, 0.38, a_btn)
                        or imgui.ImVec4(0.25, 0.88, 0.50, a_btn)
                    imgui.TextColored(st_col, "%s", u8("● " .. state.ad_status))
                    imgui.Spacing()
                end

                local half_w = (avail_w - 10) * 0.5
                if ui.button("popup_send", imgui.ImVec2(half_w, 34.0 * sc), u8"Отправить", {
                    bg = { ar, ag, ab, 0.90 },
                    bg_hover = { math.min(1, ar + 0.1), math.min(1, ag + 0.1), math.min(1, ab + 0.1), 1.0 },
                    alpha = a_btn
                }) then
                    publish_or_reject_ad()
                end

                imgui.SameLine()
                if ui.button("popup_reject", imgui.ImVec2(half_w, 34.0 * sc), u8"Отклонить", {
                    bg = { 0.22, 0.16, 0.19, 0.95 },
                    bg_hover = { 0.82, 0.24, 0.28, 1.0 },
                    border_col = { 0.85, 0.30, 0.32 },
                    alpha = a_btn
                }) then
                    local cur = ffi.string(ad_input_buf)
                    if is_reject_text(cur) then
                        publish_or_reject_ad("Отказ ПРО")
                    else
                        publish_or_reject_ad("Отказ ПРО")
                    end
                end
            else
                if ui.button("popup_cancel_wait", imgui.ImVec2(avail_w, 32.0 * sc), u8"Отклонить", {
                    bg = { 0.18, 0.16, 0.20, 0.90 },
                    bg_hover = { 0.78, 0.24, 0.28, 1.0 },
                    border_col = { 0.80, 0.28, 0.30 },
                    alpha = anim.popup_alpha
                }) then
                    publish_or_reject_ad("Отказ ПРО")
                end
            end
        end
        imgui.End()

        imgui.PopStyleColor()
        imgui.PopStyleVar(3)
    end
)

-- ============================================================================
-- 3. ГЛАВНОЕ ОКНО (NEWSAI [F3])
-- ============================================================================
imgui.OnFrame(
    function() return state.main_open[0] or anim.main_alpha > 0.01 end,
    function()
        local io = imgui.GetIO()
        local dt = io.DeltaTime
        local ar, ag, ab = update_dynamic_accent(dt)

        anim.main_alpha = ui.lerp(anim.main_alpha, state.main_open[0] and 1.0 or 0.0, dt * 11.0)

        local sw, sh = io.DisplaySize.x, io.DisplaySize.y
        imgui.SetNextWindowPos(imgui.ImVec2(sw * 0.5, sh * 0.5), imgui.Cond.FirstUseEver, imgui.ImVec2(0.5, 0.5))
        imgui.SetNextWindowSize(imgui.ImVec2(840, 520), imgui.Cond.FirstUseEver)
        imgui.PushStyleVarFloat(imgui.StyleVar.Alpha, anim.main_alpha)

        if imgui.Begin(u8"NewsAI v1.1.1 [F3]", state.main_open, imgui.WindowFlags.NoCollapse) then
            ui.draw_snow(imgui.GetWindowPos(), imgui.GetWindowSize(), dt, config.snow_anim)

            -- Кастомная верхняя панель вкладок с плавно скользящей нижней полоской
            state.main_tab = ui.tab_bar("main_tabs", { "Editor", "Cache", "Stats", "Visuals", "Settings", "Learn", "Info" }, state.main_tab)
            imgui.SameLine(imgui.GetWindowWidth() - 95)
            imgui.TextColored(imgui.ImVec4(ar, ag, ab, 1.0), "[F3] Menu")
            imgui.Separator()
            imgui.Spacing()

            -- ================================================================
            -- ВКЛАДКА 1: EDITOR
            -- ================================================================
            if state.main_tab == 1 then
                imgui.BeginChild("##EditorBox", imgui.ImVec2(-1, 0), true)
                imgui.TextDisabled(u8"РЕЖИМ РАБОТЫ")
                local c_en, v_en = ui.toggle("ed_script_enabled", "Включить скрипт", config.script_enabled)
                if c_en then
                    config.script_enabled = v_en
                    if not v_en then
                        state.auto_pub_active = false
                        state.auto_pub_paused = false
                    end
                    cfg.save()
                end
                local c1, v1 = ui.toggle("ed_catch", "Авто-редактирование + Ловля", config.auto_catch)
                if c1 then config.auto_catch = v1; cfg.save() end

                imgui.TextDisabled(u8"Режим автоловли:")
                imgui.SameLine(180)
                if ui.button("ed_mode_pickup", imgui.ImVec2(140, 26), u8"На пикапе (ALT)", {
                    bg = (config.catch_mode == "pickup") and { ar, ag, ab, 0.90 } or { 0.12, 0.14, 0.20, 0.90 }
                }) then
                    config.catch_mode = "pickup"; cfg.save()
                end
                imgui.SameLine()
                if ui.button("ed_mode_cmd", imgui.ImVec2(125, 26), u8"/newsredak", {
                    bg = (config.catch_mode == "newsredak") and { ar, ag, ab, 0.90 } or { 0.12, 0.14, 0.20, 0.90 }
                }) then
                    config.catch_mode = "newsredak"; cfg.save()
                end

                local cvip, vvip = ui.toggle("ed_vip", "Редактировать VIP объявления", config.catch_vip)
                if cvip then config.catch_vip = vvip; cfg.save() end

                local cpoll, vpoll = ui.toggle("ed_poll", "Авто-нажатие (ALT / /newsredak)", config.auto_poll)
                if cpoll then config.auto_poll = vpoll; cfg.save() end

                local cbg, vbg = ui.toggle("ed_bg", "Работа в свернутом режиме (Anti-AFK)", config.work_in_background)
                if cbg then
                    config.work_in_background = vbg
                    set_work_in_background(vbg)
                    cfg.save()
                end

                local c2, v2 = ui.toggle("ed_conf", "Подтверждение редакции (всплывающее окно)", config.confirm_edit)
                if c2 then config.confirm_edit = v2; cfg.save() end

                local c3, v3 = ui.toggle("ed_autopub", "Автопубликация по таймеру (с паузой)", config.auto_publish)
                if c3 then config.auto_publish = v3; cfg.save() end

                imgui.Spacing()
                imgui.Separator()
                imgui.Spacing()

                imgui.TextDisabled(u8"СТАТУС СИСТЕМЫ")
                if config.script_enabled then
                    imgui.TextColored(imgui.ImVec4(0.20, 0.92, 0.45, anim.pulse_glow), u8"● Асинхронный AI Worker активен (effil)")
                else
                    imgui.TextColored(imgui.ImVec4(0.92, 0.32, 0.32, 0.95), u8"● Скрипт выключен")
                end

                imgui.Spacing()
                imgui.Separator()
                imgui.Spacing()

                imgui.TextDisabled(u8"ИНФОРМАЦИЯ СЕССИИ")
                imgui.Text(u8"В кэше:");           imgui.SameLine(180); imgui.Text(string.format("%d записей", cfg.count_cache()))
                imgui.Text(u8"Опубликовано:");     imgui.SameLine(180); imgui.Text(tostring(session.published))
                imgui.Text(u8"Отклонено:");        imgui.SameLine(180); imgui.Text(tostring(session.rejected))
                imgui.Text(u8"Время сессии:");     imgui.SameLine(180); imgui.Text(format_duration(os.time() - session.start_time))
                imgui.Text(u8"Активная модель:");  imgui.SameLine(180); imgui.TextColored(imgui.ImVec4(ar, ag, ab, 1.0), "%s", config.model)
                imgui.Text(u8"Последний ответ:");  imgui.SameLine(180); imgui.TextUnformatted(state.ai_worker_state)

                imgui.Spacing()
                imgui.Separator()
                imgui.Spacing()
                imgui.TextDisabled(u8"Тестовая симуляция окна объявления:")
                if ui.button("sim1", imgui.ImVec2(230, 32), u8"Тест: вьетнамка +12 90kk") then
                    state.active_ad = true; state.dialog_id = 9999; state.ad_author = "Rick_Grimes"
                    state.ad_raw_text = "продам вьетнамку +12 90kk"
                    start_ai_edit(state.ad_raw_text)
                end
                imgui.SameLine()
                if ui.button("sim2", imgui.ImVec2(210, 32), u8"Тест: привет штату") then
                    state.active_ad = true; state.dialog_id = 9999; state.ad_author = "Sam_Mason"
                    state.ad_raw_text = "привет всему штату от рика"
                    start_ai_edit(state.ad_raw_text)
                end
                imgui.SameLine()
                if ui.button("sim3", imgui.ImVec2(230, 32), u8"Тест: толстое тело (отказ)") then
                    state.active_ad = true; state.dialog_id = 9999; state.ad_author = "Troll_Player"
                    state.ad_raw_text = "продам очень толстое тело"
                    start_ai_edit(state.ad_raw_text)
                end
                imgui.EndChild()

            -- ================================================================
            -- ВКЛАДКА 2: CACHE
            -- ================================================================
            elseif state.main_tab == 2 then
                imgui.TextDisabled(u8"УПРАВЛЕНИЕ КЭШЕМ")
                if ui.button("cache_clear", imgui.ImVec2(140, 30), u8"Очистить кэш", {
                    bg = { 0.78, 0.22, 0.25, 0.90 }, bg_hover = { 0.90, 0.28, 0.30, 1.0 }, border_col = { 0.90, 0.3, 0.3 }
                }) then
                    config.cache = {}
                    cfg.save()
                end
                imgui.SameLine()
                if ui.button("cache_save", imgui.ImVec2(130, 30), u8"Сохранить", {
                    bg = { 0.16, 0.68, 0.40, 0.90 }, bg_hover = { 0.20, 0.80, 0.48, 1.0 }, border_col = { 0.20, 0.85, 0.50 }
                }) then
                    cfg.save()
                    notify_chat(true, 0x22C55E, "[NewsAI] Кэш сохранен в cache.json")
                end

                imgui.Spacing()
                imgui.PushItemWidth(-1)
                imgui.InputTextWithHint("##CacheSearch", u8"Поиск по кэшу...", cache_search_buf, 256)
                imgui.PopItemWidth()
                imgui.Spacing()

                local filter = normalize_key(ffi.string(cache_search_buf))
                imgui.BeginChild("##CacheList", imgui.ImVec2(-1, 0), true)
                local shown = 0
                local to_delete = nil
                for k, v in pairs(config.cache) do
                    if filter == "" or k:find(filter, 1, true) or v:lower():find(filter, 1, true) then
                        shown = shown + 1
                        imgui.BeginChild("##CacheItem_" .. shown, imgui.ImVec2(-1, 56), true)
                        imgui.TextDisabled("%s", u8(k))
                        imgui.SameLine(imgui.GetContentRegionAvail().x - 26)
                        if ui.button("cdel_" .. shown, imgui.ImVec2(24, 22), "x", {
                            bg = { 0.72, 0.20, 0.24, 0.85 }, bg_hover = { 0.92, 0.26, 0.30, 1.0 }, border_col = { 0.9, 0.3, 0.3 }
                        }) then
                            to_delete = k
                        end
                        imgui.TextColored(imgui.ImVec4(0.25, 0.88, 0.50, 1.0), "%s", u8(v))
                        imgui.EndChild()
                        if shown >= 80 then break end
                    end
                end
                if to_delete then config.cache[to_delete] = nil; cfg.save() end
                if shown == 0 then imgui.TextDisabled(u8"Кэш пуст или ничего не найдено.") end
                imgui.EndChild()

            -- ================================================================
            -- ВКЛАДКА 3: STATS
            -- ================================================================
            elseif state.main_tab == 3 then
                local days = cfg.get_available_days()
                local num_days = #days
                if not state.stats_day_idx or state.stats_day_idx < 1 or state.stats_day_idx > num_days then
                    state.stats_day_idx = num_days
                end

                imgui.BeginChild("##StatsWrap", imgui.ImVec2(-1, 0), false)
                local cur_day_meta = days[state.stats_day_idx] or { key = cfg.get_today_key(), label = "Сегодня" }
                local day_data = cfg.ensure_day(cur_day_meta.key)

                imgui.TextDisabled(u8("СТАТИСТИКА · " .. cur_day_meta.label))
                imgui.SameLine(imgui.GetContentRegionAvail().x - 285)
                day_slider_buf[0] = state.stats_day_idx
                imgui.PushItemWidth(285)
                if num_days <= 1 then
                    imgui.SliderInt("##StatsDaySlider", day_slider_buf, 1, 1, u8(cur_day_meta.label .. " (нет истории)"))
                else
                    if imgui.SliderInt("##StatsDaySlider", day_slider_buf, 1, num_days, u8(cur_day_meta.label)) then
                        state.stats_day_idx = math.max(1, math.min(num_days, day_slider_buf[0]))
                    end
                end
                imgui.PopItemWidth()

                local cw = (imgui.GetContentRegionAvail().x - 24) / 4
                local function StatCard(lbl, val, col)
                    imgui.BeginChild("##Stat_" .. lbl, imgui.ImVec2(cw, 56), true)
                    imgui.TextDisabled("%s", u8(lbl))
                    imgui.TextColored(col, "%s", u8(val))
                    imgui.EndChild()
                end
                StatCard("Опубликовано", tostring(day_data.published), imgui.ImVec4(0.25, 0.88, 0.50, 1.0))
                imgui.SameLine()
                StatCard("Отклонено", tostring(day_data.rejected), imgui.ImVec4(0.95, 0.35, 0.35, 1.0))
                imgui.SameLine()
                local prof_col = day_data.net_profit >= 0 and imgui.ImVec4(0.25, 0.88, 0.50, 1.0) or imgui.ImVec4(0.95, 0.35, 0.35, 1.0)
                StatCard("Чистая прибыль", format_signed_money(day_data.net_profit), prof_col)
                imgui.SameLine()
                StatCard("Наличные / Банк", string.format("%s / %s", format_money(day_data.cash_earned), format_money(day_data.bank_earned)), imgui.ImVec4(ar, ag, ab, 1.0))

                local function fmt_axis(v)
                    v = math.floor(v or 0)
                    if v >= 1000000 then return string.format("$%.1fM", v / 1000000):gsub("%.0M", "M") end
                    if v >= 1000 then return string.format("$%.0fK", v / 1000) end
                    return "$" .. tostring(v)
                end

                -- 1. График за последние 60 минут (плавная анимация + наведение)
                local now_ts = os.time()
                local cur_min_ep = math.floor(now_ts / 60)
                local min_vals = {}
                local target_min_max = 1
                local sum_60m = 0
                local peak_60m = 0
                for i = 1, 60 do
                    local ep = cur_min_ep - (60 - i)
                    local v = session.minute_buckets[ep] or 0
                    min_vals[i] = v
                    sum_60m = sum_60m + v
                    if v > peak_60m then peak_60m = v end
                    if v > target_min_max then target_min_max = v end
                end
                anim.min_max = ui.damp(anim.min_max, target_min_max, 9.0, dt)
                local disp_min_max = math.max(1.0, anim.min_max)

                imgui.Spacing()
                imgui.TextDisabled(u8(string.format("ДОХОД ЗА 60 МИНУТ (LIVE) · Сумма: %s · Пик: %s/мин",
                    format_signed_money(sum_60m), format_money(peak_60m))))
                imgui.BeginChild("##Graph60", imgui.ImVec2(-1, 108), true)
                local draw = imgui.GetWindowDrawList()
                local gp = imgui.GetCursorScreenPos()
                local gs = imgui.GetContentRegionAvail()
                local pad_l, pad_r, pad_t, pad_b = 46, 8, 8, 16
                local gw = math.max(20, gs.x - pad_l - pad_r)
                local gh = math.max(20, gs.y - pad_t - pad_b)
                local gx0, gy0 = gp.x + pad_l, gp.y + pad_t
                local gy1 = gy0 + gh

                for _, frac in ipairs({ 0.0, 0.5, 1.0 }) do
                    local ly = gy1 - gh * frac
                    draw:AddLine(imgui.ImVec2(gx0, ly), imgui.ImVec2(gx0 + gw, ly), ui.col32(0.35, 0.42, 0.55, 0.22), 1.0)
                    draw:AddText(imgui.ImVec2(gp.x + 2, ly - 6), ui.col32(0.55, 0.60, 0.70, 0.85), fmt_axis(disp_min_max * frac))
                end

                local bar_step = gw / 60
                local hovered_60 = nil
                local mp = io.MousePos
                if imgui.IsWindowHovered() and mp.x >= gx0 and mp.x <= gx0 + gw and mp.y >= gp.y and mp.y <= gp.y + gs.y then
                    hovered_60 = math.max(1, math.min(60, math.floor((mp.x - gx0) / bar_step) + 1))
                end

                for i = 1, 60 do
                    anim.min_bars[i] = ui.damp(anim.min_bars[i] or 0.0, min_vals[i], 11.0, dt)
                    local frac = math.min(1.0, anim.min_bars[i] / disp_min_max)
                    local bh = math.max(2.0, frac * gh)
                    local x1 = gx0 + (i - 1) * bar_step + 1.0
                    local x2 = math.max(x1 + 1.5, gx0 + i * bar_step - 1.5)
                    local y1 = gy1 - bh
                    local is_hov = (hovered_60 == i)
                    local col_top = is_hov and ui.col32(1.0, 1.0, 1.0, 0.95) or ui.col32(ar, ag, ab, 0.95)
                    local col_bot = ui.col32(ar, ag, ab, is_hov and 0.85 or 0.38)
                    draw:AddRectFilledMultiColor(imgui.ImVec2(x1, y1), imgui.ImVec2(x2, gy1), col_top, col_top, col_bot, col_bot)
                    if is_hov then
                        local cx = (x1 + x2) * 0.5
                        draw:AddLine(imgui.ImVec2(cx, gy0), imgui.ImVec2(cx, gy1), ui.col32(1.0, 1.0, 1.0, 0.35), 1.0)
                    end
                end

                draw:AddText(imgui.ImVec2(gx0, gy1 + 2), ui.col32(0.50, 0.55, 0.65, 0.85), "-60m")
                draw:AddText(imgui.ImVec2(gx0 + gw * 0.5 - 12, gy1 + 2), ui.col32(0.50, 0.55, 0.65, 0.85), "-30m")
                draw:AddText(imgui.ImVec2(gx0 + gw - 36, gy1 + 2), ui.col32(0.50, 0.55, 0.65, 0.85), u8"Сейчас")

                if hovered_60 then
                    local ep = cur_min_ep - (60 - hovered_60)
                    local tm_str = os.date("%H:%M", ep * 60)
                    local val = min_vals[hovered_60] or 0
                    imgui.BeginTooltip()
                    imgui.TextDisabled("%s", tm_str)
                    imgui.TextColored(imgui.ImVec4(0.25, 0.90, 0.52, 1.0), "%s", format_signed_money(val))
                    imgui.EndTooltip()
                end
                imgui.EndChild()

                -- 2. График по часам (24ч) для выбранного дня
                local target_hour_max = 1
                local day_sum = 0
                local peak_h_idx, peak_h_val = 0, 0
                for h = 0, 23 do
                    local v = day_data.hour_income[h + 1] or 0
                    day_sum = day_sum + v
                    if v > peak_h_val then peak_h_val = v; peak_h_idx = h end
                    if v > target_hour_max then target_hour_max = v end
                end
                anim.hour_max = ui.damp(anim.hour_max, target_hour_max, 9.0, dt)
                local disp_hour_max = math.max(1.0, anim.hour_max)

                imgui.Spacing()
                imgui.TextDisabled(u8(string.format("ВЫРУЧКА ПО ЧАСАМ (24Ч) · За день: %s · Пик: %02d:00 (%s)",
                    format_signed_money(day_sum), peak_h_idx, format_money(peak_h_val))))
                imgui.BeginChild("##Graph24", imgui.ImVec2(-1, 114), true)
                local draw2 = imgui.GetWindowDrawList()
                local gp2 = imgui.GetCursorScreenPos()
                local gs2 = imgui.GetContentRegionAvail()
                local gw2 = math.max(20, gs2.x - pad_l - pad_r)
                local gh2 = math.max(20, gs2.y - pad_t - pad_b)
                local gx2, gy20 = gp2.x + pad_l, gp2.y + pad_t
                local gy21 = gy20 + gh2

                for _, frac in ipairs({ 0.0, 0.5, 1.0 }) do
                    local ly = gy21 - gh2 * frac
                    draw2:AddLine(imgui.ImVec2(gx2, ly), imgui.ImVec2(gx2 + gw2, ly), ui.col32(0.35, 0.42, 0.55, 0.22), 1.0)
                    draw2:AddText(imgui.ImVec2(gp2.x + 2, ly - 6), ui.col32(0.55, 0.60, 0.70, 0.85), fmt_axis(disp_hour_max * frac))
                end

                local step_x = gw2 / 23
                local pts = {}
                for h = 0, 23 do
                    local target_v = day_data.hour_income[h + 1] or 0
                    anim.hour_pts[h + 1] = ui.damp(anim.hour_pts[h + 1] or 0.0, target_v, 11.0, dt)
                    local frac = math.min(1.0, anim.hour_pts[h + 1] / disp_hour_max)
                    pts[h + 1] = imgui.ImVec2(gx2 + h * step_x, gy21 - frac * gh2)
                end

                local area_top = ui.col32(ar, ag, ab, 0.28)
                local area_bot = ui.col32(ar, ag, ab, 0.02)
                for h = 1, 23 do
                    local p1, p2 = pts[h], pts[h + 1]
                    draw2:AddQuadFilled(p1, p2, imgui.ImVec2(p2.x, gy21), imgui.ImVec2(p1.x, gy21), area_top)
                end

                local line_col = ui.col32(ar, ag, ab, 1.0)
                for h = 1, 23 do
                    draw2:AddLine(pts[h], pts[h + 1], line_col, 2.2)
                end

                local hovered_24 = nil
                if imgui.IsWindowHovered() and mp.x >= gx2 - 6 and mp.x <= gx2 + gw2 + 6 and mp.y >= gp2.y and mp.y <= gp2.y + gs2.y then
                    hovered_24 = math.max(0, math.min(23, math.floor((mp.x - gx2) / step_x + 0.5)))
                end

                for h = 0, 23 do
                    local pt = pts[h + 1]
                    local val = day_data.hour_income[h + 1] or 0
                    if hovered_24 == h then
                        draw2:AddLine(imgui.ImVec2(pt.x, gy20), imgui.ImVec2(pt.x, gy21), ui.col32(1.0, 1.0, 1.0, 0.35), 1.0)
                        draw2:AddCircleFilled(pt, 5.5, ui.col32(ar, ag, ab, 0.45), 16)
                        draw2:AddCircleFilled(pt, 3.5, ui.col32(1.0, 1.0, 1.0, 1.0), 16)
                    elseif val > 0 then
                        draw2:AddCircleFilled(pt, 2.8, line_col, 12)
                    end
                end

                for _, lh_idx in ipairs({ 0, 6, 12, 18, 23 }) do
                    local lx = gx2 + lh_idx * step_x - (lh_idx == 23 and 28 or 12)
                    draw2:AddText(imgui.ImVec2(lx, gy21 + 2), ui.col32(0.50, 0.55, 0.65, 0.85), string.format("%02d:00", lh_idx))
                end

                if hovered_24 then
                    local val = day_data.hour_income[hovered_24 + 1] or 0
                    imgui.BeginTooltip()
                    imgui.TextDisabled("%s", string.format("%s · %02d:00 - %02d:59", cur_day_meta.short or "", hovered_24, hovered_24))
                    imgui.TextColored(imgui.ImVec4(0.25, 0.90, 0.52, 1.0), "%s", format_signed_money(val))
                    imgui.EndTooltip()
                end
                imgui.EndChild()

                imgui.Spacing()
                if ui.button("stats_reset", imgui.ImVec2(210, 30), u8"Сбросить статистику сегодня", {
                    bg = { 0.78, 0.22, 0.25, 0.90 }, bg_hover = { 0.90, 0.28, 0.30, 1.0 }, border_col = { 0.9, 0.3, 0.3 }
                }) then
                    session.published = 0; session.rejected = 0; session.greetings = 0
                    session.cash_earned = 0; session.bank_earned = 0; session.spent = 0; session.net_profit = 0
                    session.minute_buckets = {}
                    for i = 1, 60 do session.minute_income[i] = 0 end
                    for h = 0, 23 do session.hour_income[h] = 0 end
                    local td = cfg.ensure_day(cfg.get_today_key())
                    td.published = 0; td.rejected = 0; td.cash_earned = 0; td.bank_earned = 0; td.spent = 0; td.net_profit = 0
                    for i = 1, 24 do td.hour_income[i] = 0 end
                    cfg.save_stats()
                end
                imgui.EndChild()

            -- ================================================================
            -- ВКЛАДКА 4: VISUALS & HUD
            -- ================================================================
            elseif state.main_tab == 4 then
                imgui.BeginChild("##VisualsBox", imgui.ImVec2(-1, 0), true)
                imgui.TextDisabled(u8"ВИЗУАЛЬНЫЕ НАСТРОЙКИ")
                local cs, vs = ui.toggle("vis_snow", "Анимация снега", config.snow_anim)
                if cs then config.snow_anim = vs; cfg.save() end

                imgui.Spacing()
                imgui.TextDisabled(u8"ЦВЕТА ИНТЕРФЕЙСА (ПЛАВНАЯ СМЕНА АКЦЕНТА)")
                imgui.Spacing()
                for i, pname in ipairs(cfg.ACCENT_ORDER) do
                    local c = cfg.ACCENT_PRESETS[pname]
                    if ui.button("preset_" .. pname, imgui.ImVec2(98, 32), pname, {
                        bg = { c[1], c[2], c[3], 0.85 },
                        bg_hover = { math.min(1, c[1] + 0.1), math.min(1, c[2] + 0.1), math.min(1, c[3] + 0.1), 1.0 },
                        border_col = { c[1], c[2], c[3] },
                        border_alpha = (config.accent == pname) and 1.0 or 0.30
                    }) then
                        config.accent = pname
                        cfg.save()
                    end
                    if i < #cfg.ACCENT_ORDER then imgui.SameLine() end
                end

                imgui.Spacing()
                imgui.Separator()
                imgui.Spacing()
                imgui.TextDisabled(u8"РЕДАКТОР ОСТРОВКА И HUD")
                imgui.Spacing()

                local c_isl, v_isl = ui.toggle("s_island", "Показывать островок всегда", config.island_always_show)
                if c_isl then config.island_always_show = v_isl; cfg.save() end

                local cur_mode = config.island_display_mode or (config.island_show_profit and "profit" or "off")
                imgui.Text(u8"В островке справа:")
                imgui.SameLine(0, 8)
                ui.info_badge("isl_profit_hint", u8"Выберите, что показывать справа в островке в режиме покоя: чистую прибыль, доход в час (3M$/h), счётчик объявлений или скрыть.")
                local modes = {
                    { id = "profit",   label = "Прибыль",    w = 96 },
                    { id = "per_hour", label = "Доход/час",  w = 108 },
                    { id = "ads",      label = "Объявления", w = 116 },
                    { id = "off",      label = "Скрыть",     w = 86 }
                }
                for idx, m in ipairs(modes) do
                    if idx > 1 then imgui.SameLine() end
                    if ui.button("isl_mode_" .. m.id, imgui.ImVec2(m.w, 26), u8(m.label), {
                        bg = (cur_mode == m.id) and { ar, ag, ab, 0.90 } or { 0.12, 0.14, 0.20, 0.90 }
                    }) then
                        config.island_display_mode = m.id
                        config.island_show_profit = (m.id ~= "off")
                        cfg.save()
                    end
                end

                imgui.Spacing()
                island_scale_buf[0] = config.island_scale or 1.0
                imgui.PushItemWidth(imgui.GetContentRegionAvail().x - 105)
                if imgui.SliderFloat("##IslandScaleSlider", island_scale_buf, 0.75, 1.45, u8"Масштаб островка: %.2fx") then
                    config.island_scale = island_scale_buf[0]
                    cfg.save()
                end
                imgui.PopItemWidth()
                imgui.SameLine()
                if ui.button("reset_isl_scale", imgui.ImVec2(95, 24), u8"Сброс (1.0x)") then
                    config.island_scale = 1.0
                    island_scale_buf[0] = 1.0
                    cfg.save()
                end

                imgui.Spacing()
                local c_bank, v_bank = ui.toggle("s_bank", "Учитывать банковские поступления (PayDay / Зарплата)", config.track_bank_chat)
                if c_bank then config.track_bank_chat = v_bank; cfg.save() end

                local ch, vh = ui.toggle("s_hud", "Отображать дополнительный мини-HUD слева внизу", config.show_hud)
                if ch then config.show_hud = vh; cfg.save() end
                imgui.EndChild()

            -- ================================================================
            -- ВКЛАДКА 5: SETTINGS
            -- ================================================================
            elseif state.main_tab == 5 then
                imgui.BeginChild("##SettingsSide", imgui.ImVec2(175, 0), true)
                if ui.button("set_save_all", imgui.ImVec2(152, 32), u8"Сохранить всё", {
                    bg = { 0.16, 0.68, 0.40, 0.90 }, bg_hover = { 0.22, 0.80, 0.48, 1.0 }, border_col = { 0.2, 0.85, 0.5 }
                }) then
                    config.api_key = ffi.string(api_key_buf)
                    config.proxy_addr = ffi.string(proxy_buf)
                    config.system_prompt = ffi.string(prompt_buf)
                    http.set_proxy(config.proxy_enabled, config.proxy_addr)
                    cfg.save()
                    notify_chat(true, 0x3B82F6, "[NewsAI] Все настройки сохранены!")
                end
                if ui.button("set_reset_all", imgui.ImVec2(152, 28), u8"Полный сброс", {
                    bg = { 0.72, 0.20, 0.24, 0.85 }, bg_hover = { 0.88, 0.26, 0.30, 1.0 }, border_col = { 0.9, 0.3, 0.3 }
                }) then
                    cfg.reset_all()
                    config = cfg.data
                    safe_str_copy(api_key_buf, 256, config.api_key or "")
                    safe_str_copy(proxy_buf, 256, config.proxy_addr or "")
                    safe_str_copy(prompt_buf, 32768, config.system_prompt or cfg.DEFAULT_PRO_PROMPT)
                    delay_buf[0] = config.auto_publish_delay or 3.0
                    catch_delay_buf[0] = config.catch_delay_ms or 250
                    poll_interval_buf[0] = config.auto_poll_interval or 700
                    island_scale_buf[0] = config.island_scale or 1.0
                    http.set_proxy(config.proxy_enabled, config.proxy_addr)
                    notify_chat(true, 0x3B82F6, "[NewsAI] Настройки сброшены по умолчанию.")
                end

                local now_c = os.clock()
                local confirm_c = now_c < (state.confirm_clear_cache_until or 0)
                local clr_lbl = confirm_c
                    and string.format("Подтвердить (%ds)", math.ceil(state.confirm_clear_cache_until - now_c))
                    or "Очистить кэш"
                if ui.button("set_clear_cache", imgui.ImVec2(152, 28), u8(clr_lbl), {
                    bg = confirm_c and { 0.85, 0.22, 0.22, 0.95 } or { 0.20, 0.16, 0.22, 0.90 },
                    bg_hover = { 0.90, 0.26, 0.28, 1.0 },
                    border_col = { 0.9, 0.3, 0.3 }
                }) then
                    if confirm_c then
                        config.cache = {}
                        config.learn_log = {}
                        state.confirm_clear_cache_until = 0.0
                        cfg.save()
                        notify_chat(true, 0x22C55E, "[NewsAI] Кэш и обучение очищены.")
                    else
                        state.confirm_clear_cache_until = now_c + 5.0
                    end
                end

                imgui.Spacing()
                imgui.Separator()
                imgui.Spacing()

                local s_tabs = { "Общее", "Таймеры", "Оповещения", "AI" }
                if state.settings_tab > #s_tabs then state.settings_tab = #s_tabs end
                for i, st in ipairs(s_tabs) do
                    if ui.side_tab("set_tab_" .. i, u8(st), state.settings_tab == i) then
                        state.settings_tab = i
                    end
                end
                imgui.EndChild()

                imgui.SameLine()
                imgui.BeginChild("##SettingsMain", imgui.ImVec2(0, 0), true)

                if state.settings_tab == 1 then
                    imgui.TextDisabled(u8"ОБЩИЕ НАСТРОЙКИ")
                    local c_en, v_en = ui.toggle("s_script_enabled", "Включить скрипт", config.script_enabled)
                    if c_en then
                        config.script_enabled = v_en
                        if not v_en then
                            state.auto_pub_active = false
                            state.auto_pub_paused = false
                        end
                        cfg.save()
                    end
                    local c1, v1 = ui.toggle("s_catch", "Включить автоловлю объявлений", config.auto_catch)
                    if c1 then config.auto_catch = v1; cfg.save() end

                    imgui.Text(u8"Режим автоловли:")
                    imgui.SameLine(155)
                    if ui.button("s_mode_pickup", imgui.ImVec2(145, 26), u8"На пикапе (ALT)", {
                        bg = (config.catch_mode == "pickup") and { ar, ag, ab, 0.90 } or { 0.12, 0.14, 0.20, 0.90 }
                    }) then
                        config.catch_mode = "pickup"; cfg.save()
                    end
                    imgui.SameLine()
                    if ui.button("s_mode_cmd", imgui.ImVec2(125, 26), u8"/newsredak", {
                        bg = (config.catch_mode == "newsredak") and { ar, ag, ab, 0.90 } or { 0.12, 0.14, 0.20, 0.90 }
                    }) then
                        config.catch_mode = "newsredak"; cfg.save()
                    end

                    local cvip, vvip = ui.toggle("s_vip", "Редактировать VIP объявления", config.catch_vip)
                    if cvip then config.catch_vip = vvip; cfg.save() end

                    local cpoll, vpoll = ui.toggle("s_poll", "Авто-нажатие (ALT на пикапе / /newsredak)", config.auto_poll)
                    if cpoll then config.auto_poll = vpoll; cfg.save() end

                    local cbg, vbg = ui.toggle("s_bg", "Работа в свернутом режиме (Anti-AFK)", config.work_in_background)
                    if cbg then
                        config.work_in_background = vbg
                        set_work_in_background(vbg)
                        cfg.save()
                    end

                    local c2, v2 = ui.toggle("s_conf", "Показывать окно подтверждения редакции", config.confirm_edit)
                    if c2 then config.confirm_edit = v2; cfg.save() end
                    local c3, v3 = ui.toggle("s_autopub", "Автопубликация по таймеру (с кнопкой паузы)", config.auto_publish)
                    if c3 then config.auto_publish = v3; cfg.save() end

                elseif state.settings_tab == 2 then
                    imgui.TextDisabled(u8"ТАЙМЕРЫ И ЗАДЕРЖКИ")
                    delay_buf[0] = config.auto_publish_delay
                    if imgui.SliderFloat(u8"Время до автопубликации (сек)", delay_buf, 0.5, 10.0, "%.1f") then
                        config.auto_publish_delay = delay_buf[0]
                    end
                    catch_delay_buf[0] = config.catch_delay_ms
                    if imgui.SliderInt(u8"Задержка выбора из списка (мс)", catch_delay_buf, 0, 1500) then
                        config.catch_delay_ms = catch_delay_buf[0]
                    end
                    poll_interval_buf[0] = config.auto_poll_interval or 700
                    if imgui.SliderInt(u8"Интервал авто-нажатия ALT /newsredak (мс)", poll_interval_buf, 350, 3000) then
                        config.auto_poll_interval = poll_interval_buf[0]
                    end

                elseif state.settings_tab == 3 then
                    imgui.TextDisabled(u8"ОПОВЕЩЕНИЯ В ЧАТЕ SAMP")
                    local n1, nv1 = ui.toggle("n_pub", "Уведомлять о публикации объявления", config.notify_publish)
                    if n1 then config.notify_publish = nv1; cfg.save() end
                    local n2, nv2 = ui.toggle("n_rej", "Уведомлять об отклонении по ПРО", config.notify_reject)
                    if n2 then config.notify_reject = nv2; cfg.save() end
                    local n3, nv3 = ui.toggle("n_cat", "Уведомлять о поимке объявления из очереди", config.notify_catch)
                    if n3 then config.notify_catch = nv3; cfg.save() end
                    local n4, nv4 = ui.toggle("n_err", "Уведомлять об ошибках API / резерве", config.notify_error)
                    if n4 then config.notify_error = nv4; cfg.save() end
                    local n5, nv5 = ui.toggle("n_tim", "Показывать скорость ответа ИИ (сек) в чате", config.notify_timing)
                    if n5 then config.notify_timing = nv5; cfg.save() end

                elseif state.settings_tab == 4 then
                    imgui.TextDisabled(u8"НАСТРОЙКИ GOOGLE GEMINI AI")
                    imgui.Spacing()

                    imgui.Text(u8"API Ключ:")
                    imgui.SameLine(imgui.GetContentRegionAvail().x - 155)
                    if ui.button("get_api_key", imgui.ImVec2(155, 22), u8"Получить API ключ", {
                        bg = { ar, ag, ab, 0.85 }
                    }) then
                        open_url_async("https://aistudio.google.com/apikey")
                    end
                    imgui.PushItemWidth(imgui.GetContentRegionAvail().x - 90)
                    local key_flags = state.show_api_key[0] and 0 or ((imgui.InputTextFlags and imgui.InputTextFlags.Password) or 32768)
                    if imgui.InputText("##ApiKeyInput", api_key_buf, 256, key_flags) then
                        config.api_key = ffi.string(api_key_buf)
                    end
                    imgui.PopItemWidth()
                    imgui.SameLine()
                    if ui.button("toggle_key", imgui.ImVec2(82, 26), u8(state.show_api_key[0] and "Скрыть" or "Показать")) then
                        state.show_api_key[0] = not state.show_api_key[0]
                    end

                    imgui.Spacing()
                    local c_px, v_px = ui.toggle("s_proxy", "Включить прокси", config.proxy_enabled)
                    if c_px then
                        config.proxy_enabled = v_px
                        http.set_proxy(config.proxy_enabled, config.proxy_addr)
                        cfg.save()
                    end
                    imgui.SameLine()
                    ui.info_badge("proxy_info", u8"SOCKS5 или HTTP прокси для запросов к Gemini API.\nПримеры: 172.0.0.1:10808, 192.168.1.145:10808,\nsocks5://127.0.0.1:10808, http://127.0.0.1:10808")

                    if config.proxy_enabled then
                        imgui.Text(u8"SOCKS5 / HTTP прокси:")
                        imgui.PushItemWidth(-1)
                        if imgui.InputText("##ProxyInput", proxy_buf, 256) then
                            config.proxy_addr = ffi.string(proxy_buf)
                            http.set_proxy(config.proxy_enabled, config.proxy_addr)
                        end
                        imgui.PopItemWidth()
                        imgui.TextDisabled(u8"Например: 172.0.0.1:10808 или 192.168.1.145:10808")
                    end

                    imgui.Spacing()
                    imgui.Text(u8"Активная модель:")
                    imgui.PushItemWidth(imgui.GetContentRegionAvail().x - 165)
                    if imgui.BeginCombo("##ModelCombo", config.model) then
                        for _, mname in ipairs(model_list) do
                            if imgui.Selectable(mname, config.model == mname) then
                                config.model = mname
                                cfg.save()
                            end
                        end
                        imgui.EndCombo()
                    end
                    imgui.PopItemWidth()
                    imgui.SameLine()
                    if ui.button("refresh_models", imgui.ImVec2(158, 26), u8(state.models_loading and "Загрузка..." or "Обновить с API")) then
                        config.api_key = ffi.string(api_key_buf)
                        config.proxy_addr = ffi.string(proxy_buf)
                        http.set_proxy(config.proxy_enabled, config.proxy_addr)
                        fetch_models_from_token()
                    end

                    imgui.Spacing()
                    imgui.Text(u8"Инструкции ПРО для ИИ:")
                    imgui.SameLine(imgui.GetContentRegionAvail().x - 140)
                    if ui.button("reset_pro_txt", imgui.ImVec2(140, 22), u8"Сбросить ПРО") then
                        config.system_prompt = cfg.DEFAULT_PRO_PROMPT
                        safe_str_copy(prompt_buf, 32768, cfg.DEFAULT_PRO_PROMPT)
                        cfg.save()
                    end
                    if imgui.InputTextMultiline("##PromptMultiline", prompt_buf, 32768, imgui.ImVec2(-1, 115)) then
                        config.system_prompt = ffi.string(prompt_buf)
                    end

                    imgui.Spacing()
                    imgui.Separator()
                    imgui.Spacing()
                    imgui.Text(u8"Тест ИИ:")
                    imgui.PushItemWidth(-1)
                    imgui.InputText("##TestAdInput", test_input_buf, 256)
                    imgui.PopItemWidth()

                    if ui.button("send_test", imgui.ImVec2(155, 28), u8"Отправить тест", {
                        bg = { ar, ag, ab, 0.90 }
                    }) then
                        config.api_key = ffi.string(api_key_buf)
                        config.proxy_addr = ffi.string(proxy_buf)
                        config.system_prompt = ffi.string(prompt_buf)
                        http.set_proxy(config.proxy_enabled, config.proxy_addr)
                        run_ai_test(ffi.string(test_input_buf))
                    end
                    imgui.SameLine()
                    if state.test_loading then
                        imgui.TextColored(imgui.ImVec4(ar, ag, ab, anim.pulse_glow), u8"● Генерация...")
                    elseif state.test_status ~= "" then
                        imgui.TextColored(imgui.ImVec4(0.25, 0.88, 0.50, 1.0), "%s", u8(state.test_status))
                    end

                    if state.test_result ~= "" then
                        imgui.TextDisabled(u8"Ответ:")
                        imgui.PushTextWrapPos(0.0)
                        imgui.TextUnformatted(u8(state.test_result))
                        imgui.PopTextWrapPos()
                    end
                end
                imgui.EndChild()

            -- ================================================================
            -- ВКЛАДКА 6: LEARN
            -- ================================================================
            elseif state.main_tab == 6 then
                imgui.BeginChild("##LearnLeft", imgui.ImVec2(245, 0), true)
                imgui.TextDisabled(u8"АВТО-ОБУЧЕНИЕ AI")
                imgui.Spacing()
                local cl, vl = ui.toggle("auto_learn", "Включить автообучение", config.auto_learn)
                if cl then config.auto_learn = vl; cfg.save() end

                imgui.Spacing()
                local c_cnt = cfg.count_cache()
                imgui.Text(string.format(u8"Память: %d / 500", c_cnt))
                imgui.ProgressBar(math.min(1.0, c_cnt / 500), imgui.ImVec2(-1, 14), "")

                imgui.Spacing()
                if ui.button("learn_clear", imgui.ImVec2(220, 30), u8"Очистить всё", {
                    bg = { 0.78, 0.22, 0.25, 0.90 }, bg_hover = { 0.90, 0.28, 0.30, 1.0 }, border_col = { 0.9, 0.3, 0.3 }
                }) then
                    config.cache = {}
                    config.learn_log = {}
                    cfg.save()
                end

                imgui.Spacing()
                imgui.Separator()
                imgui.Spacing()
                imgui.TextWrapped(u8"ИИ запоминает, как вы исправляете его ответы, и в следующий раз мгновенно подставляет ваш вариант из кэша.")
                imgui.EndChild()

                imgui.SameLine()
                imgui.BeginChild("##LearnRight", imgui.ImVec2(0, 0), true)
                imgui.TextDisabled(u8"Последние исправления")
                imgui.Separator()
                imgui.Spacing()
                if #config.learn_log == 0 then
                    imgui.TextDisabled(u8"Пока нет ручных исправлений.")
                else
                    local del_idx = nil
                    for i, item in ipairs(config.learn_log) do
                        imgui.BeginChild("##LearnItem_" .. i, imgui.ImVec2(-1, 76), true)
                        imgui.TextColored(imgui.ImVec4(0.95, 0.78, 0.28, 1.0), "[" .. item.time .. "]")
                        imgui.SameLine(imgui.GetContentRegionAvail().x - 26)
                        if ui.button("ldel_" .. i, imgui.ImVec2(24, 20), "x", {
                            bg = { 0.72, 0.20, 0.24, 0.85 }, bg_hover = { 0.92, 0.26, 0.30, 1.0 }, border_col = { 0.9, 0.3, 0.3 }
                        }) then
                            del_idx = i
                        end
                        imgui.TextDisabled("%s", u8("Было: " .. item.raw))
                        imgui.TextColored(imgui.ImVec4(0.95, 0.40, 0.40, 1.0), "%s", u8("AI: " .. item.ai))
                        imgui.TextColored(imgui.ImVec4(0.25, 0.88, 0.50, 1.0), "%s", u8("Вы: " .. item.corrected))
                        imgui.EndChild()
                    end
                    if del_idx then table.remove(config.learn_log, del_idx); cfg.save() end
                end
                imgui.EndChild()

            -- ================================================================
            -- ВКЛАДКА 7: INFO
            -- ================================================================
            elseif state.main_tab == 7 then
                imgui.BeginChild("##InfoBox", imgui.ImVec2(-1, 0), true)
                imgui.TextColored(imgui.ImVec4(ar, ag, ab, 1.0), u8"NewsAI v1.1.1")
                imgui.TextDisabled(u8"Умный помощник редактора СМИ (Arizona RP) на базе Google Gemini AI")
                imgui.Spacing()
                imgui.Separator()
                imgui.Spacing()

                imgui.Text(u8"Разработчик:");        imgui.SameLine(180); imgui.TextColored(imgui.ImVec4(0.25, 0.88, 0.50, 1.0), "pronibgr")
                imgui.Text(u8"Исходный код:");       imgui.SameLine(180); imgui.TextUnformatted(u8"Открытый (Open Source)")
                imgui.Text(u8"Репозиторий:");        imgui.SameLine(180); imgui.TextColored(imgui.ImVec4(0.55, 0.78, 1.0, 1.0), "github.com/pronibgr/news-ai")
                imgui.Text(u8"Команды:");            imgui.SameLine(180); imgui.TextUnformatted("/smi  |  F3")

                imgui.Spacing()
                if ui.button("info_open_gh", imgui.ImVec2(190, 32), u8"Открыть GitHub", {
                    bg = { ar, ag, ab, 0.90 }
                }) then
                    open_url_async("https://github.com/pronibgr/news-ai")
                end
                imgui.SameLine()
                if ui.button("info_open_key", imgui.ImVec2(195, 32), u8"Получить API ключ") then
                    open_url_async("https://aistudio.google.com/apikey")
                end

                imgui.Spacing()
                imgui.Separator()
                imgui.Spacing()
                imgui.TextDisabled(u8"ВОЗМОЖНОСТИ")
                imgui.BulletText(u8"Автоловля объявлений (пикап ALT и /newsredak) с пропуском занятых")
                imgui.BulletText(u8"Редакция по правилам ПРО через Google Gemini AI + локальный кэш")
                imgui.BulletText(u8"Автообучение на ваших правках и передача примеров в нейросеть")
                imgui.BulletText(u8"Встроенная поддержка SOCKS5 и HTTP прокси")
                imgui.BulletText(u8"Dynamic Island, редактор HUD и статистика доходов за 3 дня")
                imgui.EndChild()
            end
        end
        imgui.End()
        imgui.PopStyleVar()
    end
)

-- ============================================================================
-- ГЛАВНЫЙ ПОТОК И КОМАНДЫ
-- ============================================================================
function main()
    while not isSampAvailable() do wait(100) end
    sampRegisterChatCommand("smi", function()
        state.main_open[0] = not state.main_open[0]
    end)

    sampAddChatMessage(cp1251("{3B82F6}[NewsAI]{FFFFFF} v1.1.1 загружен! {3B82F6}F3{FFFFFF} или {3B82F6}/smi{FFFFFF} — меню."), 0x3B82F6)

    while true do
        wait(0)
        http.tick()
        update_money_tracker()
        if session.stats_dirty and (os.clock() - session.last_stats_save) > 5.0 then
            session.last_stats_save = os.clock()
            session.stats_dirty = false
            cfg.save_stats()
        end

        -- Авто-нажатие ALT (на пикапе) или /newsredak даже в свернутом режиме и при открытом чате
        if config.script_enabled and config.auto_catch and config.auto_poll and not state.active_ad
           and sampIsLocalPlayerSpawned()
           and not sampIsDialogActive()
           and not isCharInAnyCar(PLAYER_PED) then
            local now = os.clock()
            if now >= state.next_poll_at then
                state.next_poll_at = now + ((config.auto_poll_interval or 700) / 1000.0)
                state.last_poll_at = now
                if config.catch_mode == "pickup" then
                    state.send_alt_pulse = true
                    pcall(sampForceOnfootSync)
                    if not sampIsChatInputActive() then
                        setGameKeyState(21, 255)
                        wait(20)
                        setGameKeyState(21, 0)
                    end
                    -- Второй импульс синхронизации (отпускание клавиши, чтобы сервер увидел новый фронт нажатия)
                    lua_thread.create(function()
                        wait(90)
                        if not state.active_ad and sampIsLocalPlayerSpawned() then
                            pcall(sampForceOnfootSync)
                        end
                    end)
                elseif config.catch_mode == "newsredak" then
                    sampSendChat("/newsredak")
                end
            end
        end

        if wasKeyPressed(0x72) then -- VK_F3
            state.main_open[0] = not state.main_open[0]
        end
    end
end
