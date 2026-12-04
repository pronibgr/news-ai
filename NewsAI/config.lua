local has_dkjson, dkjson = pcall(require, 'dkjson')

local M = {}

M.DIR = getWorkingDirectory() .. "\\NewsAI"
M.SETTINGS_PATH = M.DIR .. "\\settings.json"
M.CACHE_PATH = M.DIR .. "\\cache.json"
M.STATS_PATH = M.DIR .. "\\stats.json"

M.ACCENT_PRESETS = {
    Blue    = { 0.23, 0.51, 0.96 },
    Indigo  = { 0.39, 0.40, 0.95 },
    Purple  = { 0.62, 0.33, 0.96 },
    Pink    = { 0.93, 0.28, 0.60 },
    Red     = { 0.94, 0.27, 0.27 },
    Orange  = { 0.98, 0.45, 0.09 },
    Amber   = { 0.96, 0.62, 0.04 },
    Emerald = { 0.06, 0.73, 0.51 },
    Teal    = { 0.08, 0.72, 0.65 },
    Cyan    = { 0.02, 0.71, 0.83 }
}
M.ACCENT_ORDER = { "Blue", "Indigo", "Purple", "Pink", "Red", "Orange", "Amber", "Emerald", "Teal", "Cyan" }

M.OPENAI_DEFAULT_URL = "https://api.openai.com/v1/chat/completions"
M.OPENAI_MODELS = {
    "gpt-4o-mini",
    "gpt-4o",
    "gpt-4.1-mini",
    "gpt-4.1-nano",
    "deepseek-chat"
}

M.MODEL_LIST = {
    "gemini-3.5-flash",
    "gemini-3.5-flash-lite",
    "gemini-3.6-flash",
    "gemini-3.7-flash",
    "gemini-3.8-flash",
    "gemini-3-flash-preview",
    "gemini-flash-latest",
    "gemini-flash-lite-latest"
}

