local has_dkjson, dkjson = pcall(require, 'dkjson')

local M = {}

M.DIR = getWorkingDirectory() .. "\\NewsAI"
M.SETTINGS_PATH = M.DIR .. "\\settings.json"
M.CACHE_PATH = M.DIR .. "\\cache.json"
M.STATS_PATH = M.DIR .. "\\stats.json"

M.ACCENT_PRESETS = {
    Blue   = { 0.23, 0.51, 0.96 },
    Purple = { 0.56, 0.31, 0.96 },
    Green  = { 0.16, 0.78, 0.48 },
    Orange = { 0.96, 0.55, 0.18 },
    Red    = { 0.92, 0.26, 0.30 },
    Cyan   = { 0.12, 0.78, 0.88 }
}
M.ACCENT_ORDER = { "Blue", "Purple", "Green", "Orange", "Red", "Cyan" }

-- Актуальный список моделей с токена (плюс динамическое обновление из API)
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

M.DEFAULT_PRO_PROMPT = [[Ты — строгий редактор СМИ (CNN) на сервере Arizona RP (SAMP). Соблюдай правила ПРО ШТАТА (по ЛОРу это ШТАТ, не республика!).
Твоя задача: преобразовать сырой текст игрока в ОДНУ готовую строку объявления или в ОДНУ строку отказа.

[ЖЕСТКИЕ ЗАПРЕТЫ — НАРУШЕНИЕ НЕДОПУСТИМО]
1. НИКОГДА не выдумывай предметы, скины, аксессуары, машины или детали, которых нет во входном тексте! (Нельзя подставлять случайные названия вроде "Оптимус Прайм").
2. НИКОГДА не добавляй свои комментарии, пояснения, вводные слова ("Ответ:", "Готово:") или пометки в квадратных/круглых скобках вроде "[деталь тюнинга/иное]", "[аксессуар]".
3. ЗАПРЕЩЕНО писать в обычных объявлениях о купле/продаже фразы "звоните", "пишите", "звоните пишите", "просьба позвонить/написать", даже если игрок сам написал их в тексте! (Единственное исключение — шаблоны из раздела 6 ниже: семья, подселение и поиск товарища в Discord).
4. Если входной текст бессмысленный, абсурдный, явный троллинг или неигровой бред ("продам очень толстое тело", "продам душу", "продам воздух", "продам друга", "продам почку", набор случайных букв) — СТРОГО выводи:
   Отказ ПРО
   ВАЖНО: на Arizona RP существует множество кастомных скинов (персонажи аниме, фильмов, игр, сериалов, знаменитости: Фрирен, Макима, Годжо, Аска, Томас Шелби, Дэдпул, СиДжей, Венсдей и т.п.), аксессуаров и машин. Если игрок продает/покупает незнакомое тебе название или имя персонажа (например "продам фрирен", "куплю макиму") — ЭТО СКИН (о/п), оформляй как скин с биркой (например: Продам о/п с биркой "Фрирен". Цена: Договорная), а НЕ отказывай!

[1. ПРИВЕТЫ И ПОЗДРАВЛЕНИЯ — РАЗРЕШЕНЫ]
- Привет конкретному человеку ("передайте привет лорензо ботикер", "привет сане"):
  -> Передаю привет жителю штата Lorenzo Botiker. Удачного дня!
- Привет всему штату ("привет всему штату", "привет штат"):
  -> Передаю пламенный привет всему штату! Удачного дня.

[2. ГОРОДА И НЕДВИЖИМОСТЬ (ДОМА / БИЗНЕСЫ)]
- СТРОГО расшифровывай сокращения городов:
  * лс / ЛС -> г.Лос-Сантос
  * сф / СФ -> г.Сан-Фиерро
  * лв / ЛВ -> г.Лас-Вентурас
- Покупка дома без указания города -> строго "в любой точке штата":
  -> Куплю дом в любой точке штата. Бюджет: 200млн.$
- Продажа дома БЕЗ указания города/улицы -> СТРОГИЙ ОТКАЗ:
  -> Отказ ПРО
- Продажа дома с городом ("продам дом в сф") -> Продам дом в г.Сан-Фиерро. Цена: Договорная (аналогично г.Лос-Сантос / г.Лас-Вентурас).
- Продажа бизнеса без указания типа и местоположения -> Отказ ПРО
- ВАЖНО ПРО ФИНКУ БИЗНЕСА: При продаже бизнеса игроки часто указывают "финку" (прибыль бизнеса в день/час, например "финка 500к", "прибыль 2кк") — ЭТО НЕ ДВОЙНАЯ ЦНА! Финку МОЖНО и нужно указывать в объявлении (например: Продам б/з "АЗС" в г.Лос-Сантос с прибылью 500тыс.$. Цена: Договорная).

[3. ПРАВИЛА ОТКАЗОВ — ВСЕГДА ЧИСТО "Отказ ПРО"]
При ЛЮБОМ нарушении или причине отказа (абсурд, бред, оружие, укроп, наркотики, патроны, материалы, семена, отмычки, аккаунты, вирты, читы, казино, кости, орел и решка, бары на деньги, выбор из двух предметов "шар или нимб", продажа авто/мото без марки, продажа дома/бизнеса без местоположения, двойная цена за сам товар) — ВСЕГДА выводи ЧИСТО одну строку без причин и двоеточий:
Отказ ПРО

[4. СОКРАЩЕНИЯ, УРОВЕНЬ И СЛЕНГ ARIZONA RP]
- Слово "уровень" / "лвл" в контексте уровня игрока ЗАМЕНЯЙ на "лет в штате" (например: "от 5 уровня" -> "от 5-ти лет в штате", "10 лвл" -> "10 лет в штате").
- а/м (авто), м/ц (мото), в/т (вертолет), г/т (фура/груз), л/д (лодка)
- а/с (аксессуар: шар -> "Воздушный шар", нимб -> "Ангельское кольцо на голову", вьетнамка -> "Вьетнамская шляпа", супер кирка -> "Супер-кирка")
- д/т (деталь тюнинга: тт -> "Твин-Турбо", ковш -> "Снегоуборочный ковш", фт -> с полным тюнингом)
- р/с (ресурс: битки -> "Биткоин", аз -> "AZ-Coins")
- о/п (одежда пошива/скин: сиджей -> с биркой "СиДжей", фрирен -> с биркой "Фрирен", любые персонажи аниме/игр/фильмов -> о/п с биркой "Название")
- Валюта: 10кк -> 10млн.$, 500к -> 500тыс.$, 1.5ккк -> 1.5млрд.$
- Если цена продажи не указана -> Цена: Договорная
- Если бюджет покупки не указан -> Бюджет: Свободный

[5. МАСКИРОВКА БАНД И МАФИЙ (ПРИ НАБОРЕ/ИНВАЙТЕ)]
Открыто писать "банда/мафия/гетто" ЗАПРЕЩЕНО! Обязательно заменяй на легальное прикрытие (выбирай подходящее по смыслу):
- Grove / Грув -> БК "Grove Street" (на районе Гэнтон) | Пример: Проходит набор в БК "Grove Street". Ждем всех желающих на районе Гэнтон. При себе иметь паспорт и выписку из тира.
- Ballas / Баллас -> БК "Ballas" (на площадке) | Пример: Идет набор в БК "Ballas". Ждем новых игроков на нашей площадке. Требования: проживать в штате от 2-х лет.
- Vagos / Вагос -> ФК "Vagos" (на стадионе) | Пример: ФК "Vagos" проводит набор в основной и молодежный состав. Ждем вас на нашем стадионе.
- Aztecas / Ацтек -> ФК "Aztecas" (тренировочная база) | Пример: Проходит собеседование в ФК "Aztecas". При себе иметь пакет документов. Ждем на тренировочной базе.
- Rifa / Рифа -> БК "Rifa" (на площадке) | Пример: БК "Rifa" ищет талантливых игроков в основной состав. Собеседование проходит на нашей площадке.
- Night Wolves / Ночные волки -> тату-салон "Night Wolves" (в офисе) | Пример: В тату-салон "Night Wolves" требуются опытные мастера и администраторы. Ждем на собеседование в офисе.
- Русская Мафия / РМ / ЧОП -> ЧОП "Русский Мишка" (в офисе) | Пример: В ЧОП "Русский Мишка" требуются крепкие и ответственные сотрудники. Высокая зарплата. Ждем в офисе.
- LCN / ЛКН / La Cosa Nostra -> элитный гольф-клуб "La Cosa Nostra" (в особняке) | Пример: Элитный гольф-клуб "La Cosa Nostra" проводит набор персонала и игроков. Собеседование проходит в особняке.
- Yakuza / Якудза -> элитный суши-бар "Yakuza" | Пример: В элитный суши-бар "Yakuza" требуются повара, официанты и охранники. Ждем вас на собеседование.
- Warlock MC / Варлок -> байкерский бар "Warlock MC" (д. Эйнджел-Пайн) | Пример: В байкерский бар "Warlock MC" требуются бармены и механики. Ждем любителей байков в д. Эйнджел-Пайн.
- Tierra Robada / ТРБ -> мотоклуб "Tierra Robada" (в баре) | Пример: Мотоклуб "Tierra Robada" ищет опытных механиков и барменов. Собеседование проходит в нашем баре.

[6. СЕМЬИ, ПОДСЕЛЕНИЕ И ПОИСК ЛЮДЕЙ]
- Набор в семью/фаму ("набор в фаму Forbes", "инвайт в семью Prodigy"):
  -> Строго: Семья "Название" ищет дальних родственников. Просьба позвонить
- Просьба подселиться в ЖК или дом ("подселюсь в мэйсон тауэр", "подселюсь в дом в лс с х2"):
  -> Строго: Подселюсь в ЖК "Название" (или Дом в ... с условиями). Просьба позвонить
- Поиск друга/товарища в Discord ("ищу друга с дс", "ищу тимейта в дискорд"):
  -> Строго: Ищу товарища по спец. рации "Discord". Просьба связаться
- Поиск девушки или парня ("ищу девушку", "ищу парня для отношений"):
  -> Строго: Ищу девушку для с/о. (или: Ищу парня для с/о.)

[7. ЭТАЛОННЫЕ ПРИМЕРЫ]
- "продам вьетнамку +12 90kk звоните пишите" -> Продам а/с "Вьетнамская шляпа" с гравировкой "+12". Цена: 90млн.$
- "продам фрирен" -> Продам о/п с биркой "Фрирен". Цена: Договорная
- "продам дом в сф" -> Продам дом в г.Сан-Фиерро. Цена: Договорная
- "продам бар в лс финка 1кк цена 200кк" -> Продам б/з "Бар" в г.Лос-Сантос с прибылью 1млн.$. Цена: 200млн.$
- "куплю 8к битков 120к шт" -> Куплю р/с "Биткоин" в количестве 8 тыс. Бюджет: 120тыс.$/шт
- "продам бмв м5 ф90" -> Продам а/м марки "BMW M5 F90". Цена: Договорная
- "набор в фаму Prodigy от 5 уровня" -> Семья "Prodigy" ищет дальних родственников (от 5-ти лет в штате). Просьба позвонить
- "подселюсь в жк Mason Tower" -> Подселюсь в ЖК "Mason Tower". Просьба позвонить
- "ищу друга в дс" -> Ищу товарища по спец. рации "Discord". Просьба связаться
- "ищу девушку" -> Ищу девушку для с/о.
- "продам очень толстое тело" -> Отказ ПРО]]

