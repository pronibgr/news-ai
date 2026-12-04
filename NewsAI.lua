script_name("NewsAI")
script_author("pronibgr")
script_version("1.0.0")

if jit and jit.off then
    pcall(jit.off)
    pcall(jit.flush)
end

local sampev = require 'lib.samp.events'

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
local REQUIRED_MODULES = { "config.lua", "async_http.lua", "proxy_http.lua", "ui.lua", "plugins.lua" }

local function check_modules_present()
    local mod_dir = getWorkingDirectory() .. "\\NewsAI"
    for _, fname in ipairs(REQUIRED_MODULES) do
        if not doesFileExist(mod_dir .. "\\" .. fname) then
            return false
        end
    end
    return true
end

local ok_cfg, cfg, ok_http, http, ok_ui, ui, ok_plg, plugins
if check_modules_present() then
    ok_cfg, cfg     = pcall(require, 'NewsAI.config')
    ok_http, http   = pcall(require, 'NewsAI.async_http')
    ok_ui, ui       = pcall(require, 'NewsAI.ui')
    ok_plg, plugins = pcall(require, 'NewsAI.plugins')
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
    void* __stdcall GetCurrentProcess(void);
    int __stdcall TerminateProcess(void* hProcess, uint32_t uExitCode);
]])
local has_shell32, shell32 = pcall(ffi.load, "shell32")
local has_k32, k32 = pcall(ffi.load, "kernel32")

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
local openai_model_list = cfg.OPENAI_MODELS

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
    spawn_at = 0,
    minute_income = {},
    minute_buckets = {},
    income_events = {},
    hour_income = {},
    last_ai_ms = 0,
    stats_dirty = false,
    last_stats_save = 0.0
}
for i = 1, 60 do session.minute_income[i] = 0 end
for i = 0, 23 do session.hour_income[i] = 0 end

local state = {
    main_open = imgui.new.bool(false),
    main_tab = 1,
    settings_tab = 1,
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
    catching_until = 0.0,
    edit_req_id = 0,
    models_loading = false,
    test_loading = false,
    test_result = "",
    test_status = "",
    show_api_key = imgui.new.bool(false),
    confirm_clear_cache_until = 0.0,
    confirm_cache_tab_until = 0.0,
    confirm_learn_clear_until = 0.0,
    stats_day_idx = nil,
    anti_admin_triggered = false,
    api_warn_msg = nil,
    main_win_rect = { open = false, x = 0, y = 0, w = 0, h = 0 },
    last_check_alert_at = 0.0,
    last_disc_alert_at = 0.0,
    last_gamestate = nil,
    last_pos = nil,
    last_interior = nil,
    spawned_at = 0.0
}

local anim = {
    main_alpha = 0.0,
    main_scale = 0.96,
    tab_fade = 1.0,
    tab_slide_y = 0.0,
    prev_tab = 1,
    popup_alpha = 0.0,
    warn_alpha = 0.0,
    island_w = 245.0,
    island_h = 34.0,
    island_round = 17.0,
    loading_fade = 0.0,
    result_fade = 0.0,
    pulse_glow = 0.5,
    pulse_dir = 1,
    min_bars = {},
    hour_pts = {},
    min_max = 1.0,
    hour_max = 1.0
}
for i = 1, 60 do anim.min_bars[i] = 0.0 end
for i = 1, 24 do anim.hour_pts[i] = 0.0 end

local ad_input_buf = imgui.new.char[512]("")
local api_key_buf = imgui.new.char[256](config.api_key or "")
local openai_key_buf = imgui.new.char[256](config.openai_api_key or "")
local openai_url_buf = imgui.new.char[256](config.openai_custom_url or "")
local openai_model_buf = imgui.new.char[128](config.openai_model or "gpt-4o-mini")
local proxy_buf = imgui.new.char[256](config.proxy_addr or "")
local prompt_buf = imgui.new.char[32768]("")
local cache_search_buf = imgui.new.char[256]("")
local test_input_buf = imgui.new.char[256]("продам дом в сф")
local delay_buf = imgui.new.float(config.auto_publish_delay or 3.0)
local catch_delay_buf = imgui.new.int(config.catch_delay_ms or 250)
local poll_interval_buf = imgui.new.int(config.auto_poll_interval or 700)
local island_scale_buf = imgui.new.float(config.island_scale or 1.0)
local anti_admin_delay_buf = imgui.new.int(config.anti_admin_delay_ms or 150)
local day_slider_buf = imgui.new.int(1)

local function safe_str_copy(buf, max_size, str)
    local s = tostring(str or "")
    if #s >= max_size then
        s = s:sub(1, max_size - 1)
    end
    imgui.StrCopy(buf, s)
end
safe_str_copy(prompt_buf, 32768, config.system_prompt or cfg.DEFAULT_PRO_PROMPT)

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

local function record_income_graph(amount, src_label)
    if amount <= 0 then return end
    local now_ts = os.time()
    table.insert(session.income_events, {
        amount = amount,
        time = os.date("%H:%M:%S", now_ts),
        src = src_label or "Доход"
    })
    while #session.income_events > 60 do
        table.remove(session.income_events, 1)
    end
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
    local ok_gs, gs = pcall(sampGetGamestate)
    if not isSampAvailable() or (ok_gs and type(gs) == "number" and gs ~= 3) or not sampIsLocalPlayerSpawned() then
        session.money_init = false
        return
    end
    local cur = get_current_cash()
    if type(cur) ~= "number" then return end

    if not session.money_init then
        session.money_init = true
        session.prev_money = cur
        session.spawn_at = os.clock()
        session.spawn_settle_until = session.spawn_at + 3.0
        return
    end
    if os.clock() < session.spawn_settle_until then
        session.prev_money = cur
        return
    end

    if cur == 0 and session.prev_money > 0 then
        session.money_init = false
        return
    end

    local delta = cur - session.prev_money
    if delta ~= 0 then
        if (session.prev_money == 0 and cur > 100000) or (math.abs(delta) > 5000000 and (os.clock() - (session.spawn_at or 0)) < 12.0) then
            session.prev_money = cur
            return
        end
        session.prev_money = cur
        local day = cfg.ensure_day(cfg.get_today_key())
        if delta > 0 then
            session.cash_earned = session.cash_earned + delta
            session.net_profit = session.net_profit + delta
            day.cash_earned = day.cash_earned + delta
            day.net_profit = day.net_profit + delta
            record_income_graph(delta, "Наличные")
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
        if ok_plg and plugins and plugins.shutdown then
            pcall(plugins.shutdown, quitGame)
        end
    end
end

local function load_config()
    cfg.load()
    config = cfg.data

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
    safe_str_copy(openai_key_buf, 256, config.openai_api_key or "")
    safe_str_copy(openai_url_buf, 256, config.openai_custom_url or "")
    safe_str_copy(openai_model_buf, 128, config.openai_model or "gpt-4o-mini")
    safe_str_copy(proxy_buf, 256, config.proxy_addr or "")
    safe_str_copy(prompt_buf, 32768, config.system_prompt or cfg.DEFAULT_PRO_PROMPT)
    delay_buf[0] = config.auto_publish_delay or 3.0
    catch_delay_buf[0] = config.catch_delay_ms or 250
    poll_interval_buf[0] = config.auto_poll_interval or 700
    island_scale_buf[0] = config.island_scale or 1.0
    anti_admin_delay_buf[0] = config.anti_admin_delay_ms or 150
    http.set_proxy(config.proxy_enabled, config.proxy_addr)
    set_work_in_background(config.work_in_background)
end

local function get_active_model_name()
    if (config.ai_api_type or "gemini") == "openai" then
        local m = (config.openai_model or ""):match("^%s*(.-)%s*$")
        return (m ~= "" and m) or "gpt-4o-mini"
    end
    return config.model or "gemini-3.5-flash-lite"
end

local function resolve_openai_chat_url()
    if (config.openai_url_mode or "default") ~= "custom" then
        return cfg.OPENAI_DEFAULT_URL
    end
    local raw = (config.openai_custom_url or ""):match("^%s*(.-)%s*$")
    if raw == "" then return "" end
    local clean = raw:gsub("/+$", "")
    if clean:find("/chat/completions$", 1, false) then
        return clean
    end
    if clean:find("/v%d+$") then
        return clean .. "/chat/completions"
    end
    if clean:find("/v%d+/", 1, false) then
        return clean .. "/chat/completions"
    end
    return clean .. "/v1/chat/completions"
end

local function resolve_openai_models_url()
    local chat_url = resolve_openai_chat_url()
    if chat_url == "" then return "" end
    local models_url = chat_url:gsub("/chat/completions$", "/models")
    if models_url == chat_url then
        return chat_url:gsub("/+$", "") .. "/models"
    end
    return models_url
end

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

local function extract_openai_text(data)
    if type(data) ~= "table" or type(data.choices) ~= "table" or not data.choices[1] then
        return nil
    end
    local ch = data.choices[1]
    if type(ch.message) == "table" and type(ch.message.content) == "string" then
        return ch.message.content
    end
    if type(ch.text) == "string" then
        return ch.text
    end
    return nil
end

local function is_reject_text(text)
    if type(text) ~= "string" then return false end
    return text == "Отказ ПРО"
        or (text:find("^Отказ%s*ПРО") ~= nil)
        or (text:find("^ПРО%s*||") ~= nil)
end

local MAX_AD_CHARS = 80

local function utf8_len(s)
    if type(s) ~= "string" then return 0 end
    local _, count = s:gsub("[^\128-\191]", "")
    return count
end

local function utf8_sub(s, max_chars)
    if type(s) ~= "string" or max_chars <= 0 then return "" end
    local count = 0
    local byte_end = #s
    for i = 1, #s do
        local b = s:byte(i)
        if b < 128 or b >= 192 then
            count = count + 1
            if count > max_chars then
                byte_end = i - 1
                break
            end
        end
    end
    return (s:sub(1, byte_end):gsub("%s+$", ""))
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
    if first_line == "" or utf8_len(first_line) > 240
       or lower:find("я не могу") or lower:find("извините")
       or lower:find("к сожалению")
       or lower:find("как ии") or lower:find("уточните, что") then
        return "Отказ ПРО"
    end

    if utf8_len(first_line) > MAX_AD_CHARS then
        first_line = utf8_sub(first_line, MAX_AD_CHARS)
    end

    return first_line
end

local function build_effective_system_prompt()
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
    return sys_prompt
end

local function get_ai_temperature()
    local off = tonumber(config.ai_temp_offset) or 0.0
    if off < -1.0 then off = -1.0 elseif off > 1.0 then off = 1.0 end
    if off <= 0.0 then
        return math.floor((0.20 * (1.0 + off)) * 100 + 0.5) / 100
    end
    return math.floor((0.20 + 0.80 * off) * 100 + 0.5) / 100
end

local function build_gemini_payload(raw_text)
    local sys_prompt = build_effective_system_prompt()
    local temp = get_ai_temperature()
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
                temperature = temp,
                topP = 0.85,
                maxOutputTokens = 2048
            }
        })
    end
    local prompt_payload = string.format("%s\n\nВходящее объявление: \"%s\"\nОтвет строго одной строкой:", sys_prompt, raw_text)
    return string.format('{"contents":[{"parts":[{"text":%q}]}],"generationConfig":{"temperature":%.2f,"maxOutputTokens":2048}}', prompt_payload, temp)
end

local function build_openai_payload(raw_text, model_name)
    local sys_prompt = build_effective_system_prompt()
    local temp = get_ai_temperature()
    if has_dkjson and dkjson and dkjson.encode then
        return dkjson.encode({
            model = model_name,
            messages = {
                { role = "system", content = sys_prompt },
                { role = "user", content = string.format('Входящее объявление: "%s"', raw_text) }
            },
            temperature = temp,
            max_tokens = 2048
        })
    end
    return string.format(
        '{"model":%q,"messages":[{"role":"system","content":%q},{"role":"user","content":%q}],"temperature":%.2f,"max_tokens":2048}',
        model_name, sys_prompt, string.format('Входящее объявление: "%s"', raw_text), temp
    )
end

local function request_gemini_async(raw_text, model_name, allow_retry, on_done)
    local key = (config.api_key or ""):match("^%s*(.-)%s*$")
    model_name = tostring(model_name or "gemini-3.5-flash"):match("^%s*(.-)%s*$")
    if key == "" then
        on_done(false, nil, model_name, 0, "Не указан API ключ (Config -> AI)")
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

        local fallback_m = (config.fallback_model or "gemini-flash-latest"):match("^%s*(.-)%s*$")
        if allow_retry and fallback_m ~= "" and fallback_m ~= model_name and (code == 429 or code == 503 or code == 404 or code == 0) then
            request_gemini_async(raw_text, fallback_m, false, on_done)
            return
        end

        local err_detail = raw_err
        if type(data) == "table" then
            if type(data.error) == "table" and type(data.error.message) == "string" then
                err_detail = data.error.message
            elseif type(data.candidates) == "table" and type(data.candidates[1]) == "table" and data.candidates[1].finishReason then
                err_detail = "finishReason: " .. tostring(data.candidates[1].finishReason)
            end
        end
        on_done(false, nil, model_name, code, err_detail)
    end)
end