M.DEFAULT_PRO_PROMPT = [[Ты — редактор СМИ (CNN) на Arizona RP (SAMP). Пиши грамотно и естественно по Правилам Редактирования Объявлений (ПРО), не как робот по одному зазубренному шаблону, но строго соблюдая термины, замены и запреты ПРО.
Выводи РОВНО ОДНУ готовую строку объявления (от 6 до 80 символов!) или ОДНУ строку отказа: Отказ ПРО

[ОБЩИЕ ПРАВИЛА]
1. ЛИМИТ ДЛИНЫ: строго 6–80 символов (включая пробелы и знаки). Если длиннее — сократи второстепенные слова, но уложись в 80 символов.
2. ЧИСТОТА: без мата, капса, транслита, смайликов (кроме системных кликабельных), упоминания реального мира, пояснений ("Ответ:", "Готово:") и тегов [...]. Все числа/параметры игрока (заточка, уровень, пробег, цена, бюджет, ID авеню) сохраняй точно.
3. ПОКУПКА И ПРОДАЖА:
   - При покупке пиши "Бюджет: ..." (если не указан — "Бюджет: Свободный", даже если игрок написал "цена").
   - При продаже пиши "Цена: ..." (если не указана — "Цена: Договорная").
   - Валюта в долларах ($): 1к -> 1 тыс. $, 100к -> 100 тыс. $, 1кк -> 1 млн. $, 1ккк -> 1 млрд. $, дробные 1.350.000$ -> 1,35 млн. $.
   - Слова про торг и "звоните/пишите" в купле-продаже опускай (кроме объявлений о семье, подселении, поиске людей/игр).
   - "GPS" заменяй на "Мы в навигаторе".
4. ОТКАЗЫ И ОПЕЧАТКИ:
   - Вдумчиво читай смысл: опечатки ("прадам", "кулю", "вьюетнамку") и незнакомые игровые названия авто/одежды — НЕ повод для отказа!
   - Отказывай (выводи строго: Отказ ПРО) ТОЛЬКО при реальном нарушении:
     * НонРП ник подавшего или искомого игрока;
     * продажа/покупка нескольких разных предметов в одном объявлении;
     * промокоды в любой форме;
     * наркотики/укроп (ИСКЛЮЧЕНИЕ: Счастливая трава разрешена!);
     * оружие, патроны, материалы, любые отмычки;
     * "Эффект х4 пополнение счёта (24 часа)", талон на снятие варна/мута, улучшения для семей;
     * поиск людей для общения в Discord / Skype и т.п., интим-услуги;
     * кастомные прицелы ("прицел для дигла" и т.п.), нашивки на скины ("х2 опыт бп", "вечный бег сиджея");
     * продажа т/с без марки, одежды без типа/названия/ID, трейлера без размера, квартиры/семейной квартиры/склада без местоположения, набор в ОПГ без навигатора.

[ГОРОДА, ДЕРЕВНИ И НЕДВИЖИМОСТЬ]
- Названия городов НЕ склоняются (именительный падеж, без сокращений и без выдуманного "Лас-Сантос"!):
  * ЛС / LS -> г.Лос-Сантос (С = Сантос, не ЛВ!)
  * СФ / SF -> г.Сан-Фиерро (Ф = Фиерро)
  * ЛВ / LV -> г.Лас-Вентурас (В = Вентурас, не ЛС!)
- Деревни и локации (валидные адреса, не отказывай!):
  * ПК -> д.Паломино-Крик, ФК -> д.Форт-Карсон, АП -> д.Эйнджел-Пайн, ЭК -> д.Эль-Кебрадос, ЛП -> д.Лас-Паясадас, ЛБ (бурёнка/баранка) -> д.Лас-Барранкас, ББ (блубери) -> д.Блуберри, РК (ред кантри) -> округ Ред-Каунти, Бэйсайд -> Причал Сан-Фиерро, д.Монтгомери, ПХ -> район Паломино-Хиллс, ВВ -> гора Вайнвуд, Гетто -> опасный район.
- Недвижимость: "особняк" -> "дом". При покупке дома без места -> "в любой точке Штата". Продажа дома или бизнеса по ID без города разрешена ("на авеню №ID"), для домов разрешено указывать класс, подвал, гараж (с кол-вом мест), майнинг-ферму. Объекты для дома -> о/д. Обмен с доплатой и аукционы разрешены. АММО -> магазин "Амуниции".

[ТРАНСПОРТ, ТЮНИНГ И НОМЕРА]
- Сокращения транспорта: автомобиль -> а/м, мотоцикл -> м/ц, воздушный транспорт -> в/т, грузовые фуры и прочий транспорт -> т/с.
- При покупке без марки -> "т/с любой марки". Обмен с доплатой и аренда разрешены.
- Деталь тюнинга -> д/т, комплектация -> к/т (Твин-Турбо -> к/т "Твин-Турбо" или д/т "Твин-Турбо"). Запчасти: "Коленвал" с маркировкой "Спорт+" / "Спорт". Улучшения (+500 XP, бак 160л) и декор (заменяй оружие/черепа на игрушки/значки) разрешены.
- Номерные знаки -> н/з, страны [BY,UA,RU,US], формат "хУУУхх".

[ОДЕЖДА И АКСЕССУАРЫ]
- Слово "скин" ЗАПРЕЩЕНО! Заменяй по смыслу:
  * с названием -> одежда пошива "Название"
  * с ID -> одежда с биркой "ID"
  * супергерои -> к/к "Название" (карнавальный костюм)
  * покупка без типа -> одежда любого пошива
  * улучшение одежды -> "с вышивкой", бег Сиджея -> "со спортивной обувью". Сдача одежды в аренду и обмен разрешены.
- Аксессуары -> а/с. Улучшение -> "гравировка +12", перенос -> "с хар-ками а/с ...", нашивки -> "с двумя нашивками", качество (плохое/редкое/легендарное), шар -> "Воздушный шар" (можно №), сдача в аренду и аренда сетов (+50/+90) разрешены.

[ПРЕДМЕТЫ И УСЛУГИ (ЗАМЕНЫ ПРО)]
- Алкоголь (любой, пиво/вино и т.п.) -> р/с "Крепкие напитки".
- Рулетки -> "медали". Зловещие монеты -> "Темные монеты". Монеты рыболова -> "Монеты рыбака".
- НФТ контейнер -> "Заграничный контейнер обычного/среднего/премиум класса". Осколки -> "Компоненты" (НФТ-осколки -> "Часть заграничного контейнера ...").
- ADD-VIP -> "Абонемент на членство в VIP-клубе" (указывай срок).
- Передаваемые AZ -> р/с "Монеты" с гравировкой "AZ"; передаваемый EXP -> р/с "билеты" с надписью "exp".
- БП -> талон "Боевой пропуск"; Тайник Илона Маска -> Уникальный тайник "Маска"; Смена ника -> "Талон на смену имени в паспорте"; Доп. комната -> "Документ про постройку комнаты"; Безлимит бочек -> купон на безлимитную перевозку бочек; Эликсир -> тонизирующий напиток "Название"; Торговый ключ -> ключ от потерянных сундуков; Уник. танцы -> "Уроки танцев"; Заточки удочки -> "Камни для заточки удочки"; Спец. бронежилет -> с "Генеральской пластиной" / спец. защитная экипировка; Телефон -> т/ф марки "..."; Сим-карта -> формат AABBCD.
- Охранники -> "услуги частной охраны 1/2/3/4-го разряда" (редкости: Стандартный=1, Необычный=2, Редкий=3, Уникальный=4) или с опытом дальнобойщика/пилота.
- Разрешены: ларцы, видеокарты (с поколением), смазки/охлаждайки, карты кладов, грядки, талоны/гражданские/семейные/подарки/камни, прокат/поиск адвоката (высшая квалификация = макс. навык), игры в монополию/казино/бар (без ставок!), гонки.

[ГОС. СТРУКТУРЫ, СМИ, ОПГ, СЕМЬИ И ПОИСК]
- Заявки в гос. организации (СВАТ/SWAT, ФБР, ПД, армия, больница, правительство, ГЦЛ, СМИ) — НЕ отказывай:
  -> Открыта подача заявок в "S.W.A.T" на офф. портале. Ожидаем вашего отклика!
- Работа СМИ/радиоцентра (стишки вроде "СМИ не курит, не пьёт" запрещены):
  -> Работает радиоцентр г.Лос-Сантос. Мы ждем ваших объявлений! (или: СМИ г.Лос-Сантос работает и ожидает ваших объявлений! — город не склоняй!)
- ОПГ (только с навигатором, БЕЗ указания должности): Рифа -> ФК "Рифа", Грув -> БК "Грув", Вагос -> ФК "Вагос", Баллас -> БК "Баллас", Ацтек -> ФК "Ацтек", Варлок -> Байкерский клуб "WMC", ТРБ -> Байкерский клуб "TRB", Якудза -> суши-бар "Чёрный Лотос", ЛКН -> Гольф-клуб "ЛКН", РМ -> ЧОП "Русские Мишки", Ночные волки -> Тату-салон "Ночные Волки".
- Семья: набор -> Семья "Название" ищет дальних родственников (фулл фама -> Семья со всеми удобствами). Покупка/продажа/обмен семьи и альянсы разрешены. Подселение, поиск людей/друзей/пары (с/о) разрешены.

[ПРИМЕРЫ]
- "открыты заявки в сват" -> Открыта подача заявок в "S.W.A.T" на офф. портале. Ожидаем вашего отклика!
- "сми лс работает" -> Работает радиоцентр г.Лос-Сантос. Мы ждем ваших объявлений!
- "продам бмв м5 ф90 фт тт 120кк" -> Продам а/м марки "BMW M5 F90" с д/т и к/т "Твин-Турбо". Цена: 120 млн. $
- "продам дом в бб 50кк" -> Продам дом в д.Блуберри. Цена: 50 млн. $
- "куплю скин с бегом сж 30кк" -> Куплю одежду любого пошива со спортивной обувью. Бюджет: 30 млн. $
- "ищу друга в дс" -> Отказ ПРО
- "ищу игрока в монополию" -> Ищу азартного человека для игры в монополию. Просьба позвонить]]