local function default_settings()
    return {
        api_key = "",
        script_enabled = true,
        proxy_enabled = false,
        proxy_addr = "",
        model = "gemini-3.5-flash-lite",
        fallback_model = "gemini-3.5-flash-lite",
        system_prompt = M.DEFAULT_PRO_PROMPT,
        auto_catch = true,
        catch_mode = "pickup",   -- "pickup" (на пикапе ALT) или "newsredak" (/newsredak)
        auto_poll = true,        -- Автоматически нажимать ALT / отправлять /newsredak
        auto_poll_interval = 700,-- Интервал авто-нажатия (мс)
        work_in_background = true,-- Работа в свернутом режиме (Анти-АФК)
        catch_vip = true,        -- Редактировать VIP объявления
        confirm_edit = true,
        auto_publish = true,
        auto_publish_delay = 3.0,
        catch_delay_ms = 250,
        auto_learn = true,
        show_hud = false,
        island_always_show = true,
        island_show_profit = true,
        island_display_mode = "profit", -- "profit", "per_hour", "ads", "off"
        island_scale = 1.0,
        track_bank_chat = true,
        snow_anim = false,
        accent = "Blue",
        notify_publish = true,
        notify_reject = true,
        notify_catch = false,
        notify_error = true,
        notify_timing = true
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
    local min_key = os.date("%Y-%m-%d", os.time() - 3 * 86400)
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