local function request_openai_async(raw_text, on_done)
    local model_name = get_active_model_name()
    local url = resolve_openai_chat_url()
    if url == "" then
        on_done(false, nil, model_name, 0, "Не указана API ссылка (Config -> AI)")
        return
    end

    local key = (config.openai_api_key or ""):match("^%s*(.-)%s*$")
    if key == "" and (config.openai_url_mode or "default") ~= "custom" then
        on_done(false, nil, model_name, 0, "Не указан AI токен (Config -> AI)")
        return
    end

    local headers = (key ~= "") and { Authorization = "Bearer " .. key } or nil
    local payload = build_openai_payload(raw_text, model_name)

    http.request("POST", url, payload, function(ok, code, data, raw_err)
        local text = ok and code >= 200 and code < 300 and extract_openai_text(data) or nil
        if text then
            on_done(true, sanitize_ai_response(text), model_name, code)
            return
        end
        local err_detail = raw_err
        if type(data) == "table" and type(data.error) == "table" and type(data.error.message) == "string" then
            err_detail = data.error.message
        end
        on_done(false, nil, model_name, code, err_detail)
    end, headers)
end

local function request_ai_async(raw_text, on_done)
    if (config.ai_api_type or "gemini") == "openai" then
        request_openai_async(raw_text, on_done)
    else
        request_gemini_async(raw_text, config.model or "gemini-3.5-flash-lite", true, on_done)
    end
end

local function fetch_models_from_token()
    if state.models_loading then return end
    if (config.ai_api_type or "gemini") == "openai" then
        local url = resolve_openai_models_url()
        if url == "" then
            notify_chat(config.notify_error, 0x94A3B8, "[NewsAI] Сначала укажите API ссылку в Config -> AI.")
            return
        end
        local key = (config.openai_api_key or ""):match("^%s*(.-)%s*$")
        if key == "" and (config.openai_url_mode or "default") ~= "custom" then
            notify_chat(config.notify_error, 0x94A3B8, "[NewsAI] Сначала укажите AI токен в Config -> AI.")
            return
        end
        local headers = (key ~= "") and { Authorization = "Bearer " .. key } or nil
        state.models_loading = true
        http.request("GET", url, nil, function(ok, code, data)
            state.models_loading = false
            if ok and code >= 200 and code < 300 and type(data) == "table" and type(data.data) == "table" then
                local loaded = {}
                for _, m in ipairs(data.data) do
                    if type(m) == "table" and type(m.id) == "string" and m.id ~= "" then
                        table.insert(loaded, m.id)
                    end
                end
                table.sort(loaded)
                if #loaded > 0 then
                    openai_model_list = loaded
                    notify_chat(config.notify_catch, 0x3B82F6, "[NewsAI] Загружено моделей OpenAI API: %d", #loaded)
                    return
                end
            end
            notify_chat(config.notify_error, 0x94A3B8, "[NewsAI] Не удалось загрузить модели (код %s).", tostring(code))
        end, headers)
        return
    end

    local key = (config.api_key or ""):match("^%s*(.-)%s*$")
    if key == "" then
        notify_chat(config.notify_error, 0x94A3B8, "[NewsAI] Сначала укажите API ключ в Config -> AI.")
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
        notify_chat(config.notify_error, 0x94A3B8, "[NewsAI] Не удалось обновить список моделей (код %s).", tostring(code))
    end)
end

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
    if utf8_len(text) > MAX_AD_CHARS then
        text = utf8_sub(text, MAX_AD_CHARS)
    end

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