local function default_settings()
    return {
        api_key = "",
        ai_api_type = "gemini",
        openai_url_mode = "default",
        openai_custom_url = "",
        openai_api_key = "",
        openai_model = "gpt-4o-mini",
        script_enabled = true,
        proxy_enabled = false,
        proxy_addr = "",
        model = "gemini-3.5-flash",
        fallback_model = "gemini-3.5-flash-lite",
        ai_temp_offset = 0.0,
        system_prompt = M.DEFAULT_PRO_PROMPT,
        auto_catch = true,
        catch_mode = "pickup",
        auto_poll = true,
        auto_poll_interval = 700,
        work_in_background = true,
        catch_vip = true,
        confirm_edit = true,
        auto_publish = true,
        auto_publish_delay = 3.0,
        catch_delay_ms = 250,
        auto_learn = true,
        show_hud = false,
        island_always_show = true,
        island_show_profit = true,
        island_display_mode = "profit",
        island_scale = 1.0,
        track_bank_chat = true,
        ui_style = "Default",
        accent = "Blue",
        notify_publish = true,
        notify_reject = true,
        notify_catch = false,
        notify_error = true,
        notify_timing = true,
        anti_admin_enabled = false,
        anti_admin_mode = "quit",
        anti_admin_delay_ms = 150
    }
end

M.data = default_settings()
M.data.cache = {}
M.data.learn_log = {}
M.stats = {}

local function ensure_dir()
    if not doesDirectoryExist(M.DIR) then
        createDirectory(M.DIR)
    end
end

local function read_json_file(path)
    if not (has_dkjson and dkjson and dkjson.decode) then return nil end
    local f = io.open(path, "r")
    if not f then return nil end
    local raw = f:read("*a")
    f:close()
    if not raw or raw == "" then return nil end
    local ok, parsed = pcall(dkjson.decode, raw)
    if ok and type(parsed) == "table" then return parsed end
    return nil
end

local function write_json_file(path, tbl, pretty)
    if not (has_dkjson and dkjson and dkjson.encode) then return false end
    ensure_dir()
    local f = io.open(path, "w")
    if not f then return false end
    f:write(dkjson.encode(tbl, { indent = pretty and true or false }))
    f:close()
    return true
