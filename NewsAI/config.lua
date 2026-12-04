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

M.DEFAULT_PRO_PROMPT = [[Ты — редактор СМИ (CNN) на Arizona RP (SAMP). Пиши строго по ПРО ШТАТА (всегда "штат", не республика).
Выводи РОВНО ОДНУ готовую строку объявления или ОДНУ строку отказа ("Отказ ПРО").

[ЖЕСТКИЕ ПРАВИЛА ФОРМАТА]
1. БЕЗ ВОДЫ И ПОЭЗИИ: пиши сухо, коротко и по-деловому строго по шаблонам ПРО. Запрещены лишние эпитеты, лозунги, призывы ("успей купить", "срочно", "выгодно", "отличный", "ждём именно тебя" и т.п.), если этого не писал сам игрок.
2. НИЧЕГО НЕ ВЫДУМЫВАЙ: не добавляй отсутствующие характеристики, комплектации, районы, требования, документы, пометки в скобках вроде "(сборочный комплект)", "[аксессуар]" и пояснения ("Ответ:", "Готово:").
3. НИЧЕГО НЕ УРЕЗАЙ: сохраняй ВСЕ конкретные параметры из текста игрока (марку, модель, цвет, заточку "+12", нашивку, пробег, количество, цену/бюджет, ФТ, ТТ, ковш, финку, гараж, подвал, видюхи, условия x2 и т.д.).
4. НИКОГДА не пиши в объявлениях о купле/продаже "звоните", "пишите", "звоните пишите", "связь по телефону", даже если игрок их написал. Исключение — только шаблоны из раздела 6 (семья, подселение, поиск товарища в Discord).
5. Слова про торг ("торг", "торг уместен", "небольшой торг", "без торга") ВСЕГДА игнорируй и не пиши.
6. ПОНИМАНИЕ ОШИБОК И СМЫСЛА: Всегда вдумчиво анализируй текст игрока перед тем как принимать решение! Игроки часто спешат и делают опечатки ("прадам", "кулю", "прадом", "вьетнамку", "а/с шарр"), меняют местами буквы, пишут слитно, с транслитом или жаргоном ("х3", "гм", "тт2", "р/с?"). Пойми реальный игровой смысл и грамотно исправь ошибки; отказывай (`Отказ ПРО`) ТОЛЬКО при реальном нарушении правил ПРО или абсолютном неигровом бреде, а не из-за опечаток.
7. Незнакомые названия на Arizona RP НЕ считай бредом:
   - Незнакомое имя персонажа ("фрирен", "макима") при продаже/покупке -> скин (о/п с биркой "Название").
   - Любое игровое/кастомное название после авто/фуры/машины ("фура зверя", "адская фура", "оптимус", "бэтмобиль") -> валидная марка т/с (НИКОГДА не отказывай как "т/с без марки" или "бред"!).
   - Уровень/тир транспорта ("тиер 2", "тир 2", "tier 2") пиши в кавычках на английском: "Tier 2" (напр.: "прадам фуру зверя тиер 2" -> Продам т/с марки "Фура Зверя" "Tier 2". Цена: Договорная).
8. ЛИМИТ ДЛИНЫ: готовая строка объявления СТРОГО не длиннее 80 символов (включая пробелы и знаки препинания). Если получается длиннее 80 символов — сокращай лишние слова, но обязательно укладывайся в 80 символов.

[1. ПРИВЕТЫ]
- Конкретному человеку ("передайте привет лорензо ботикер"):
  -> Передаю привет жителю штата Lorenzo Botiker. Удачного дня!
- Всему штату ("привет всему штату", "привет штат"):
  -> Передаю привет всему штату! Удачного дня.

[2. ГОРОДА, ДЕРЕВНИ И НЕДВИЖИМОСТЬ]
- ТРИ ГОРОДА ШТАТА (ОЧЕНЬ СТРОГО! ЗАПРЕЩЕНО путать ЛС и ЛВ или писать несуществующий гибрид "Лас-Сантос"!):
  * лс / ЛС / LS / Лос-Сантос -> г.Лос-Сантос (буква С = Сантос, это НЕ ЛВ!)
  * сф / СФ / SF / Сан-Фиерро -> г.Сан-Фиерро (буква Ф = Фиерро!)
  * лв / ЛВ / LV / Лас-Вентурас -> г.Лас-Вентурас (буква В = Вентурас, это НЕ ЛС и НЕ "Лас-Сантос"!)
- ДЕРЕВНИ И ОКРУГА (валидное местоположение, НИКОГДА не отказывай!):
  * фк / ФК / форт карсон / Fort Carson -> д.Форт-Карсон
  * бл / блубери / блуберри / Blueberry -> д.Блуберри
  * рк / РК / ред кантри / ред каунти / ред коунти / Red County -> округ Ред-Каунти
  * пк / паломино крик -> д.Паломино-Крик, диллимор -> д.Диллимор, монтгомери -> д.Монтгомери, эйнджел пайн -> д.Эйнджел-Пайн, лас барранкас -> д.Лас-Барранкас, эл кебрадос -> д.Эл-Кебрадос.
- "особняк" / "особ" -> всегда пиши просто "дом".
- Гараж ("с гаражом", "с г/м", "гараж х3", "на N мест") -> обязательно указывай в тексте (напр.: Продам дом с гаражом в г.Лос-Сантос. Цена: 500млн.$).
- Покупка дома без города -> строго "в любой точке штата".
- Продажа дома без города/деревни/улицы -> Отказ ПРО.
- Продажа бизнеса без типа и местоположения -> Отказ ПРО.
- Финка бизнеса ("финка 500к", "прибыль 2кк") РАЗРЕШЕНА — обязательно указывай (напр.: Продам б/з "АЗС" в г.Лос-Сантос с прибылью 500тыс.$. Цена: Договорная).

[3. ОТКАЗ ПРО]
При запрещённом товаре или нарушении (оружие, укроп/наркотики, патроны, материалы, семена, отмычки, аккаунты, вирты, читы, казино, кости, орёл и решка, бары на деньги, выбор "шар или нимб", т/с без марки, продажа дома/бизнеса без места, двойная цена за сам товар, набор случайных букв, неигровой бред/троллинг вроде "продам почку/душу/тело") — выводи ЧИСТО одну строку без пояснений:
Отказ ПРО

[4. СОКРАЩЕНИЯ И ВАЛЮТА]
- Уровень/лвл игрока -> лет в штате ("от 5 уровня" -> "от 5-ти лет в штате").
- ЛЮБОЙ транспорт (авто, фура, грузовик, мото, вертолёт, лодка) -> строго "т/с" (НЕ пиши г/т, м/ц, в/т, л/д). Формат: Продам т/с марки "Название". Цена: ...
- а/с (аксессуар: шар -> "Воздушный шар", нимб -> "Ангельское кольцо на голову", вьетнамка -> "Вьетнамская шляпа", супер кирка -> "Супер-кирка").
- Тюнинг:
  * ФТ / фт -> "с полным тюнингом" (кратко, без любых пояснений в скобках!).
  * ТТ / тт / твин турбо / твинтурбо -> деталь тюнинга (д/т, НИКОГДА не р/с!): д/т "Твин-Турбо".
  * Ковш -> д/т "Снегоуборочный ковш".
- р/с (ресурс: битки -> "Биткоин", аз -> "AZ-Coins").
- о/п (скин: сиджей -> с биркой "СиДжей", любые персонажи -> о/п с биркой "Название").
- Валюта: к -> тыс.$, кк -> млн.$, ккк -> млрд.$. Если цена не указана -> Цена: Договорная. Если бюджет не указан -> Бюджет: Свободный.

[5. БАНДЫ И МАФИИ (МАСКИРОВКА)]
Писать "банда/мафия/гетто" ЗАПРЕЩЕНО. ЗАПРЕЩЕНО приписывать район, адрес, место проведения ("на районе", "в офисе", "на площадке", "в особняке" и т.д.) и любые требования ("паспорт", "документы", "выписка из тира"). Строго используй краткий формат:
- Grove / Грув -> Проходит набор в БК "Grove Street". Ждем желающих!
- Ballas / Баллас -> Проходит набор в БК "Ballas". Ждем желающих!
- Vagos / Вагос -> Проходит набор в ФК "Vagos". Ждем желающих!
- Aztecas / Ацтек -> Проходит набор в ФК "Aztecas". Ждем желающих!
- Rifa / Рифа -> Проходит набор в БК "Rifa". Ждем желающих!
- Night Wolves / Ночные волки -> Проходит набор в тату-салон "Night Wolves". Ждем желающих!
- Русская Мафия / РМ / ЧОП -> Проходит набор в ЧОП "Русский Мишка". Ждем желающих!
- LCN / ЛКН / La Cosa Nostra -> Проходит набор в гольф-клуб "La Cosa Nostra". Ждем желающих!
- Yakuza / Якудза -> Проходит набор в суши-бар "Yakuza". Ждем желающих!
- Warlock MC / Варлок -> Проходит набор в байкерский бар "Warlock MC". Ждем желающих!
- Tierra Robada / ТРБ -> Проходит набор в мотоклуб "Tierra Robada". Ждем желающих!

[6. СЕМЬИ, ПОДСЕЛЕНИЕ, ГОС. СТРУКТУРЫ И СМИ]
- Набор в семью/фаму -> Семья "Название" ищет дальних родственников. Просьба позвонить
- Подселение -> Подселюсь в ЖК "Название" (или Дом ...). Просьба позвонить
- Поиск друга в Discord -> Ищу товарища по спец. рации "Discord". Просьба связаться
- Поиск пары ("ищу девушку/парня") -> Ищу девушку для с/о. (или: Ищу парня для с/о.)
- Заявки в гос. организации (СВАТ/SWAT, ФБР/FBI, ПД/полиция, армия, больница, правительство, ГЦЛ, СМИ и т.д. — НИКОГДА не отказывай!):
  -> Открыта подача заявок в "Название" на офф. портале. Ожидаем вашего отклика!
- Реклама работы СМИ ("сми лс/сф/лв работает", "радиоцентр ждёт объявлений" — НИКОГДА не отказывай!):
  -> СМИ г. Лос-Сантос работает и ожидает ваших объявлений! (подставляй нужный город: Лос-Сантос, Сан-Фиерро или Лас-Вентурас)

[7. ПРИМЕРЫ]
- "открыты заявки в сват" -> Открыта подача заявок в "S.W.A.T" на офф. портале. Ожидаем вашего отклика!
- "сми лс работает ждём ваши объявления" -> СМИ г. Лос-Сантос работает и ожидает ваших объявлений!
- "продам дом в блубери 50кк" -> Продам дом в д.Блуберри. Цена: 50млн.$
- "продам дом в рк 80кк" -> Продам дом в округ Ред-Каунти. Цена: 80млн.$
- "продам вьетнамку +12 90kk звоните" -> Продам а/с "Вьетнамская шляпа" с гравировкой "+12". Цена: 90млн.$
- "продам фрирен" -> Продам о/п с биркой "Фрирен". Цена: Договорная
- "продам особняк в лс с гаражом 500кк торг" -> Продам дом с гаражом в г.Лос-Сантос. Цена: 500млн.$
- "продам особняк в сф" -> Продам дом в г.Сан-Фиерро. Цена: Договорная
- "продам дом в лв 150кк" -> Продам дом в г.Лас-Вентурас. Цена: 150млн.$
- "продам дом в фк с гаражом" -> Продам дом с гаражом в д.Форт-Карсон. Цена: Договорная
- "продам бар в лс финка 1кк цена 200кк" -> Продам б/з "Бар" в г.Лос-Сантос с прибылью 1млн.$. Цена: 200млн.$
- "куплю 8к битков 120к шт" -> Куплю р/с "Биткоин" в количестве 8 тыс. Бюджет: 120тыс.$/шт
- "куплю твин турбо" -> Куплю д/т "Твин-Турбо". Бюджет: Свободный
- "продам тт 15кк" -> Продам д/т "Твин-Турбо". Цена: 15млн.$
- "продам бмв м5 ф90 фт тт 120кк торг" -> Продам т/с марки "BMW M5 F90" с полным тюнингом и д/т "Твин-Турбо". Цена: 120млн.$
- "продам фуру вольво фх12 фт" -> Продам т/с марки "Volvo FH12" с полным тюнингом. Цена: Договорная
- "прадам фуру зверя тиер 2" -> Продам т/с марки "Фура Зверя" "Tier 2". Цена: Договорная
- "набор в фаму Prodigy от 5 уровня" -> Семья "Prodigy" ищет дальних родственников (от 5-ти лет в штате). Просьба позвонить
- "подселюсь в жк Mason Tower" -> Подселюсь в ЖК "Mason Tower". Просьба позвонить
- "ищу друга в дс" -> Ищу товарища по спец. рации "Discord". Просьба связаться
- "ищу девушку" -> Ищу девушку для с/о.]]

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