local function start_ai_edit(raw_text, bypass_cache)
    state.edit_req_id = (state.edit_req_id or 0) + 1
    local my_req_id = state.edit_req_id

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

    if config.confirm_edit then
        state.ad_popup_open[0] = true
    end

    local norm = normalize_key(raw_text)
    if (not bypass_cache) and norm ~= "" and config.cache[norm] then
        local cached_res = config.cache[norm]
        session.last_ai_ms = 0
        state.is_loading = false
        state.ai_worker_state = "done (cache)"
        state.ad_ai_text = cached_res
        imgui.StrCopy(ad_input_buf, cached_res)
        state.ad_status = "Готово (из кэша)"
        if ok_plg and plugins and plugins.emit then
            plugins.emit("ad_ai_ready", {
                author = state.ad_author,
                raw = raw_text,
                ai = cached_res,
                from_cache = true,
                model = "кэш"
            })
        end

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

    request_ai_async(raw_text, function(ok, res_text, used_model, code, raw_err)
        if not state.active_ad or my_req_id ~= state.edit_req_id then return end
        session.last_ai_ms = math.floor((os.clock() - state.loading_start) * 1000)
        state.is_loading = false

        if ok and res_text then
            state.ai_worker_state = "done (" .. tostring(used_model) .. ")"
            state.ad_ai_text = res_text
            state.ad_status = is_reject_text(res_text) and "Рекомендован отказ ПРО" or "Готово к отправке"
            state.api_warn_msg = nil
            if ok_plg and plugins and plugins.emit then
                plugins.emit("ad_ai_ready", {
                    author = state.ad_author,
                    raw = raw_text,
                    ai = res_text,
                    from_cache = false,
                    model = used_model
                })
            end
        else

            state.ai_worker_state = "ошибка API (" .. tostring(code) .. ")"
            finish_ad_dialog()

            local err_note = ""
            if raw_err and raw_err ~= "" and (code == 0 or code == 408) then
                err_note = " — " .. tostring(raw_err)
            end
            state.api_warn_msg = string.format(
                "AI не ответил (код %s%s). Объявление оставлено без изменений — проверьте ключ, ссылку или прокси.",
                tostring(code), err_note
            )
            if ok_plg and plugins and plugins.emit then
                plugins.emit("ai_error", {
                    code = code,
                    error = tostring(raw_err or "API timeout / error"),
                    model = used_model,
                    api_type = config.ai_api_type or "gemini"
                })
            end
            notify_chat(config.notify_error, 0x94A3B8,
                "[NewsAI] API недоступен (код %s). Объявление оставлено без изменений.", tostring(code))
            return
        end

        safe_str_copy(ad_input_buf, 512, res_text)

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

    request_ai_async(raw_text, function(ok, res_text, used_model, code, raw_err)
        state.test_loading = false
        if ok and res_text then
            state.test_result = res_text
            state.test_status = "Успешно (" .. tostring(used_model) .. ")"
        else
            local extra = (raw_err and raw_err ~= "" and (code == 0 or code == 408)) and (" [" .. tostring(raw_err) .. "]") or ""
            state.test_result = "Ошибка API (код " .. tostring(code) .. ")" .. extra .. ". Проверьте ключ, ссылку, прокси или выберите другую модель."
            state.test_status = "Ошибка"
        end
    end)
end

local function detect_admin_signals(raw_text, is_dialog)
    if not raw_text or raw_text == "" then return false, false, nil end
    local clean = raw_text:gsub("{%x%x%x%x%x%x}", "")
    local lower = utf8_lower(clean):gsub("%s+", " "):match("^%s*(.-)%s*$") or ""
    if lower == "" then return false, false, nil end

    if not is_dialog then
        local no_ts = lower:gsub("^%[%d%d:%d%d:%d%d%]%s*", "")
        if no_ts:find("^%[объявлен") or no_ts:find("^объявлен")
           or no_ts:find("^%[news") or no_ts:find("^%[vip")
           or no_ts:find("^%[vr") or no_ts:find("^%[ad")
           or no_ts:find("^%[fam") or no_ts:find("^%[r%]")
           or no_ts:find("^%[f%]") or no_ts:find("^%[rb%]")
           or no_ts:find("^%[fb%]") or no_ts:find("^%[b%]")
           or no_ts:find("^%[al%]") then
            return false, false, nil
        end
        lower = no_ts
    end

    local has_admin_prefix =
        lower:find("ответил вам") or
        lower:find("администратор") or
        lower:find("^a:") or
        lower:find("%sa:") or
        lower:find("pm от") or
        lower:find("пм от") or
        lower:find("%[pm%]") or
        lower:find("%[a%]") or
        lower:find("сообщение от администратора") or
        lower:find("ответ администратора")

    local has_presence_q =
        lower:find("вы тут") or
        lower:find("вы здесь") or
        lower:find("тут ли вы") or
        lower:find("на месте") or
        lower:find("вы на месте") or
        lower:find("вы живы") or
        lower:find("в %/b") or
        lower:find("в /b") or
        lower:find("ответь.*%/b") or
        lower:find("ответте.*%/b") or
        lower:find("ответ.*%/b") or
        lower:find("напишите в /b") or
        lower:find("напишите в чате")

    local has_slap_or_tp =
        lower:find("слапнул") or
        lower:find("подкинул") or
        lower:find("подбросил") or
        lower:find("телепортировал") or
        lower:find("заморозил") or
        lower:find("вы были заморожены")

    if has_admin_prefix and (has_presence_q or has_slap_or_tp) then
        return true, true, has_slap_or_tp and "Админ-действие в чате" or "Вопрос от администратора"
    end

    if is_dialog and (
        lower:find("вы тут%?") or
        lower:find("вы здесь%?") or
        lower:find("проверка на афк") or
        lower:find("проверка на бота") or
        lower:find("подтвердите, что вы не бот") or
        lower:find("пройдите проверку") or
        (lower:find("введите капчу") and not lower:find("промокод")) or
        (lower:find("ответил вам") and (lower:find("тут") or lower:find("здесь") or lower:find("/b") or lower:find("%?")))
    ) then
        return true, has_admin_prefix and true or false, "Диалог проверки"
    end

    if (not is_dialog) and has_admin_prefix and (
        lower:find("%?") or
        lower:find("сколько будет") or
        lower:find("решите пример") or
        lower:find("какой город") or
        lower:find("какого цвета")
    ) then
        return true, true, "Вопрос администратора"
    end

    if has_admin_prefix then
        return false, true, "Сообщение от администратора"
    end

    return false, false, nil
end

local function is_admin_check_message(raw_text, is_dialog)
    local is_chk = detect_admin_signals(raw_text, is_dialog)
    return is_chk
end

local function trigger_anti_admin(source_label, detected_text)
    if not config.anti_admin_enabled or state.anti_admin_triggered then return end
    state.anti_admin_triggered = true

    state.auto_pub_active = false
    state.auto_pub_paused = false
    state.active_ad = false
    state.ad_popup_open[0] = false
    pcall(cfg.save_stats)
    print(string.format("[NewsAI] ANTI-ADMIN (%s) mode=%s: %s", tostring(source_label), tostring(config.anti_admin_mode), tostring(detected_text)))

    local mode = config.anti_admin_mode or "quit"
    if ok_plg and plugins and plugins.emit then
        plugins.emit("anti_admin", {
            mode = mode,
            source = source_label,
            text = detected_text
        })
    end
    local delay_ms = config.anti_admin_delay_ms or 150

    lua_thread.create(function()
        if delay_ms > 0 then wait(delay_ms) end

        if mode == "crash" then

            if has_k32 and k32 then
                pcall(function()
                    k32.TerminateProcess(k32.GetCurrentProcess(), 0xC0000005)
                end)
            end
            os.exit(1)
        elseif mode == "disconnect" then

            notify_chat(true, 0xEF4444, "[NewsAI] Анти-Админ: отключение от сервера!")
            pcall(sampDisconnectWithReason, 0)
            pcall(sampSetGamestate, 5)
        else

            local ok_q = pcall(sampProcessChatInput, "/q")
            wait(350)
            if not ok_q or isSampAvailable() then
                pcall(sampDisconnectWithReason, 0)
                os.exit(0)
            end
        end
    end)
end

function sampev.onShowDialog(dialogId, style, title, button1, button2, text)
    if not config.script_enabled then return end
    title = encoding.UTF8(title or "")
    text = encoding.UTF8(text or "")

    local clean_title_aa = title:gsub("{%x%x%x%x%x%x}", "")
    local is_news_dialog = clean_title_aa:find("Редакция") or clean_title_aa:find("РЕДАКЦИЯ")
        or clean_title_aa:find("Редактирование объявлений")
        or (clean_title_aa:find("Редактирование") and text:find("Объявление от"))
    if not is_news_dialog then
        local combined = clean_title_aa .. " " .. text:gsub("{%x%x%x%x%x%x}", "")
        local is_chk, is_adm, reason = detect_admin_signals(combined, true)
        if is_adm and ok_plg and plugins and plugins.emit then
            plugins.emit("admin_message", { source = "dialog", text = combined })
        end
        if is_chk then
            if ok_plg and plugins and plugins.emit then
                plugins.emit("admin_check", { source = "dialog", reason = reason or "Диалог проверки", text = combined })
            end
            if config.anti_admin_enabled then
                trigger_anti_admin("dialog", combined)
                return false
            end
        end
    end

    if config.auto_catch then
        if title:find("Редактирование объявлений") or text:find("Редактирование обычных объявлений") then
            sampSendDialogResponse(dialogId, 1, 0, "")
            return false
        end
    end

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
            local c_delay = config.catch_delay_ms or 0
            if c_delay > 0 then
                state.catching_until = os.clock() + (c_delay / 1000.0) + 0.5
                lua_thread.create(function()
                    wait(c_delay)
                    state.catching_until = 0.0
                    sampSendDialogResponse(dialogId, 1, found_idx, "")
                end)
            else
                state.catching_until = 0.0
                sampSendDialogResponse(dialogId, 1, found_idx, "")
            end
            return false
        elseif config.auto_poll then

            sampSendDialogResponse(dialogId, 0, 0, "")
            return false
        end
    end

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

function sampev.onSendPlayerSync(data)
    if state.send_alt_pulse then
        data.keysData = bit.bor(data.keysData, 1024)
        state.send_alt_pulse = false
    end
end

local function get_self_nick_id()
    if not isSampAvailable() then return "", nil end
    local ok_id, my_id = pcall(function()
        local res, id = sampGetPlayerIdByCharHandle(PLAYER_PED)
        return res and id or nil
    end)
    if not ok_id or my_id == nil then return "", nil end
    local ok_n, nick = pcall(sampGetPlayerNickname, my_id)
    return (ok_n and nick) or "", my_id
end

function sampev.onServerMessage(color, text)
    if not text or text == "" then return end
    local utf_text = encoding.UTF8(text):gsub("{%x%x%x%x%x%x}", "")
    local lower = utf8_lower(utf_text)

    if ok_plg and plugins and plugins.emit then
        local is_disc =
            lower:find("server closed the connection", 1, true) or
            lower:find("lost connection to the server", 1, true) or
            lower:find("you are banned from this server", 1, true) or
            lower:find("вы были кикнуты") or
            lower:find("сервер закрыл соединение") or
            lower:find("соединение с сервером потеряно") or
            lower:find("вы отключены от сервера") or
            lower:find("превышено время ожидания") or
            lower:find("кикнут администратором")
        if is_disc and (os.clock() - (state.last_disc_alert_at or 0)) > 8.0 then
            state.last_disc_alert_at = os.clock()
            plugins.emit("disconnect", { reason = "server_message", text = utf_text })
        end
    end

    local is_chk, is_adm, reason = detect_admin_signals(utf_text, false)
    if is_adm and ok_plg and plugins and plugins.emit then
        plugins.emit("admin_message", { source = "chat", text = utf_text })
    end
    if is_chk then
        if ok_plg and plugins and plugins.emit then
            plugins.emit("admin_check", { source = "chat", reason = reason or "Проверка в чате", text = utf_text })
        end
        if config.script_enabled and config.anti_admin_enabled then
            trigger_anti_admin("chat", utf_text)
            return
        end
    end

    if ok_plg and plugins and plugins.emit and not lower:find("%[newsai%]") then
        local my_nick, my_id = get_self_nick_id()
        if my_id ~= nil then
            local matched = nil
            local no_ts = utf_text:gsub("^%[%d%d:%d%d:%d%d%]%s*", "")
            local no_ts_low = utf8_lower(no_ts)

            local at_id_pat = "@" .. tostring(my_id) .. "%f[^%d]"
            if no_ts:find(at_id_pat) then
                matched = "@" .. tostring(my_id)
            end

            if not matched and my_nick ~= "" then
                local nl = utf8_lower(my_nick)
                local at_nick = "@" .. nl
                if no_ts_low:find(at_nick, 1, true) then
                    matched = "@" .. my_nick
                else
                    local first_p = nl:match("^([^_]+)")
                    if first_p and #first_p >= 3 and no_ts_low:find("@" .. first_p .. "%f[^%w_]") then
                        matched = "@" .. first_p
                    end
                end

                if not matched and not no_ts_low:find("^%[?объявлен") and not no_ts_low:find("отредактировал") then
                    local body_only = no_ts_low:gsub("^.-%[%d+%]:%s*", "")
                    if body_only ~= no_ts_low and body_only:find(nl, 1, true) then
                        matched = my_nick
                    end
                end
            end

            if matched then
                plugins.emit("chat_mention", {
                    matched = matched,
                    text = utf_text,
                    my_nick = my_nick,
                    my_id = my_id
                })
            elseif not is_adm and not is_chk and not no_ts_low:find("^%[") and not no_ts_low:find("отредактировал") then
                local is_local_chat =
                    no_ts:find("^[A-Za-z0-9_]+%[%d+%]%s+говорит:") or
                    no_ts:find("^[A-Za-z0-9_]+%[%d+%]:%s+") or
                    no_ts:find("^[A-Za-z0-9_]+%[%d+%]%s+кричит:") or
                    no_ts:find("^[A-Za-z0-9_]+%[%d+%]%s+шепчет:") or
                    no_ts:find("^%(%(%s*[A-Za-z0-9_]+%[%d+%]") or
                    no_ts:find("^%*%s+[A-Za-z0-9_]+")
                if is_local_chat then
                    local is_self = (my_nick ~= "") and (no_ts_low:find("^%(?%(?%*?%s*" .. utf8_lower(my_nick):gsub("%-", "%%-")) ~= nil)
                    if not is_self then
                        plugins.emit("nearby_chat", { text = utf_text, my_nick = my_nick })
                    end
                end
            elseif not is_adm and not is_chk then
                local is_reward =
                    (no_ts_low:find("^%[информация%]") and (no_ts_low:find("вы получили") or no_ts_low:find("достижени") or no_ts_low:find("выполнили"))) or
                    no_ts_low:find("вы получили талон:") or
                    no_ts_low:find("за полученное достижение")
                if is_reward then
                    plugins.emit("reward_message", { text = utf_text })
                end
            end
        end
    end

    if not config.track_bank_chat then return end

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
            record_income_graph(amt, "Банк")
        end
    end
end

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
    local ar, ag, ab = ui.step_accent(target, dt, config.ui_style)
    local ap = ui.get_apple()
    local style = imgui.GetStyle()
    local colors = style.Colors
    local clr = imgui.Col

    style.WindowRounding = ui.lerp(12.0, 18.0, ap)
    style.ChildRounding  = ui.lerp(9.0, 14.0, ap)
    style.FrameRounding  = ui.lerp(6.0, 9.0, ap)

    colors[clr.ChildBg] = imgui.ImVec4(
        ui.lerp(0.068, 0.115, ap),
        ui.lerp(0.085, 0.115, ap),
        ui.lerp(0.128, 0.132, ap),
        ui.lerp(0.94, 0.88, ap)
    )
    colors[clr.Border] = imgui.ImVec4(
        ui.lerp(0.18, 1.0, ap),
        ui.lerp(0.22, 1.0, ap),
        ui.lerp(0.32, 1.0, ap),
        ui.lerp(0.55, 0.10, ap)
    )
    colors[clr.FrameBg] = imgui.ImVec4(
        ui.lerp(0.10, 0.165, ap),
        ui.lerp(0.125, 0.165, ap),
        ui.lerp(0.185, 0.190, ap),
        1.00
    )
    colors[clr.FrameBgHovered] = imgui.ImVec4(
        ui.lerp(0.14, 0.21, ap),
        ui.lerp(0.17, 0.21, ap),
        ui.lerp(0.25, 0.24, ap),
        1.00
    )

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

imgui.OnFrame(
    function() return config.show_hud end,
    function()
        local io = imgui.GetIO()
        local dt = io.DeltaTime
        local ar, ag, ab = update_dynamic_accent(dt)
        local ap = ui.get_apple()

        anim.pulse_glow = anim.pulse_glow + dt * 2.2 * anim.pulse_dir
        if anim.pulse_glow > 1.0 then anim.pulse_glow = 1.0; anim.pulse_dir = -1 end
        if anim.pulse_glow < 0.25 then anim.pulse_glow = 0.25; anim.pulse_dir = 1 end

        local sw, sh = io.DisplaySize.x, io.DisplaySize.y
        local hud_w, hud_h = 242.0, 92.0
        imgui.SetNextWindowPos(imgui.ImVec2(14, sh - hud_h - 16), imgui.Cond.Always)
        imgui.SetNextWindowSize(imgui.ImVec2(hud_w, hud_h), imgui.Cond.Always)

        local no_bg = (imgui.WindowFlags and imgui.WindowFlags.NoBackground) or 128
        local flags = imgui.WindowFlags.NoTitleBar + imgui.WindowFlags.NoResize +
                      imgui.WindowFlags.NoMove + imgui.WindowFlags.NoScrollbar +
                      imgui.WindowFlags.NoInputs + imgui.WindowFlags.NoFocusOnAppearing + no_bg
        imgui.PushStyleVarFloat(imgui.StyleVar.WindowBorderSize, 0.0)
        imgui.PushStyleVarVec2(imgui.StyleVar.WindowPadding, imgui.ImVec2(0, 0))
        imgui.PushStyleColor(imgui.Col.WindowBg, imgui.ImVec4(0, 0, 0, 0))

        if imgui.Begin("##SmiHudOverlay", nil, flags) then
            local dl = imgui.GetWindowDrawList()
            local wp = imgui.GetWindowPos()
            local ws = imgui.GetWindowSize()

            local rad = ui.lerp(12.0, 16.0, ap)
            local bg_r = ui.lerp(0.045, 0.095, ap)
            local bg_g = ui.lerp(0.055, 0.095, ap)
            local bg_b = ui.lerp(0.082, 0.105, ap)
            local brd_col = ap > 0.5
                and ui.col32(1.0, 1.0, 1.0, 0.14)
                or ui.col32(ar, ag, ab, 0.42)
            ui.draw_smooth_box(
                dl, wp, imgui.ImVec2(wp.x + ws.x, wp.y + ws.y),
                rad,
                ui.col32(bg_r, bg_g, bg_b, 0.90),
                brd_col,
                1.05,
                nil,
                0.0
            )

            local bar_col = not config.script_enabled
                and ui.col32(0.55, 0.58, 0.65, 0.85)
                or (config.auto_catch
                    and ui.col32(0.20, 0.90, 0.50, anim.pulse_glow)
                    or ui.col32(0.95, 0.36, 0.36, 0.90))
            dl:AddRectFilled(
                imgui.ImVec2(wp.x + 11, wp.y + 14),
                imgui.ImVec2(wp.x + 14, wp.y + ws.y - 14),
                bar_col,
                2.0
            )

            local lx = wp.x + 23
            local rx = wp.x + ws.x - 14
            local lh = imgui.GetTextLineHeight()

            local per_hour = calc_per_hour()
            local prof_str = format_signed_money(session.net_profit)
            local rate_str = format_per_hour(per_hour)
            local p_col = session.net_profit >= 0
                and ui.col32(0.24, 0.90, 0.52, 1.0)
                or ui.col32(0.95, 0.36, 0.36, 1.0)
            dl:AddText(imgui.ImVec2(lx, wp.y + 13), p_col, prof_str)
            local rts = imgui.CalcTextSize(rate_str)
            dl:AddText(imgui.ImVec2(rx - rts.x, wp.y + 13), ui.col32(ar, ag, ab, 0.95), rate_str)

            local ads_str = string.format("Ads: %d", session.published + session.rejected)
            local cache_str = string.format("Cache: %d", cfg.count_cache())
            local y2 = wp.y + 15 + lh + 6
            dl:AddText(imgui.ImVec2(lx, y2), ui.col32(0.88, 0.91, 0.96, 0.95), ads_str)
            local cts = imgui.CalcTextSize(cache_str)
            dl:AddText(imgui.ImVec2(rx - cts.x, y2), ui.col32(0.56, 0.61, 0.70, 0.90), cache_str)

            local sep_y = y2 + lh + 7
            dl:AddLine(imgui.ImVec2(lx, sep_y), imgui.ImVec2(rx, sep_y), ui.col32(1.0, 1.0, 1.0, 0.08), 1.0)

            local y3 = sep_y + 6
            local st_dot_col = bar_col
            local st_txt = (not config.script_enabled) and "OFF" or (config.auto_catch and "AUTO" or "MANUAL")
            local st_txt_col = (not config.script_enabled)
                and ui.col32(0.62, 0.65, 0.72, 0.95)
                or (config.auto_catch and ui.col32(0.24, 0.92, 0.52, 1.0) or ui.col32(0.95, 0.40, 0.40, 0.95))
            dl:AddCircleFilled(imgui.ImVec2(lx + 4, y3 + lh * 0.5), 3.2, st_dot_col, 14)
            dl:AddText(imgui.ImVec2(lx + 12, y3), st_txt_col, st_txt)

            local hint_str = u8"[F3] Меню"
            local hts = imgui.CalcTextSize(hint_str)
            dl:AddText(imgui.ImVec2(rx - hts.x, y3), ui.col32(0.52, 0.57, 0.66, 0.90), hint_str)
        end
        imgui.End()
        imgui.PopStyleColor()
        imgui.PopStyleVar(2)
    end
).HideCursor = true

imgui.OnFrame(
    function() return (state.api_warn_msg ~= nil) or (anim.warn_alpha > 0.01) end,
    function()
        local io = imgui.GetIO()
        local dt = io.DeltaTime
        local ar, ag, ab = update_dynamic_accent(dt)
        local ap = ui.get_apple()

        anim.warn_alpha = ui.damp(anim.warn_alpha, state.api_warn_msg and 1.0 or 0.0, 11.0, dt)
        if anim.warn_alpha <= 0.01 and not state.api_warn_msg then return end

        local sw, sh = io.DisplaySize.x, io.DisplaySize.y
        local w_w, w_h = 370.0, 92.0
        imgui.SetNextWindowPos(imgui.ImVec2(sw - w_w - 18, sh - w_h - 18), imgui.Cond.Always)
        imgui.SetNextWindowSize(imgui.ImVec2(w_w, w_h), imgui.Cond.Always)

        local no_bg = (imgui.WindowFlags and imgui.WindowFlags.NoBackground) or 128
        local flags = imgui.WindowFlags.NoTitleBar + imgui.WindowFlags.NoResize +
                      imgui.WindowFlags.NoMove + imgui.WindowFlags.NoScrollbar +
                      imgui.WindowFlags.NoFocusOnAppearing + no_bg

        imgui.PushStyleVarFloat(imgui.StyleVar.Alpha, anim.warn_alpha)
        imgui.PushStyleVarFloat(imgui.StyleVar.WindowBorderSize, 0.0)
        imgui.PushStyleVarVec2(imgui.StyleVar.WindowPadding, imgui.ImVec2(14, 12))
        imgui.PushStyleColor(imgui.Col.WindowBg, imgui.ImVec4(0, 0, 0, 0))

        if imgui.Begin("##NewsAIApiWarnToast", nil, flags) then
            local dl = imgui.GetWindowDrawList()
            local wp = imgui.GetWindowPos()
            local ws = imgui.GetWindowSize()

            local rad = ui.lerp(11.0, 15.0, ap)
            ui.draw_smooth_box(
                dl, wp, imgui.ImVec2(wp.x + ws.x, wp.y + ws.y),
                rad,
                ui.col32(0.06, 0.072, 0.098, 0.94),
                ui.col32(0.75, 0.65, 0.42, 0.42),
                1.05,
                nil,
                0.0
            )

            local cy = wp.y + 20
            dl:AddCircleFilled(imgui.ImVec2(wp.x + 18, cy), 4.0, ui.col32(0.88, 0.72, 0.38, 0.95), 16)
            dl:AddText(imgui.ImVec2(wp.x + 28, wp.y + 12), ui.col32(0.95, 0.94, 0.90, 1.0), u8"Пауза AI — API не ответил")

            imgui.SetCursorPos(imgui.ImVec2(ws.x - 32, 10))
            if ui.icon_close_btn("warn_x", 20, { circle = true }) then
                state.api_warn_msg = nil
            end

            imgui.SetCursorPos(imgui.ImVec2(14, 34))
            imgui.PushTextWrapPos(w_w - 28)
            imgui.TextColored(imgui.ImVec4(0.74, 0.78, 0.85, 1.0), "%s", u8(state.api_warn_msg or ""))
            imgui.PopTextWrapPos()
        end
        imgui.End()
        imgui.PopStyleColor()
        imgui.PopStyleVar(3)
    end
)

imgui.OnFrame(
    function() return ui.has_toasts and ui.has_toasts() end,
    function()
        local io = imgui.GetIO()
        update_dynamic_accent(io.DeltaTime)
        local rect = {
            open = state.main_open[0] and state.main_win_rect.open,
            x = state.main_win_rect.x,
            y = state.main_win_rect.y,
            w = state.main_win_rect.w,
            h = state.main_win_rect.h
        }
        if (state.api_warn_msg ~= nil or anim.warn_alpha > 0.05) and not rect.open then
            rect.reserve_bottom = io.DisplaySize.y - 122.0
        end
        ui.render_toasts(rect)
    end
)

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
                ui.col32(0.042, 0.052, 0.078, 0.96),
                ui.col32(ar, ag, ab, 0.62),
                1.2,
                { ar, ag, ab },
                1.0
            )

            local avail_w = imgui.GetContentRegionAvail().x
            local hdr_y = imgui.GetCursorScreenPos().y
            local lh = imgui.GetTextLineHeight()

            dl:AddCircleFilled(imgui.ImVec2(wp.x + pad_x + 4.5, hdr_y + 10.0), 4.0, ui.col32(ar, ag, ab, 1.0), 20)
            dl:AddText(imgui.ImVec2(wp.x + pad_x + 15.0, hdr_y + (20.0 - lh) * 0.5), ui.col32(0.94, 0.96, 1.0, 1.0), u8("Объявление от " .. state.ad_author))

            local id_txt = string.format("#%d", state.dialog_id)
            local id_w = imgui.CalcTextSize(id_txt).x
            dl:AddText(imgui.ImVec2(wp.x + ws.x - pad_x - 28.0 - id_w, hdr_y + (20.0 - lh) * 0.5), ui.col32(0.50, 0.55, 0.64, 1.0), id_txt)

            imgui.SetCursorPosX(ws.x - pad_x - 22.0)
            if ui.icon_close_btn("island_close", 21, { circle = false }) then
                finish_ad_dialog()
            end

            imgui.Spacing()

            imgui.PushStyleVarVec2(imgui.StyleVar.WindowPadding, imgui.ImVec2(10, 8))
            imgui.BeginChild("##IslandRawBox", imgui.ImVec2(-1, math.max(40.0, 44.0 * sc)), true,
                imgui.WindowFlags.NoScrollbar + imgui.WindowFlags.NoScrollWithMouse)
            imgui.PushTextWrapPos(0.0)
            imgui.TextUnformatted(u8(state.ad_raw_text))
            imgui.PopTextWrapPos()
            imgui.EndChild()
            imgui.PopStyleVar()

            imgui.Spacing()

            if anim.result_fade > 0.03 then
                imgui.PushStyleVarFloat(imgui.StyleVar.Alpha, anim.popup_alpha * anim.result_fade)
                imgui.TextDisabled(u8"Результат ИИ (доступно редактирование):")
                local btn_sz = imgui.GetFrameHeight()
                imgui.PushItemWidth(math.max(80.0, avail_w - btn_sz - 8.0))
                if imgui.InputText("##IslandEditInput", ad_input_buf, 512) then
                    if state.auto_pub_active then state.auto_pub_paused = true end
                end
                imgui.PopItemWidth()
                imgui.SameLine(0, 8)
                if ui.icon_refresh_btn("island_regen", btn_sz, { tooltip = u8"Перегенерировать ответ AI (без кэша)" }) then
                    start_ai_edit(state.ad_raw_text, true)
                end
                imgui.PopStyleVar()
            end

            if state.is_loading and anim.loading_fade > 0.03 then
                local bar_h = math.max(32.0, 36.0 * sc) * anim.loading_fade
                ui.loading_bar("ad_loader", avail_w, bar_h, os.clock() - state.loading_start, anim.loading_fade)
                imgui.Spacing()
            end

            if anim.result_fade > 0.03 then
                local a_res = anim.result_fade

                if state.auto_pub_active then
                    local pause_lbl = state.auto_pub_paused
                        and string.format("Пауза — редактируйте текст (нажмите для запуска · %.1fs)", state.auto_pub_remaining)
                        or string.format("Нажмите, чтобы приостановить автопубликацию (%.1fs)", state.auto_pub_remaining)
                    if ui.countdown_pause_button("pause_autopub", avail_w, 34.0 * sc, u8(pause_lbl),
                        state.auto_pub_remaining, config.auto_publish_delay, state.auto_pub_paused, a_res) then
                        state.auto_pub_paused = not state.auto_pub_paused
                    end
                    imgui.Spacing()
                else
                    local st_col = is_reject_text(state.ad_ai_text)
                        and { 0.95, 0.38, 0.38, a_res }
                        or { 0.25, 0.88, 0.50, a_res }
                    ui.dot_label(u8(state.ad_status), st_col, true)
                    imgui.Spacing()
                end

                local half_w = (avail_w - 10) * 0.5
                if ui.button("popup_send", imgui.ImVec2(half_w, 34.0 * sc), u8"Отправить", {
                    bg = { ar, ag, ab, 0.90 },
                    bg_hover = { math.min(1, ar + 0.1), math.min(1, ag + 0.1), math.min(1, ab + 0.1), 1.0 },
                    alpha = a_res
                }) then
                    publish_or_reject_ad()
                end

                imgui.SameLine()
                if ui.button("popup_reject", imgui.ImVec2(half_w, 34.0 * sc), u8"Отклонить", {
                    bg = { 0.22, 0.16, 0.19, 0.95 },
                    bg_hover = { 0.82, 0.24, 0.28, 1.0 },
                    border_col = { 0.85, 0.30, 0.32 },
                    alpha = a_res
                }) then
                    publish_or_reject_ad("Отказ ПРО")
                end
            else
                if ui.button("popup_cancel_wait", imgui.ImVec2(avail_w, 32.0 * sc), u8"Отклонить", {
                    bg = { 0.18, 0.16, 0.20, 0.90 },
                    bg_hover = { 0.78, 0.24, 0.28, 1.0 },
                    border_col = { 0.80, 0.28, 0.30 }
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

local NAV_ITEMS = {
    { id = 1, icon = "workspace", label = "Workspace", sub = "Пульт управления, режимы и симулятор" },
    { id = 2, icon = "cache",     label = "Cache",     sub = "База кэша и быстрый поиск" },
    { id = 3, icon = "analytics", label = "Analytics", sub = "Доходы, живые графики и история" },
    { id = 4, icon = "style",     label = "Style",     sub = "Оформление Default / Apple, цвета и HUD" },
    { id = 5, icon = "config",    label = "Config",    sub = "Настройки, таймеры, Анти-Админ и AI" },
    { id = 6, icon = "training",  label = "Training",  sub = "Автообучение и правки оператора" },
    { id = 7, icon = "plugins",   label = "Plugins",   sub = "Магазин плагинов и расширения" },
    { id = 8, icon = "about",     label = "About",     sub = "Сведения о проекте и ссылки" }
}

imgui.OnFrame(
    function() return state.main_open[0] or anim.main_alpha > 0.01 end,
    function()
        local io = imgui.GetIO()
        local dt = io.DeltaTime
        local ar, ag, ab = update_dynamic_accent(dt)
        local ap = ui.get_apple()

        anim.main_alpha = ui.damp(anim.main_alpha, state.main_open[0] and 1.0 or 0.0, 12.5, dt)
        anim.main_scale = ui.damp(anim.main_scale, state.main_open[0] and 1.0 or 0.94, 13.0, dt)

        if state.main_tab ~= anim.prev_tab then
            anim.prev_tab = state.main_tab
            anim.tab_fade = 0.0
            anim.tab_slide_y = 10.0
        end
        anim.tab_fade = ui.damp(anim.tab_fade, 1.0, 14.0, dt)
        anim.tab_slide_y = ui.damp(anim.tab_slide_y, 0.0, 15.0, dt)

        local sw, sh = io.DisplaySize.x, io.DisplaySize.y
        local win_w = 880.0 * anim.main_scale
        local win_h = 540.0 * anim.main_scale
        imgui.SetNextWindowPos(imgui.ImVec2(sw * 0.5, sh * 0.5), imgui.Cond.FirstUseEver, imgui.ImVec2(0.5, 0.5))
        imgui.SetNextWindowSize(imgui.ImVec2(win_w, win_h), imgui.Cond.Always)

        local no_bg = (imgui.WindowFlags and imgui.WindowFlags.NoBackground) or 128
        local win_flags = imgui.WindowFlags.NoTitleBar + imgui.WindowFlags.NoCollapse +
                          imgui.WindowFlags.NoResize + imgui.WindowFlags.NoScrollbar + no_bg

        imgui.PushStyleVarFloat(imgui.StyleVar.Alpha, anim.main_alpha)
        imgui.PushStyleVarFloat(imgui.StyleVar.WindowBorderSize, 0.0)
        imgui.PushStyleVarVec2(imgui.StyleVar.WindowPadding, imgui.ImVec2(14, 14))
        imgui.PushStyleColor(imgui.Col.WindowBg, imgui.ImVec4(0, 0, 0, 0))

        if imgui.Begin("##NewsAIMainWindow", state.main_open, win_flags) then
            local dl = imgui.GetWindowDrawList()
            local wp = imgui.GetWindowPos()
            local ws = imgui.GetWindowSize()
            state.main_win_rect.open = true
            state.main_win_rect.x = wp.x
            state.main_win_rect.y = wp.y
            state.main_win_rect.w = ws.x
            state.main_win_rect.h = ws.y

            local win_rad = ui.lerp(14.0, 20.0, ap)
            local bg_r = ui.lerp(0.045, 0.095, ap)
            local bg_g = ui.lerp(0.055, 0.095, ap)
            local bg_b = ui.lerp(0.082, 0.105, ap)
            local brd_col = ap > 0.5
                and ui.col32(1.0, 1.0, 1.0, 0.14)
                or ui.col32(ar, ag, ab, 0.45)
            ui.draw_smooth_box(
                dl, wp, imgui.ImVec2(wp.x + ws.x, wp.y + ws.y),
                win_rad,
                ui.col32(bg_r, bg_g, bg_b, 0.96),
                brd_col,
                1.2,
                nil,
                0.0
            )

            local sb_flags = imgui.WindowFlags.NoScrollbar + imgui.WindowFlags.NoScrollWithMouse
            imgui.BeginChild("##MainSidebar", imgui.ImVec2(190, 0), true, sb_flags)

            imgui.SetCursorPosY(10)
            imgui.SetCursorPosX(12)
            ui.dot_label("NewsAI", { 0.95, 0.97, 1.0, 1.0 }, true, { ar, ag, ab, 1.0 })
            imgui.SameLine(132)
            imgui.TextDisabled("v1.2")
            imgui.Spacing()
            imgui.Separator()
            imgui.Spacing()

            state.main_tab = ui.sidebar_nav("main_vnav", NAV_ITEMS, state.main_tab, imgui.GetContentRegionAvail().x, 36)

            imgui.SetCursorPosY(math.max(imgui.GetCursorPosY() + 8, imgui.GetWindowHeight() - 74))
            imgui.Separator()
            imgui.Spacing()
            if not config.script_enabled then
                ui.dot_label(u8"Скрипт: Выкл", { 0.60, 0.62, 0.68, 1.0 }, false)
            elseif config.auto_catch then
                ui.dot_label(u8"Режим: Auto", { 0.20, 0.92, 0.45, anim.pulse_glow }, true)
            else
                ui.dot_label(u8"Режим: Manual", { 0.95, 0.38, 0.38, 1.0 }, false)
            end
            imgui.TextDisabled("%s", get_active_model_name():sub(1, 21))
            imgui.EndChild()

            imgui.SameLine(0, 12)

            imgui.BeginChild("##MainContent", imgui.ImVec2(0, 0), false,
                imgui.WindowFlags.NoScrollbar + imgui.WindowFlags.NoScrollWithMouse)
            local cur_nav = NAV_ITEMS[state.main_tab] or NAV_ITEMS[1]
            local content_w = imgui.GetContentRegionAvail().x

            imgui.SetCursorPos(imgui.ImVec2(14, 10))
            imgui.TextColored(imgui.ImVec4(ar, ag, ab, 1.0), u8(cur_nav.label))
            imgui.SameLine(0, 10)
            imgui.TextDisabled(u8("· " .. cur_nav.sub))
            imgui.SameLine(content_w - 30)
            imgui.SetCursorPosY(8)
            if ui.icon_close_btn("main_x", 22, { apple_traffic = true }) then
                state.main_open[0] = false
            end
            imgui.SetCursorPosY(35)
            imgui.Separator()

            imgui.SetCursorPosY(imgui.GetCursorPosY() + 4.0 + anim.tab_slide_y)
            imgui.PushStyleVarFloat(imgui.StyleVar.Alpha, anim.main_alpha * anim.tab_fade)

            if state.main_tab == 1 then
                imgui.BeginChild("##EditorBox", imgui.ImVec2(-1, 0), true)
                imgui.TextDisabled(u8"Режим работы")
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

                imgui.Spacing()
                imgui.TextDisabled(u8"Режим автоловли:")
                local ch_cm, new_cm = ui.segmented("ed_catch_mode", {
                    { id = "pickup", label = u8"На пикапе (ALT)" },
                    { id = "newsredak", label = u8"Команда /newsredak" }
                }, config.catch_mode, 28)
                if ch_cm then config.catch_mode = new_cm; cfg.save() end
                imgui.Spacing()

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

                imgui.TextDisabled(u8"Статус системы")
                if config.script_enabled then
                    ui.dot_label(u8"Асинхронный AI Worker активен", { 0.20, 0.92, 0.45, anim.pulse_glow }, true)
                else
                    ui.dot_label(u8"Скрипт выключен", { 0.92, 0.32, 0.32, 0.95 }, false)
                end

                imgui.Spacing()
                imgui.Separator()
                imgui.Spacing()

                imgui.TextDisabled(u8"Информация сессии")
                imgui.Text(u8"В кэше:");           imgui.SameLine(180); imgui.Text(string.format("%d записей", cfg.count_cache()))
                imgui.Text(u8"Опубликовано:");     imgui.SameLine(180); imgui.Text(tostring(session.published))
                imgui.Text(u8"Отклонено:");        imgui.SameLine(180); imgui.Text(tostring(session.rejected))
                imgui.Text(u8"Время сессии:");     imgui.SameLine(180); imgui.Text(format_duration(os.time() - session.start_time))
                imgui.Text(u8"Активная модель:");  imgui.SameLine(180); imgui.TextColored(imgui.ImVec4(ar, ag, ab, 1.0), "%s", get_active_model_name())
                imgui.Text(u8"Последний ответ:");  imgui.SameLine(180); imgui.TextUnformatted(u8(state.ai_worker_state))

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

            elseif state.main_tab == 2 then
                local no_sb = imgui.WindowFlags.NoScrollbar + imgui.WindowFlags.NoScrollWithMouse
                imgui.BeginChild("##CacheWrap", imgui.ImVec2(-1, 0), true, no_sb)
                imgui.TextDisabled(u8("Управление кэшем (" .. tostring(cfg.count_cache()) .. " записей)"))
                imgui.Spacing()

                local now_cc = os.clock()
                local confirm_cc = now_cc < (state.confirm_cache_tab_until or 0)
                local clr_cc_lbl = confirm_cc
                    and string.format("Подтвердить очистку (%ds)", math.ceil(state.confirm_cache_tab_until - now_cc))
                    or "Очистить кэш"
                if ui.button("cache_clear", imgui.ImVec2(confirm_cc and 205 or 145, 30), u8(clr_cc_lbl), {
                    bg = confirm_cc and { 0.85, 0.22, 0.22, 0.95 } or { 0.72, 0.22, 0.25, 0.88 },
                    bg_hover = { 0.90, 0.28, 0.30, 1.0 },
                    border_col = { 0.9, 0.3, 0.3 }
                }) then
                    if confirm_cc then
                        config.cache = {}
                        state.confirm_cache_tab_until = 0.0
                        cfg.save()
                        notify_chat(true, 0x22C55E, "[NewsAI] Кэш очищен.")
                    else
                        state.confirm_cache_tab_until = now_cc + 5.0
                    end
                end
                imgui.SameLine()
                if ui.button("cache_save", imgui.ImVec2(140, 30), u8"Сохранить", {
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
                imgui.BeginChild("##CacheList", imgui.ImVec2(-1, 0), true, imgui.WindowFlags.NoScrollWithMouse)
                local shown = 0
                local to_delete = nil
                local no_sb = imgui.WindowFlags.NoScrollbar + imgui.WindowFlags.NoScrollWithMouse
                local list_w = math.max(200.0, imgui.GetContentRegionAvail().x - 24.0)
                local wrap_k_w = math.max(120.0, list_w - 64.0)
                local wrap_v_w = math.max(120.0, list_w - 34.0)
                local lh = imgui.GetTextLineHeight()

                for k, v in pairs(config.cache) do
                    if filter == "" or k:find(filter, 1, true) or v:lower():find(filter, 1, true) then
                        shown = shown + 1
                        local ku8 = u8(k)
                        local vu8 = u8(v)
                        local lines_k = math.max(1, math.ceil((imgui.CalcTextSize(ku8).x + 8.0) / wrap_k_w))
                        local lines_v = math.max(1, math.ceil((imgui.CalcTextSize(vu8).x + 8.0) / wrap_v_w))
                        local card_h = math.max(66, 32 + (lines_k + lines_v) * (lh + 2.0))

                        imgui.PushStyleVarVec2(imgui.StyleVar.WindowPadding, imgui.ImVec2(12, 9))
                        imgui.BeginChild("##CacheItem_" .. shown, imgui.ImVec2(-1, card_h), true, no_sb)
                        local cw_in = imgui.GetContentRegionAvail().x
                        imgui.PushTextWrapPos(cw_in - 30.0)
                        imgui.TextDisabled("%s", ku8)
                        imgui.PopTextWrapPos()

                        imgui.SameLine(math.max(20.0, cw_in - 22.0))
                        if ui.icon_close_btn("cdel_" .. shown, 20, { circle = true }) then
                            to_delete = k
                        end

                        imgui.Spacing()
                        imgui.PushTextWrapPos(cw_in - 4.0)
                        imgui.TextColored(imgui.ImVec4(0.28, 0.90, 0.54, 1.0), "%s", vu8)
                        imgui.PopTextWrapPos()
                        imgui.EndChild()
                        imgui.PopStyleVar()
                        imgui.Spacing()
                        if shown >= 80 then break end
                    end
                end
                if to_delete then config.cache[to_delete] = nil; cfg.save() end
                if shown == 0 then imgui.TextDisabled(u8"Кэш пуст или ничего не найдено.") end
                if ui.smooth_scroll then ui.smooth_scroll("cache_list", 72.0) end
                imgui.EndChild()
                imgui.EndChild()

            elseif state.main_tab == 3 then
                local days = cfg.get_available_days()
                local num_days = #days
                if not state.stats_day_idx or state.stats_day_idx < 1 or state.stats_day_idx > num_days then
                    state.stats_day_idx = num_days
                end

                local no_sb = imgui.WindowFlags.NoScrollbar + imgui.WindowFlags.NoScrollWithMouse
                imgui.PushStyleVarVec2(imgui.StyleVar.WindowPadding, imgui.ImVec2(12, 10))
                imgui.BeginChild("##StatsWrap", imgui.ImVec2(-1, 0), true, no_sb)
                local cur_day_meta = days[state.stats_day_idx] or { key = cfg.get_today_key(), label = "Сегодня" }
                local day_data = cfg.ensure_day(cur_day_meta.key)

                imgui.TextDisabled(u8("Статистика · " .. cur_day_meta.label))
                if num_days <= 1 then
                    imgui.SameLine(imgui.GetContentRegionAvail().x - 210)
                    ui.button("stats_day_only", imgui.ImVec2(210, 24), u8(cur_day_meta.label), {
                        bg = { 0.12, 0.14, 0.20, 0.90 }, border_alpha = 0.25
                    })
                else
                    imgui.SameLine(imgui.GetContentRegionAvail().x - 295)
                    imgui.PushItemWidth(295)
                    local ch_d, new_d = ui.slider_int("stats_day_sld", u8(cur_day_meta.label), state.stats_day_idx, 1, num_days, "%d", 1)
                    if ch_d then
                        state.stats_day_idx = math.max(1, math.min(num_days, new_d))
                    end
                    imgui.PopItemWidth()
                end

                local cw = (imgui.GetContentRegionAvail().x - 24) / 4
                local function StatCard(lbl, val, col)
                    imgui.PushStyleVarVec2(imgui.StyleVar.WindowPadding, imgui.ImVec2(10, 8))
                    imgui.BeginChild("##Stat_" .. lbl, imgui.ImVec2(cw, 58), true, no_sb)
                    imgui.TextDisabled("%s", u8(lbl))
                    imgui.TextColored(col, "%s", u8(val))
                    imgui.EndChild()
                    imgui.PopStyleVar()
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
                    if v >= 1000000 then
                        local s = string.format("$%.1fM", v / 1000000):gsub("%.0M", "M")
                        return s
                    end
                    if v >= 1000 then return string.format("$%.0fK", v / 1000) end
                    return "$" .. tostring(v)
                end

                local evs = session.income_events or {}
                local ev_count = #evs
                local target_min_max = 1
                local sum_evs = 0
                local peak_ev = 0
                for i = 1, ev_count do
                    local v = evs[i].amount or 0
                    sum_evs = sum_evs + v
                    if v > peak_ev then peak_ev = v end
                    if v > target_min_max then target_min_max = v end
                end
                anim.min_max = ui.damp(anim.min_max, target_min_max, 9.0, dt)
                local disp_min_max = math.max(1.0, anim.min_max)

                imgui.Spacing()
                local last_ev_amt = (ev_count > 0) and (evs[ev_count].amount or 0) or 0
                imgui.TextDisabled(u8(string.format("Каждая прибавка денег (%d) · Сумма: %s · Последняя: %s",
                    ev_count, format_signed_money(sum_evs), format_signed_money(last_ev_amt))))
                imgui.PushStyleVarVec2(imgui.StyleVar.WindowPadding, imgui.ImVec2(10, 8))
                imgui.BeginChild("##Graph60", imgui.ImVec2(-1, 96), true, no_sb)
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

                local slots = math.max(12, ev_count)
                local bar_step = gw / slots
                local hovered_ev = nil
                local mp = io.MousePos
                if ev_count > 0 and imgui.IsWindowHovered() and mp.x >= gx0 and mp.x <= gx0 + gw and mp.y >= gp.y and mp.y <= gp.y + gs.y then
                    local idx_h = math.max(1, math.min(slots, math.floor((mp.x - gx0) / bar_step) + 1))
                    if idx_h <= ev_count then hovered_ev = idx_h end
                end

                for i = 1, ev_count do
                    local val = evs[i].amount or 0
                    anim.min_bars[i] = ui.damp(anim.min_bars[i] or 0.0, val, 11.0, dt)
                    local frac = math.min(1.0, anim.min_bars[i] / disp_min_max)
                    local bh = math.max(3.0, frac * gh)
                    local x1 = gx0 + (i - 1) * bar_step + 1.5
                    local x2 = math.max(x1 + 2.5, gx0 + i * bar_step - 1.5)
                    local y1 = gy1 - bh
                    local is_hov = (hovered_ev == i)
                    local bar_col = is_hov and ui.col32(1.0, 1.0, 1.0, 0.95) or ui.col32(ar, ag, ab, 0.92)
                    draw:AddRectFilled(imgui.ImVec2(x1, y1), imgui.ImVec2(x2, gy1), bar_col, 2.0)
                    if is_hov then
                        local cx = (x1 + x2) * 0.5
                        draw:AddLine(imgui.ImVec2(cx, gy0), imgui.ImVec2(cx, gy1), ui.col32(1.0, 1.0, 1.0, 0.35), 1.0)
                    end
                end

                if ev_count == 0 then
                    local empty_s = u8"Ожидание первой прибавки денег..."
                    local ets = imgui.CalcTextSize(empty_s)
                    draw:AddText(imgui.ImVec2(gx0 + (gw - ets.x) * 0.5, gy0 + (gh - ets.y) * 0.5), ui.col32(0.50, 0.55, 0.65, 0.80), empty_s)
                else
                    draw:AddText(imgui.ImVec2(gx0, gy1 + 2), ui.col32(0.50, 0.55, 0.65, 0.85), tostring(evs[1].time or ""))
                    draw:AddText(imgui.ImVec2(gx0 + gw - 48, gy1 + 2), ui.col32(0.50, 0.55, 0.65, 0.85), tostring(evs[ev_count].time or ""))
                end

                if hovered_ev and evs[hovered_ev] then
                    local ev_item = evs[hovered_ev]
                    imgui.BeginTooltip()
                    imgui.TextDisabled("%s", tostring(ev_item.time or "") .. " · " .. u8(tostring(ev_item.src or "")))
                    imgui.TextColored(imgui.ImVec4(0.25, 0.90, 0.52, 1.0), "%s", format_signed_money(ev_item.amount or 0))
                    imgui.EndTooltip()
                end
                imgui.EndChild()
                imgui.PopStyleVar()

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
                imgui.TextDisabled(u8(string.format("Выручка по часам (24 ч) · За день: %s · Пик: %02d:00 (%s)",
                    format_signed_money(day_sum), peak_h_idx, format_money(peak_h_val))))
                imgui.PushStyleVarVec2(imgui.StyleVar.WindowPadding, imgui.ImVec2(10, 8))
                imgui.BeginChild("##Graph24", imgui.ImVec2(-1, 102), true, no_sb)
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

                local area_col = ui.col32(ar, ag, ab, 0.16)
                for h = 1, 23 do
                    local p1, p2 = pts[h], pts[h + 1]
                    if p1.y < gy21 - 1.0 or p2.y < gy21 - 1.0 then
                        local seg_steps = 4
                        for s = 0, seg_steps - 1 do
                            local t0 = s / seg_steps
                            local t1 = (s + 1) / seg_steps
                            local sx1 = p1.x + (p2.x - p1.x) * t0
                            local sx2 = p1.x + (p2.x - p1.x) * t1
                            local sy = p1.y + (p2.y - p1.y) * ((t0 + t1) * 0.5)
                            if sy < gy21 - 0.5 then
                                draw2:AddRectFilled(imgui.ImVec2(sx1, sy), imgui.ImVec2(sx2, gy21), area_col, 0.0)
                            end
                        end
                    end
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
                imgui.PopStyleVar()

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
                imgui.PopStyleVar()

            elseif state.main_tab == 4 then
                imgui.BeginChild("##VisualsBox", imgui.ImVec2(-1, 0), true, imgui.WindowFlags.NoScrollWithMouse)
                imgui.TextDisabled(u8"Стиль интерфейса")
                local ch_st, new_st = ui.segmented("ui_style_seg", {
                    { id = "Default", label = "Default" },
                    { id = "Apple",   label = "Apple" }
                }, config.ui_style or "Default", 32)
                if ch_st then
                    config.ui_style = new_st
                    cfg.save()
                end
                imgui.Spacing()

                imgui.TextDisabled(u8"Цвета акцента")
                imgui.Spacing()
                for i, pname in ipairs(cfg.ACCENT_ORDER) do
                    local c = cfg.ACCENT_PRESETS[pname]
                    if ui.color_circle("preset_" .. pname, 13.0, c, config.accent == pname, pname) then
                        config.accent = pname
                        cfg.save()
                    end
                    if i < #cfg.ACCENT_ORDER then imgui.SameLine(0, 10) end
                end

                imgui.Spacing()
                imgui.Separator()
                imgui.Spacing()
                imgui.TextDisabled(u8"Островок и мини-HUD")

                local c_isl, v_isl = ui.toggle("s_island", "Показывать Островок всегда", config.island_always_show)
                if c_isl then config.island_always_show = v_isl; cfg.save() end

                local cur_mode = config.island_display_mode or (config.island_show_profit and "profit" or "off")
                imgui.Text(u8"Метрика справа в Островке:")
                imgui.SameLine(0, 8)
                ui.info_badge("isl_profit_hint", u8"Выберите, что показывать справа в Островке в режиме покоя: чистую прибыль, доход в час (3M$/h), счётчик объявлений или скрыть.")
                local ch_m, new_m = ui.segmented("isl_mode_seg", {
                    { id = "profit",   label = u8"Прибыль" },
                    { id = "per_hour", label = u8"Доход/ч" },
                    { id = "ads",      label = u8"Объявы" },
                    { id = "off",      label = u8"Скрыть" }
                }, cur_mode, 28)
                if ch_m then
                    config.island_display_mode = new_m
                    config.island_show_profit = (new_m ~= "off")
                    cfg.save()
                end

                imgui.Spacing()
                local ch_sc, new_sc, rel_sc = ui.slider_float("isl_scale_sld", u8"Масштаб Островка", config.island_scale or 1.0, 0.75, 1.45, "%.2fx", 0.05)
                if ch_sc then
                    config.island_scale = new_sc
                    island_scale_buf[0] = new_sc
                end
                if rel_sc then cfg.save() end
                if ui.button("reset_isl_scale", imgui.ImVec2(140, 24), u8"Сбросить (1.0x)") then
                    config.island_scale = 1.0
                    island_scale_buf[0] = 1.0
                    cfg.save()
                end

                imgui.Spacing()
                local c_bank, v_bank = ui.toggle("s_bank", "Учитывать банковские поступления (PayDay / Зарплата)", config.track_bank_chat)
                if c_bank then config.track_bank_chat = v_bank; cfg.save() end

                local ch, vh = ui.toggle("s_hud", "Отображать дополнительный мини-HUD слева внизу", config.show_hud)
                if ch then config.show_hud = vh; cfg.save() end
                if ui.smooth_scroll then ui.smooth_scroll("visuals_box", 72.0) end
                imgui.EndChild()

            elseif state.main_tab == 5 then
                imgui.BeginChild("##SettingsSide", imgui.ImVec2(175, 0), true,
                    imgui.WindowFlags.NoScrollbar + imgui.WindowFlags.NoScrollWithMouse)
                if ui.button("set_save_all", imgui.ImVec2(152, 32), u8"Сохранить всё", {
                    bg = { 0.16, 0.68, 0.40, 0.90 }, bg_hover = { 0.22, 0.80, 0.48, 1.0 }, border_col = { 0.2, 0.85, 0.5 }
                }) then
                    config.api_key = ffi.string(api_key_buf)
                    config.openai_api_key = ffi.string(openai_key_buf)
                    config.openai_custom_url = ffi.string(openai_url_buf)
                    config.openai_model = ffi.string(openai_model_buf)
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
                    safe_str_copy(openai_key_buf, 256, config.openai_api_key or "")
                    safe_str_copy(openai_url_buf, 256, config.openai_custom_url or "")
                    safe_str_copy(openai_model_buf, 128, config.openai_model or "gpt-4o-mini")
                    safe_str_copy(proxy_buf, 256, config.proxy_addr or "")
                    safe_str_copy(prompt_buf, 32768, config.system_prompt or cfg.DEFAULT_PRO_PROMPT)
                    delay_buf[0] = config.auto_publish_delay or 3.0
                    catch_delay_buf[0] = config.catch_delay_ms or 250
                    poll_interval_buf[0] = config.auto_poll_interval or 700
                    island_scale_buf[0] = config.island_scale or 1.0
                    anti_admin_delay_buf[0] = config.anti_admin_delay_ms or 150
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

                local s_tabs = { u8"Общее", u8"Таймеры", u8"Оповещения", u8"AI" }
                if state.settings_tab > #s_tabs then state.settings_tab = #s_tabs end
                state.settings_tab = ui.side_tabs_group("cfg_sub_tabs", s_tabs, state.settings_tab, imgui.GetContentRegionAvail().x, 34)
                imgui.EndChild()

                imgui.SameLine()
                imgui.BeginChild("##SettingsMain", imgui.ImVec2(0, 0), true, imgui.WindowFlags.NoScrollWithMouse)

                if state.settings_tab == 1 then
                    imgui.TextDisabled(u8"Общие настройки")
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
                    local ch_scm, new_scm = ui.segmented("s_catch_mode_seg", {
                        { id = "pickup", label = u8"На пикапе (ALT)" },
                        { id = "newsredak", label = u8"Команда /newsredak" }
                    }, config.catch_mode, 28)
                    if ch_scm then config.catch_mode = new_scm; cfg.save() end
                    imgui.Spacing()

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

                    imgui.Spacing()
                    imgui.Separator()
                    imgui.Spacing()
                    imgui.TextDisabled(u8"Анти-Админ режим")
                    local c_aa, v_aa = ui.toggle("s_anti_admin", "Включить Анти-Админ режим", config.anti_admin_enabled)
                    if c_aa then
                        config.anti_admin_enabled = v_aa
                        state.anti_admin_triggered = false
                        cfg.save()
                    end
                    imgui.SameLine(0, 8)
                    ui.info_badge("aa_hint", u8"Отслеживает вопросы администратора в чате и диалогах (\"Вы тут? Ответ в /b\").\n- Простой выход (/q): обычный выход в логах.\n- Намеренный краш: жесткое падение клиента без пакета выхода -> сервер и админы фиксируют Краш / Таймаут.\n- Отключение без перезахода: разрывает сессию с сервером, оставляя GTA открытой.")

                    imgui.Text(u8"Действие при проверке:")
                    local ch_aa, new_aa = ui.segmented("s_aa_mode_seg", {
                        { id = "quit",       label = u8"Выход (/q)" },
                        { id = "crash",      label = u8"Намеренный краш" },
                        { id = "disconnect", label = u8"Отключение" }
                    }, config.anti_admin_mode or "quit", 28)
                    if ch_aa then config.anti_admin_mode = new_aa; cfg.save() end

                    imgui.Spacing()
                    imgui.Separator()
                    imgui.Spacing()
                    imgui.TextDisabled(u8"Прокси")
                    local c_px, v_px = ui.toggle("s_proxy", "Включить прокси", config.proxy_enabled)
                    if c_px then
                        config.proxy_enabled = v_px
                        http.set_proxy(config.proxy_enabled, config.proxy_addr)
                        cfg.save()
                    end
                    imgui.SameLine()
                    ui.info_badge("proxy_info", u8"SOCKS5 или HTTP прокси для скрипта и плагинов.\nПримеры: 127.0.0.1:10808, localhost:10808,\nsocks5://127.0.0.1:10808, http://127.0.0.1:10808")

                    if config.proxy_enabled then
                        imgui.Text(u8"SOCKS5 / HTTP прокси:")
                        imgui.PushItemWidth(-1)
                        if imgui.InputText("##ProxyInput", proxy_buf, 256) then
                            config.proxy_addr = ffi.string(proxy_buf)
                            http.set_proxy(config.proxy_enabled, config.proxy_addr)
                        end
                        imgui.PopItemWidth()
                        imgui.TextDisabled(u8"Например: 127.0.0.1:10808 или localhost:10808")
                    end

                elseif state.settings_tab == 2 then
                    imgui.TextDisabled(u8"Таймеры и задержки")
                    imgui.Spacing()
                    local c_d1, v_d1, rel_d1 = ui.slider_float("sld_autopub", u8"Время до автопубликации (сек)", config.auto_publish_delay or 3.0, 0.5, 10.0, "%.1f с", 0.5)
                    if c_d1 then
                        config.auto_publish_delay = v_d1
                        delay_buf[0] = v_d1
                        if state.auto_pub_active and state.auto_pub_remaining > v_d1 then
                            state.auto_pub_remaining = v_d1
                        end
                    end
                    if rel_d1 then cfg.save() end
                    imgui.Spacing()
                    local c_d2, v_d2, rel_d2 = ui.slider_int("sld_catch", u8"Задержка выбора из списка (мс)", config.catch_delay_ms or 250, 0, 1500, "%d мс", 50)
                    if c_d2 then
                        config.catch_delay_ms = v_d2
                        catch_delay_buf[0] = v_d2
                    end
                    if rel_d2 then cfg.save() end
                    imgui.Spacing()
                    local c_d3, v_d3, rel_d3 = ui.slider_int("sld_poll", u8"Интервал авто-нажатия ALT /newsredak (мс)", config.auto_poll_interval or 700, 350, 3000, "%d мс", 50)
                    if c_d3 then
                        config.auto_poll_interval = v_d3
                        poll_interval_buf[0] = v_d3
                        if state.last_poll_at > 0 then
                            state.next_poll_at = state.last_poll_at + (v_d3 / 1000.0)
                        else
                            state.next_poll_at = 0.0
                        end
                    end
                    if rel_d3 then cfg.save() end
                    imgui.Spacing()
                    local c_d4, v_d4, rel_d4 = ui.slider_int("sld_aa", u8"Задержка Анти-Админ реакции (мс)", config.anti_admin_delay_ms or 150, 0, 2000, "%d мс", 50)
                    if c_d4 then
                        config.anti_admin_delay_ms = v_d4
                        anti_admin_delay_buf[0] = v_d4
                    end
                    if rel_d4 then cfg.save() end

                elseif state.settings_tab == 3 then
                    imgui.TextDisabled(u8"Оповещения в чате SAMP")
                    local n1, nv1 = ui.toggle("n_pub", "Уведомлять о публикации объявления", config.notify_publish)
                    if n1 then config.notify_publish = nv1; cfg.save() end
                    local n2, nv2 = ui.toggle("n_rej", "Уведомлять об отклонении по ПРО", config.notify_reject)
                    if n2 then config.notify_reject = nv2; cfg.save() end
                    local n3, nv3 = ui.toggle("n_cat", "Уведомлять о поимке объявления из очереди", config.notify_catch)
                    if n3 then config.notify_catch = nv3; cfg.save() end
                    local n4, nv4 = ui.toggle("n_err", "Уведомлять об ошибках API", config.notify_error)
                    if n4 then config.notify_error = nv4; cfg.save() end
                    local n5, nv5 = ui.toggle("n_tim", "Показывать скорость ответа ИИ (сек) в чате", config.notify_timing)
                    if n5 then config.notify_timing = nv5; cfg.save() end

                elseif state.settings_tab == 4 then
                    imgui.TextDisabled(u8"Настройки AI")
                    imgui.Spacing()

                    local cur_api = config.ai_api_type or "gemini"
                    local api_lbl = (cur_api == "openai") and u8"OpenAI / совместимые" or u8"Google Gemini"
                    imgui.Text(u8"Тип API:")
                    imgui.PushItemWidth(-1)
                    if imgui.BeginCombo("##ApiTypeCombo", api_lbl) then
                        if imgui.Selectable(u8"Google Gemini", cur_api == "gemini") then
                            config.ai_api_type = "gemini"
                            cfg.save()
                        end
                        if imgui.Selectable(u8"OpenAI / совместимые", cur_api == "openai") then
                            config.ai_api_type = "openai"
                            cfg.save()
                        end
                        imgui.EndCombo()
                    end
                    imgui.PopItemWidth()

                    imgui.Spacing()

                    if (config.ai_api_type or "gemini") == "gemini" then
                        imgui.Text(u8"API ключ:")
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
                    else

                        imgui.Text(u8"API ссылка:")
                        imgui.SameLine(0, 8)
                        ui.info_badge("oai_url_hint", u8"Выберите стандартный адрес ChatGPT (OpenAI) или введите свой базовый адрес (DeepSeek, Groq, OpenRouter, свой прокси/локальный сервер).\nСкрипт сам подставит /v1/chat/completions при необходимости.")
                        local ch_url, new_url_mode = ui.segmented("oai_url_mode_seg", {
                            { id = "default", label = u8"ChatGPT (OpenAI)" },
                            { id = "custom",  label = u8"Своя ссылка" }
                        }, config.openai_url_mode or "default", 28)
                        if ch_url then
                            config.openai_url_mode = new_url_mode
                            cfg.save()
                        end

                        if (config.openai_url_mode or "default") == "custom" then
                            imgui.PushItemWidth(-1)
                            if imgui.InputTextWithHint("##OpenAiCustomUrl", u8"https://api.deepseek.com или полный /v1/chat/completions", openai_url_buf, 256) then
                                config.openai_custom_url = ffi.string(openai_url_buf)
                            end
                            imgui.PopItemWidth()
                            local resolved = resolve_openai_chat_url()
                            imgui.TextDisabled(u8("Эндпоинт: " .. (resolved ~= "" and resolved or "не задан")))
                        else
                            imgui.TextDisabled(u8("Эндпоинт: " .. cfg.OPENAI_DEFAULT_URL))
                        end

                        imgui.Spacing()
                        imgui.Text(u8"Токен ИИ:")
                        imgui.PushItemWidth(imgui.GetContentRegionAvail().x - 90)
                        local key_flags = state.show_api_key[0] and 0 or ((imgui.InputTextFlags and imgui.InputTextFlags.Password) or 32768)
                        if imgui.InputTextWithHint("##OpenAiKeyInput", u8"sk-...", openai_key_buf, 256, key_flags) then
                            config.openai_api_key = ffi.string(openai_key_buf)
                        end
                        imgui.PopItemWidth()
                        imgui.SameLine()
                        if ui.button("toggle_key_oai", imgui.ImVec2(82, 26), u8(state.show_api_key[0] and "Скрыть" or "Показать")) then
                            state.show_api_key[0] = not state.show_api_key[0]
                        end
                    end

                    imgui.Spacing()
                    imgui.Text(u8"Активная модель:")
                    if (config.ai_api_type or "gemini") == "gemini" then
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
                    else
                        imgui.PushItemWidth(imgui.GetContentRegionAvail().x - 165)
                        if imgui.BeginCombo("##OpenAiModelCombo", config.openai_model or "gpt-4o-mini") then
                            for _, mname in ipairs(openai_model_list) do
                                if imgui.Selectable(mname, (config.openai_model or "") == mname) then
                                    config.openai_model = mname
                                    safe_str_copy(openai_model_buf, 128, mname)
                                    cfg.save()
                                end
                            end
                            imgui.EndCombo()
                        end
                        imgui.PopItemWidth()
                        imgui.SameLine()
                        if ui.button("refresh_oai_models", imgui.ImVec2(158, 26), u8(state.models_loading and "Загрузка..." or "Обновить с API")) then
                            config.openai_api_key = ffi.string(openai_key_buf)
                            config.openai_custom_url = ffi.string(openai_url_buf)
                            config.proxy_addr = ffi.string(proxy_buf)
                            http.set_proxy(config.proxy_enabled, config.proxy_addr)
                            fetch_models_from_token()
                        end
                        imgui.PushItemWidth(-1)
                        if imgui.InputTextWithHint("##OpenAiModelCustom", u8"Или введите имя модели вручную (gpt-4o-mini, deepseek-chat...)", openai_model_buf, 128) then
                            config.openai_model = ffi.string(openai_model_buf)
                        end
                        imgui.PopItemWidth()
                    end

                    imgui.Spacing()
                    local temp_off = tonumber(config.ai_temp_offset) or 0.0
                    local temp_sign = (temp_off > 0.05) and "+" or ""
                    local temp_fmt = string.format("%s%%.1f (API %.2f)", temp_sign, get_ai_temperature())
                    local c_tp, v_tp, rel_tp = ui.slider_float("sld_ai_temp", u8"Температура ИИ", temp_off, -1.0, 1.0, temp_fmt, 0.1)
                    if c_tp then
                        config.ai_temp_offset = v_tp
                    end
                    if rel_tp then cfg.save() end
                    local r_lbl = u8"Живее, но риск выдумок"
                    local r_w = imgui.CalcTextSize(r_lbl).x
                    local aw_tp = imgui.GetContentRegionAvail().x
                    imgui.TextDisabled(u8"Строже по ПРО, но шаблоннее")
                    imgui.SameLine(math.max(10.0, aw_tp - r_w))
                    imgui.TextDisabled("%s", r_lbl)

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
                        config.openai_api_key = ffi.string(openai_key_buf)
                        config.openai_custom_url = ffi.string(openai_url_buf)
                        config.openai_model = ffi.string(openai_model_buf)
                        config.proxy_addr = ffi.string(proxy_buf)
                        config.system_prompt = ffi.string(prompt_buf)
                        http.set_proxy(config.proxy_enabled, config.proxy_addr)
                        run_ai_test(ffi.string(test_input_buf))
                    end
                    imgui.SameLine()
                    if state.test_loading then
                        ui.dot_label(u8"Генерация...", { ar, ag, ab, anim.pulse_glow }, true)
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
                if ui.smooth_scroll then ui.smooth_scroll("settings_main", 72.0) end
                imgui.EndChild()

            elseif state.main_tab == 6 then
                local no_sb = imgui.WindowFlags.NoScrollbar + imgui.WindowFlags.NoScrollWithMouse
                imgui.BeginChild("##LearnLeft", imgui.ImVec2(225, 0), true, no_sb)
                imgui.TextDisabled(u8"Авто-обучение AI")
                imgui.Spacing()
                local cl, vl = ui.toggle("auto_learn", "Автообучение", config.auto_learn)
                if cl then config.auto_learn = vl; cfg.save() end

                imgui.Spacing()
                local c_cnt = cfg.count_cache()
                imgui.Text(string.format(u8"Память: %d / 500", c_cnt))
                imgui.ProgressBar(math.min(1.0, c_cnt / 500), imgui.ImVec2(-1, 12), "")

                imgui.Spacing()
                local now_lc = os.clock()
                local confirm_lc = now_lc < (state.confirm_learn_clear_until or 0)
                local lc_lbl = confirm_lc
                    and string.format("Подтвердить (%ds)", math.ceil(state.confirm_learn_clear_until - now_lc))
                    or "Очистить всё"
                if ui.button("learn_clear", imgui.ImVec2(imgui.GetContentRegionAvail().x, 30), u8(lc_lbl), {
                    bg = confirm_lc and { 0.85, 0.22, 0.22, 0.95 } or { 0.72, 0.22, 0.25, 0.88 },
                    bg_hover = { 0.90, 0.28, 0.30, 1.0 },
                    border_col = { 0.9, 0.3, 0.3 }
                }) then
                    if confirm_lc then
                        config.cache = {}
                        config.learn_log = {}
                        state.confirm_learn_clear_until = 0.0
                        cfg.save()
                        notify_chat(true, 0x22C55E, "[NewsAI] История обучения и кэш очищены.")
                    else
                        state.confirm_learn_clear_until = now_lc + 5.0
                    end
                end

                imgui.Spacing()
                imgui.Separator()
                imgui.Spacing()
                imgui.PushTextWrapPos(imgui.GetContentRegionAvail().x)
                imgui.TextDisabled(u8"ИИ запоминает, как вы исправляете его ответы, и в следующий раз мгновенно подставляет ваш вариант из кэша.")
                imgui.PopTextWrapPos()
                imgui.EndChild()

                imgui.SameLine()
                imgui.BeginChild("##LearnRight", imgui.ImVec2(0, 0), true, imgui.WindowFlags.NoScrollWithMouse)
                imgui.TextDisabled(u8("Последние исправления (" .. tostring(#config.learn_log) .. ")"))
                imgui.Separator()
                imgui.Spacing()
                if #config.learn_log == 0 then
                    imgui.TextDisabled(u8"Пока нет ручных исправлений.")
                else
                    local del_idx = nil
                    local r_w = math.max(140.0, imgui.GetContentRegionAvail().x - 36.0)
                    local lh = imgui.GetTextLineHeight()
                    for i, item in ipairs(config.learn_log) do
                        local r_txt = u8("Было: " .. (item.raw or ""))
                        local a_txt = u8("AI: " .. (item.ai or ""))
                        local y_txt = u8("Вы: " .. (item.corrected or ""))
                        local l1 = math.max(1, math.ceil((imgui.CalcTextSize(r_txt).x + 8.0) / r_w))
                        local l2 = math.max(1, math.ceil((imgui.CalcTextSize(a_txt).x + 8.0) / r_w))
                        local l3 = math.max(1, math.ceil((imgui.CalcTextSize(y_txt).x + 8.0) / r_w))
                        local item_h = math.max(96, 48 + (l1 + l2 + l3) * (lh + 2.0))

                        imgui.PushStyleVarVec2(imgui.StyleVar.WindowPadding, imgui.ImVec2(12, 9))
                        imgui.BeginChild("##LearnItem_" .. i, imgui.ImVec2(-1, item_h), true, no_sb)
                        local iw = imgui.GetContentRegionAvail().x
                        imgui.TextColored(imgui.ImVec4(0.95, 0.78, 0.28, 1.0), "[" .. (item.time or "") .. "]")
                        imgui.SameLine(math.max(20.0, iw - 22.0))
                        if ui.icon_close_btn("ldel_" .. i, 20, { circle = true }) then
                            del_idx = i
                        end
                        imgui.PushTextWrapPos(iw - 4.0)
                        imgui.TextDisabled("%s", r_txt)
                        imgui.TextColored(imgui.ImVec4(0.95, 0.42, 0.42, 1.0), "%s", a_txt)
                        imgui.TextColored(imgui.ImVec4(0.28, 0.90, 0.54, 1.0), "%s", y_txt)
                        imgui.PopTextWrapPos()
                        imgui.EndChild()
                        imgui.PopStyleVar()
                        imgui.Spacing()
                    end
                    if del_idx then table.remove(config.learn_log, del_idx); cfg.save() end
                end
                if ui.smooth_scroll then ui.smooth_scroll("learn_right", 72.0) end
                imgui.EndChild()

            elseif state.main_tab == 7 then
                if ok_plg and plugins and plugins.render then
                    plugins.render(ar, ag, ab)
                else
                    imgui.BeginChild("##PluginsErr", imgui.ImVec2(-1, 0), true)
                    imgui.TextColored(imgui.ImVec4(0.95, 0.38, 0.38, 1.0), u8"Модуль плагинов не найден (NewsAI/plugins.lua).")
                    imgui.TextDisabled(u8"Перезапустите скрипт или обновите папку NewsAI с GitHub.")
                    imgui.EndChild()
                end

            elseif state.main_tab == 8 then
                imgui.BeginChild("##InfoBox", imgui.ImVec2(-1, 0), true, imgui.WindowFlags.NoScrollWithMouse)
                imgui.TextColored(imgui.ImVec4(ar, ag, ab, 1.0), u8"NewsAI v1.0.0")
                imgui.TextDisabled(u8"Умный помощник редактора СМИ (Arizona RP) на базе Gemini и OpenAI-совместимых API")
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
                if ui.button("info_open_key", imgui.ImVec2(195, 32), u8"Получить Gemini ключ") then
                    open_url_async("https://aistudio.google.com/apikey")
                end

                imgui.Spacing()
                imgui.Separator()
                imgui.Spacing()
                imgui.TextDisabled(u8"Возможности")
                imgui.BulletText(u8"Автоловля объявлений (пикап ALT и /newsredak) с пропуском занятых")
                imgui.BulletText(u8"Редакция по правилам ПРО через Google Gemini или OpenAI-совместимый API")
                imgui.BulletText(u8"Автообучение на ваших правках и мгновенный локальный кэш")
                imgui.BulletText(u8"Встроенная поддержка SOCKS5 и HTTP прокси")
                imgui.BulletText(u8"Система горячих плагинов (Plugins) и удаленный доступ через Telegram")
                imgui.BulletText(u8"Островок, мини-HUD, стили Default/Apple и статистика доходов")
                if ui.smooth_scroll then ui.smooth_scroll("info_box", 72.0) end
                imgui.EndChild()
            end
            imgui.PopStyleVar()
            imgui.EndChild()
        end
        imgui.End()
        imgui.PopStyleColor()
        imgui.PopStyleVar(3)
    end
)

local function mask_secret(s)
    s = tostring(s or "")
    if #s <= 8 then return (#s > 0) and string.rep("*", #s) or "(не задан)" end
    return s:sub(1, 4) .. "..." .. s:sub(-4)
end

local win_find_ready = false
local function ensure_win_find()
    if win_find_ready or not (has_k32 and k32) then return win_find_ready end
    local ok = pcall(ffi.cdef, [[
        typedef struct { uint32_t dwLowDateTime; uint32_t dwHighDateTime; } NAI_FILETIME;
        typedef struct {
            uint32_t dwFileAttributes;
            NAI_FILETIME ftCreationTime;
            NAI_FILETIME ftLastAccessTime;
            NAI_FILETIME ftLastWriteTime;
            uint32_t nFileSizeHigh;
            uint32_t nFileSizeLow;
            uint32_t dwReserved0;
            uint32_t dwReserved1;
            char cFileName[260];
            char cAlternateFileName[14];
        } NAI_WIN32_FIND_DATAA;
        void* __stdcall FindFirstFileA(const char* lpFileName, NAI_WIN32_FIND_DATAA* lpFindFileData);
        int __stdcall FindNextFileA(void* hFindFile, NAI_WIN32_FIND_DATAA* lpFindFileData);
        int __stdcall FindClose(void* hFindFile);
    ]])
    win_find_ready = ok
    return win_find_ready
end

local function scan_screens_dirs()
    local dirs = {}
    local seen_d = {}
    local function add_root(base)
        if not base or base == "" then return end
        for _, sub in ipairs({
            "\\GTA San Andreas User Files\\SAMP\\arizona\\screens",
            "\\GTA San Andreas User Files\\SAMP\\screens"
        }) do
            local d = base .. sub
            local k = d:lower()
            if not seen_d[k] and doesDirectoryExist(d) then
                seen_d[k] = true
                table.insert(dirs, d)
            end
        end
    end
    if type(getFolderPath) == "function" then
        local ok_d, d = pcall(getFolderPath, 0x05)
        if ok_d and type(d) == "string" and d ~= "" then
            add_root(d)
        end
    end
    local up = os.getenv("USERPROFILE") or ""
    if up ~= "" then
        add_root(up .. "\\Documents")
        add_root(up .. "\\OneDrive\\Documents")
        add_root(up .. "\\OneDrive\\" .. cp1251("Документы"))
    end
    local wd = getWorkingDirectory()
    for _, rel in ipairs({ "\\..\\SAMP\\arizona\\screens", "\\..\\SAMP\\screens", "\\screens" }) do
        local d = wd .. rel
        local k = d:lower()
        if not seen_d[k] and doesDirectoryExist(d) then
            seen_d[k] = true
            table.insert(dirs, d)
        end
    end
    return dirs
end

local function scan_files_recursive(dir, depth, out)
    if depth > 2 then return end
    local fdata = ffi.new("NAI_WIN32_FIND_DATAA")
    local h = k32.FindFirstFileA(dir .. "\\*", fdata)
    if h == nil or ffi.cast("intptr_t", h) == -1 then return end
    local subdirs = {}
    repeat
        local fn = ffi.string(fdata.cFileName)
        if fn ~= "." and fn ~= ".." then
            local is_dir = (bit.band(tonumber(fdata.dwFileAttributes) or 0, 16) ~= 0)
            local full = dir .. "\\" .. fn
            if is_dir then
                table.insert(subdirs, full)
            else
                local low = fn:lower()
                if low:find("%.png$") or low:find("%.jpg$") or low:find("%.jpeg$") or low:find("%.bmp$") then
                    local mt = tonumber(fdata.ftLastWriteTime.dwHighDateTime) * 4294967296.0 + tonumber(fdata.ftLastWriteTime.dwLowDateTime)
                    out[full] = mt
                end
            end
        end
    until k32.FindNextFileA(h, fdata) == 0
    k32.FindClose(h)
    for _, sd in ipairs(subdirs) do
        scan_files_recursive(sd, depth + 1, out)
    end
end

local function list_dir_files_meta(dirs)
    local out = {}
    if ensure_win_find() then
        for _, dir in ipairs(dirs) do
            scan_files_recursive(dir, 0, out)
        end
    end
    return out
end

local function copy_to_ascii_temp(src_path)
    local ext = src_path:match("(%.[^%.\\]+)$") or ".jpg"
    local tmp_root = os.getenv("TEMP") or os.getenv("TMP") or getWorkingDirectory()
    local dir = tmp_root .. "\\NewsAI_http"
    if not doesDirectoryExist(dir) then pcall(createDirectory, dir) end
    local dst = dir .. "\\_tg_scr_" .. tostring(math.floor(os.clock() * 1000)) .. ext
    local fin = io.open(src_path, "rb")
    if not fin then return src_path end
    local bytes = fin:read("*a")
    fin:close()
    if not bytes or #bytes == 0 then return src_path end
    local fout = io.open(dst, "wb")
    if not fout then return src_path end
    fout:write(bytes)
    fout:close()
    return dst
end

local function build_plugin_bridge()
    return {
        chat_log = function(color, fmt, ...)
            notify_chat(true, color or 0x3B82F6, fmt, ...)
        end,
        get_stats = function()
            local avail = cfg.get_available_days()
            local days = {}
            for _, dmeta in ipairs(avail) do
                local d = cfg.ensure_day(dmeta.key)
                table.insert(days, {
                    key = dmeta.key,
                    label = dmeta.label,
                    short = dmeta.short,
                    published = d.published,
                    rejected = d.rejected,
                    cash_earned = d.cash_earned,
                    bank_earned = d.bank_earned,
                    spent = d.spent,
                    net_profit = d.net_profit
                })
            end
            return {
                days = days,
                session = {
                    published = session.published,
                    rejected = session.rejected,
                    cash_earned = session.cash_earned,
                    bank_earned = session.bank_earned,
                    spent = session.spent,
                    net_profit = session.net_profit,
                    cache_count = cfg.count_cache(),
                    uptime_sec = math.max(0, os.time() - session.start_time)
                }
            }
        end,
        get_bot_state = function()
            local nick, id = get_self_nick_id()
            local srv = ""
            if isSampAvailable() and type(sampGetCurrentServerAddress) == "function" then
                local ok_s, ip, port = pcall(sampGetCurrentServerAddress)
                if ok_s and ip then srv = tostring(ip) .. ":" .. tostring(port or "") end
            end
            return {
                script_enabled = config.script_enabled,
                auto_catch = config.auto_catch,
                catch_mode = config.catch_mode,
                work_in_background = config.work_in_background,
                is_paused_by_aa = state.anti_admin_triggered,
                my_nick = nick,
                my_id = id,
                server_ip = srv,
                cash = get_current_cash() or 0,
                per_hour = calc_per_hour(),
                ai_api_type = config.ai_api_type or "gemini",
                model = config.model or "gemini-3.5-flash-lite",
                openai_model = config.openai_model or "gpt-4o-mini",
                openai_url_mode = config.openai_url_mode or "default",
                openai_custom_url = config.openai_custom_url or "",
                gemini_key_masked = mask_secret(config.api_key),
                openai_key_masked = mask_secret(config.openai_api_key),
                proxy_enabled = config.proxy_enabled,
                proxy_addr = config.proxy_addr
            }
        end,
        set_bot_state = function(patch)
            if type(patch) ~= "table" then return false end
            if patch.script_enabled ~= nil then
                config.script_enabled = (patch.script_enabled == true)
                if not config.script_enabled then
                    state.auto_pub_active = false
                    state.auto_pub_paused = false
                end
            end
            if patch.anti_admin_reset then
                state.anti_admin_triggered = false
            end
            if patch.auto_catch ~= nil then
                config.auto_catch = (patch.auto_catch == true)
            end
            if patch.ai_api_type == "gemini" or patch.ai_api_type == "openai" then
                config.ai_api_type = patch.ai_api_type
            end
            if patch.api_key ~= nil then
                config.api_key = tostring(patch.api_key)
                safe_str_copy(api_key_buf, 256, config.api_key)
            end
            if patch.model ~= nil then
                config.model = tostring(patch.model)
            end
            if patch.openai_api_key ~= nil then
                config.openai_api_key = tostring(patch.openai_api_key)
                safe_str_copy(openai_key_buf, 256, config.openai_api_key)
            end
            if patch.openai_model ~= nil then
                config.openai_model = tostring(patch.openai_model)
                safe_str_copy(openai_model_buf, 128, config.openai_model)
            end
            if patch.openai_url_mode ~= nil then
                config.openai_url_mode = tostring(patch.openai_url_mode)
            end
            if patch.openai_custom_url ~= nil then
                config.openai_custom_url = tostring(patch.openai_custom_url)
                safe_str_copy(openai_url_buf, 256, config.openai_custom_url)
            end
            cfg.save()
            return true
        end,
        take_screenshot = function(cb)
            if _G.MONET_VERSION ~= nil then
                if cb then cb(false, "Скриншот F8 поддерживается только на ПК") end
                return
            end
            local dirs = scan_screens_dirs()
            if #dirs == 0 then
                if cb then cb(false, "Не найдена папка SAMP\\screens") end
                return
            end
            local before = list_dir_files_meta(dirs)
            lua_thread.create(function()
                pcall(setVirtualKeyDown, 0x77, true)
                wait(80)
                pcall(setVirtualKeyDown, 0x77, false)
                local found_path = nil
                local best_mt = -1
                for _ = 1, 36 do
                    wait(125)
                    local now_files = list_dir_files_meta(dirs)
                    for full_path, mt in pairs(now_files) do
                        local old_mt = before[full_path]
                        if (not old_mt or mt > old_mt) and mt >= best_mt then
                            best_mt = mt
                            found_path = full_path
                        end
                    end
                    if found_path then break end
                end
                if found_path then
                    wait(240)
                    local safe_path = copy_to_ascii_temp(found_path)
                    if cb then cb(true, safe_path) end
                else
                    if cb then cb(false, "SA-MP не сохранил скриншот после нажатия F8") end
                end
            end)
        end,
        quit_game = function()
            state.anti_admin_triggered = true
            lua_thread.create(function()
                pcall(sampProcessChatInput, "/q")
                wait(400)
                pcall(sampDisconnectWithReason, 0)
                if has_k32 and k32 then
                    pcall(function() k32.TerminateProcess(k32.GetCurrentProcess(), 0) end)
                end
                os.exit(0)
            end)
        end
    }
end

function main()
    while not isSampAvailable() do wait(100) end
    sampRegisterChatCommand("smi", function()
        state.main_open[0] = not state.main_open[0]
    end)

    if ok_plg and plugins and plugins.init then
        pcall(plugins.init, build_plugin_bridge())
    end

    sampAddChatMessage(cp1251("{3B82F6}[NewsAI]{FFFFFF} v1.0.0 загружен! {3B82F6}F3{FFFFFF} или {3B82F6}/smi{FFFFFF} — меню."), 0x3B82F6)

    while true do
        wait(0)
        http.tick()
        if ok_plg and plugins and plugins.tick then
            pcall(plugins.tick)
        end
        update_money_tracker()

        if ok_plg and plugins and plugins.emit and isSampAvailable() then
            local ok_gs, gs = pcall(sampGetGamestate)
            if ok_gs and type(gs) == "number" then
                if state.last_gamestate == 3 and gs ~= 3 and not state.anti_admin_triggered then
                    if (os.clock() - (state.last_disc_alert_at or 0)) > 8.0 then
                        state.last_disc_alert_at = os.clock()
                        plugins.emit("disconnect", { reason = "gamestate_" .. tostring(gs), text = "Статус подключения изменился (gamestate " .. tostring(gs) .. ")" })
                    end
                end
                state.last_gamestate = gs
            end

            if config.script_enabled and sampIsLocalPlayerSpawned() then
                if state.spawned_at == 0.0 then state.spawned_at = os.clock() end
                local cur_int = type(getActiveInterior) == "function" and getActiveInterior() or 0
                local px, py, pz = getCharCoordinates(PLAYER_PED)
                if state.last_pos and state.last_interior == cur_int and (os.clock() - state.spawned_at) > 5.0 and not isCharInAnyCar(PLAYER_PED) then
                    local dx = px - state.last_pos[1]
                    local dy = py - state.last_pos[2]
                    local dz = pz - state.last_pos[3]
                    local d2d = math.sqrt(dx * dx + dy * dy)
                    if (dz >= 3.2 or d2d >= 30.0) and (os.clock() - (state.last_check_alert_at or 0)) > 12.0 then
                        state.last_check_alert_at = os.clock()
                        local why = (dz >= 3.2) and "Подброс (/slap)" or "Резкий телепорт"
                        plugins.emit("admin_check", {
                            source = "physics",
                            reason = why,
                            text = string.format("Смещение: dXY=%.1fм, dZ=%.1fм", d2d, dz)
                        })
                    end
                end
                state.last_pos = { px, py, pz }
                state.last_interior = cur_int
            else
                state.last_pos = nil
                state.spawned_at = 0.0
            end
        end
        if session.stats_dirty and (os.clock() - session.last_stats_save) > 5.0 then
            session.last_stats_save = os.clock()
            session.stats_dirty = false
            cfg.save_stats()
        end

        if config.script_enabled and not state.anti_admin_triggered and config.auto_catch and config.auto_poll
           and not state.active_ad and os.clock() >= (state.catching_until or 0)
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

        if wasKeyPressed(0x72) then
            state.main_open[0] = not state.main_open[0]
        end
    end
end