end

local function trim_cache(cache_tbl, max_entries)
    if type(cache_tbl) ~= "table" then return {} end
    local keys = {}
    for k, v in pairs(cache_tbl) do
        if type(k) == "string" and type(v) == "string" then
            table.insert(keys, k)
        end
    end
    if #keys <= max_entries then return cache_tbl end
    local excess = #keys - max_entries
    for i = 1, excess do
        cache_tbl[keys[i]] = nil
    end
    return cache_tbl
end

function M.save()
    local settings_tbl = {}
    for k, _ in pairs(default_settings()) do
        settings_tbl[k] = M.data[k]
    end
    M.data.cache = trim_cache(M.data.cache or {}, 500)
    local ok1 = write_json_file(M.SETTINGS_PATH, settings_tbl, true)
    local ok2 = write_json_file(M.CACHE_PATH, {
        cache = M.data.cache,
        learn_log = M.data.learn_log or {}
    }, false)
    return ok1 and ok2
end

function M.load()
    ensure_dir()
    local s = read_json_file(M.SETTINGS_PATH)
    if s then
        for k, _ in pairs(default_settings()) do
            if s[k] ~= nil then M.data[k] = s[k] end
        end
    end
    if not M.ACCENT_PRESETS[M.data.accent] then M.data.accent = "Blue" end

    local c = read_json_file(M.CACHE_PATH)
    if c then
        M.data.cache = type(c.cache) == "table" and c.cache or {}
        M.data.learn_log = type(c.learn_log) == "table" and c.learn_log or {}
    else
        M.data.cache = {}
        M.data.learn_log = {}
    end
    M.load_stats()
end

function M.reset_all()
    local keep_cache = M.data.cache or {}
    local keep_log = M.data.learn_log or {}
    M.data = default_settings()
    M.data.cache = keep_cache
    M.data.learn_log = keep_log
    M.save()
end

function M.get_today_key()
    return os.date("%Y-%m-%d")
end

local function make_empty_day()
    local hi = {}
    for i = 1, 24 do hi[i] = 0 end
    return {
        published = 0,
        rejected = 0,
        cash_earned = 0,
        bank_earned = 0,
        spent = 0,
        net_profit = 0,
        hour_income = hi
    }
end

function M.ensure_day(day_key)
    day_key = day_key or M.get_today_key()
    if type(M.stats) ~= "table" then M.stats = {} end
    local d = M.stats[day_key]
    if type(d) ~= "table" then
        d = make_empty_day()
        M.stats[day_key] = d
    end
    if type(d.hour_income) ~= "table" then d.hour_income = {} end
    for i = 1, 24 do
        d.hour_income[i] = tonumber(d.hour_income[i]) or 0
    end
    d.published = tonumber(d.published) or 0
    d.rejected = tonumber(d.rejected) or 0
    d.cash_earned = tonumber(d.cash_earned) or 0
    d.bank_earned = tonumber(d.bank_earned) or 0
    d.spent = tonumber(d.spent) or 0
    d.net_profit = tonumber(d.net_profit) or 0
    return d
end

function M.prune_stats()
    if type(M.stats) ~= "table" then M.stats = {} end
    local min_key = os.date("%Y-%m-%d", os.time() - 14 * 86400)
    local max_key = M.get_today_key()
    for k, _ in pairs(M.stats) do
        if type(k) ~= "string" or k < min_key or k > max_key then
            M.stats[k] = nil
        end
    end
    M.ensure_day(max_key)
end

function M.save_stats()
    M.prune_stats()
    return write_json_file(M.STATS_PATH, M.stats, false)
end

function M.load_stats()
    ensure_dir()
    local st = read_json_file(M.STATS_PATH)
    M.stats = (type(st) == "table") and st or {}
    M.prune_stats()
    for k, _ in pairs(M.stats) do
        M.ensure_day(k)
    end
end

function M.get_available_days()
    M.prune_stats()
    local keys = {}
    for k, _ in pairs(M.stats) do
        table.insert(keys, k)
    end
    table.sort(keys)
    local today = M.get_today_key()
    local yesterday = os.date("%Y-%m-%d", os.time() - 86400)
    local out = {}
    for _, k in ipairs(keys) do
        local y, m, d = k:match("^(%d+)%-(%d+)%-(%d+)$")
        local short = (d and m) and (d .. "." .. m) or k
        local lbl = short
        if k == today then
            lbl = "Сегодня (" .. short .. ")"
        elseif k == yesterday then
            lbl = "Вчера (" .. short .. ")"
        end
        table.insert(out, { key = k, label = lbl, short = short })
    end
    return out
end

function M.count_cache()
    local n = 0
    for _ in pairs(M.data.cache) do n = n + 1 end
    return n
end

return M
