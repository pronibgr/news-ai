local ffi = require('ffi')
local has_dkjson, dkjson = pcall(require, 'dkjson')
local imgui = require('mimgui')
local encoding = require('encoding')
encoding.default = 'CP1251'
local u8 = function(s) return s end
local cp1251 = function(s)
    local ok, res = pcall(function() return encoding.UTF8:decode(s or "") end)
    return ok and res or tostring(s or "")
end

local ui = require('NewsAI.ui')
local http = require('NewsAI.async_http')

local M = {}

local CATALOG_URL = "https://raw.githubusercontent.com/pronibgr/news-ai/main/plugins.json"

local DEFAULT_CATALOG = {
    {
        id = "telegram_control",
        name = "Telegram Control",
        version = "1.0.0",
        author = "NewsAI",
        description = "Полный удаленный контроль бота через Telegram: уведомления об объявлениях, админах, проверках и вылетах, статистика по дням, скриншоты F8, смена ИИ и закрытие игры.",
        icon_kind = "telegram",
        icon_url = "",
        download_url = "https://raw.githubusercontent.com/pronibgr/news-ai/main/NewsAI/plugins/telegram_control.lua"
    }
}

M.catalog = {}
M.installed = {}
M.order = {}
M.opened_id = nil
M.catalog_loading = false
M.catalog_loaded = false
M.catalog_error = nil
M.downloading = {}
M.updates = {}
M.confirm_delete = {}
M.icons = {}

local core_bridge = nil
local dirs_ready = false
M.SCAN_DIRS = {}
M.WRITABLE_DIR = nil
M.DATA_DIR = nil
M.ICON_DIR = nil

local function ensure_dir(path)
    if not path or path == "" then return false end
    if not doesDirectoryExist(path) then
        pcall(createDirectory, path)
    end
    return doesDirectoryExist(path)
end

local function is_dir_writable(dir)
    if not ensure_dir(dir) then return false end
    local probe = dir .. "\\._newsai_write_test"
    local f = io.open(probe, "wb")
    if not f then return false end
    local ok = pcall(function()
        f:write("1")
        f:close()
    end)
    pcall(os.remove, probe)
    return ok
end

local function init_dirs()
    if dirs_ready then return end
    dirs_ready = true

    local primary_news = getWorkingDirectory() .. "\\NewsAI"
    local primary_plg = primary_news .. "\\plugins"

    local user_profile = os.getenv("USERPROFILE") or ""
    local docs_plg = (user_profile ~= "")
        and (user_profile .. "\\Documents\\GTA San Andreas User Files\\NewsAI_plugins")
        or nil

    local local_app = os.getenv("LOCALAPPDATA") or os.getenv("APPDATA") or ""
    local app_plg = (local_app ~= "") and (local_app .. "\\NewsAI_plugins") or nil

    local candidates = {}
    if primary_plg then table.insert(candidates, primary_plg) end
    if docs_plg then table.insert(candidates, docs_plg) end
    if app_plg then table.insert(candidates, app_plg) end

    for _, d in ipairs(candidates) do
        if is_dir_writable(d) then
            M.WRITABLE_DIR = d
            break
        end
    end

    if not M.WRITABLE_DIR then
        M.WRITABLE_DIR = docs_plg or primary_plg
        ensure_dir(M.WRITABLE_DIR)
    end

    M.DATA_DIR = M.WRITABLE_DIR .. "\\_data"
    M.ICON_DIR = M.WRITABLE_DIR .. "\\_icons"
    ensure_dir(M.DATA_DIR)
    ensure_dir(M.ICON_DIR)

    local seen = {}
    M.SCAN_DIRS = {}
    for _, d in ipairs(candidates) do
        local key = d:lower()
        if not seen[key] and doesDirectoryExist(d) then
            seen[key] = true
            table.insert(M.SCAN_DIRS, d)
        end
    end
end

local function read_all_bytes(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local d = f:read("*a")
    f:close()
    return d
end

local function write_all_bytes(path, data)
    local f = io.open(path, "wb")
    if not f then return false end
    f:write(data)
    f:close()
    return true
end

local function compute_checksum(raw)
    if type(raw) ~= "string" then return nil end
    local norm = raw:gsub("\r\n", "\n"):gsub("\r", "\n")
    local has_bit, bitlib = pcall(require, "bit")
    if has_bit and bitlib then
        local crc = 0xFFFFFFFF
        for i = 1, #norm do
            crc = bitlib.bxor(crc, norm:byte(i))
            for _ = 1, 8 do
                local mask = -bitlib.band(crc, 1)
                crc = bitlib.bxor(bitlib.rshift(crc, 1), bitlib.band(0xEDB88320, mask))
            end
        end
        crc = bitlib.bnot(crc)
        return bitlib.tohex(crc, 8) .. ":" .. tostring(#norm)
    end
    return tostring(#norm)
end

local function read_json_file(path)
    if not (has_dkjson and dkjson and dkjson.decode) then return nil end
    local raw = read_all_bytes(path)
    if not raw or raw == "" then return nil end
    local ok, parsed = pcall(dkjson.decode, raw)
    if ok and type(parsed) == "table" then return parsed end
    return nil
end

local function write_json_file(path, tbl, pretty)
    if not (has_dkjson and dkjson and dkjson.encode) then return false end
    init_dirs()
    ensure_dir(M.DATA_DIR)
    return write_all_bytes(path, dkjson.encode(tbl, { indent = pretty and true or false }))
end

local function create_texture_from_bytes(bytes)
    if not bytes or #bytes < 8 then return nil end
    local ok, tex = pcall(function()
        local buf = ffi.new("uint8_t[?]", #bytes, bytes)
        return imgui.CreateTextureFromFileInMemory(buf, #bytes)
    end)
    if ok and tex then return tex end
    return nil
end

local function get_icon_texture(plugin_id, icon_url)
    if not icon_url or icon_url == "" then return nil end
    init_dirs()
    local rec = M.icons[plugin_id]
    if rec then
        if rec.url == icon_url then
            if not rec.tex and rec.pending_bytes then
                rec.tex = create_texture_from_bytes(rec.pending_bytes)
                rec.pending_bytes = nil
            end
            return rec.tex
        end
        if rec.tex and imgui.ReleaseTexture then
            pcall(imgui.ReleaseTexture, rec.tex)
        end
        M.icons[plugin_id] = nil
    end

    local safe_id = plugin_id:gsub("[^%w_%-]", "_")
    local cache_path = M.ICON_DIR .. "\\" .. safe_id .. ".img"
    local cached_bytes = read_all_bytes(cache_path)
    if cached_bytes and #cached_bytes > 16 then
        local tex = create_texture_from_bytes(cached_bytes)
        if tex then
            M.icons[plugin_id] = { url = icon_url, tex = tex, loading = false }
            return tex
        end
    end

    M.icons[plugin_id] = { url = icon_url, tex = nil, loading = true }
    http.request("GET", icon_url, nil, function(ok, code, _, raw)
        local entry = M.icons[plugin_id]
        if not entry or entry.url ~= icon_url then return end
        entry.loading = false
        if ok and code >= 200 and code < 300 and type(raw) == "string" and #raw > 16 then
            write_all_bytes(cache_path, raw)
            entry.pending_bytes = raw
        end
    end, nil, { raw_binary = true, follow_redirects = true, timeout = 15 })
    return nil
end

local function build_plugin_context(plugin_id)
    init_dirs()
    local safe_id = plugin_id:gsub("[^%w_%-]", "_")
    local data_path = M.DATA_DIR .. "\\" .. safe_id .. ".json"

    local ctx = {
        id = plugin_id,
        ui = ui,
        imgui = imgui,
        ffi = ffi,
        u8 = u8,
        cp1251 = cp1251,
        http = http
    }

    function ctx.json_encode(tbl, pretty)
        if not (has_dkjson and dkjson and dkjson.encode) then return nil end
        return dkjson.encode(tbl, { indent = pretty and true or false })
    end

    function ctx.json_decode(raw)
        if not (has_dkjson and dkjson and dkjson.decode) or type(raw) ~= "string" then return nil end
        local ok, parsed = pcall(dkjson.decode, raw)
        if ok then return parsed end
        return nil
    end

    function ctx.load_config(defaults)
        local out = {}
        if type(defaults) == "table" then
            for k, v in pairs(defaults) do
                if type(v) == "table" then
                    local sub = {}
                    for sk, sv in pairs(v) do sub[sk] = sv end
                    out[k] = sub
                else
                    out[k] = v
                end
            end
        end
        local saved = read_json_file(data_path)
        if type(saved) == "table" then
            for k, v in pairs(saved) do
                if type(v) == "table" and type(out[k]) == "table" then
                    for sk, sv in pairs(v) do out[k][sk] = sv end
                else
                    out[k] = v
                end
            end
        end
        return out
    end

    function ctx.save_config(tbl)
        return write_json_file(data_path, tbl, true)
    end

    function ctx.toast(title, msg, opts)
        ui.push_toast(u8(tostring(title or "NewsAI")), u8(tostring(msg or "")), opts)
    end

    function ctx.chat_log(color, fmt, ...)
        if core_bridge and core_bridge.chat_log then
            core_bridge.chat_log(color, fmt, ...)
        end
    end

    function ctx.get_stats()
        if core_bridge and core_bridge.get_stats then
            return core_bridge.get_stats()
        end
        return {}
    end

    function ctx.get_bot_state()
        if core_bridge and core_bridge.get_bot_state then
            return core_bridge.get_bot_state()
        end
        return {}
    end

    function ctx.set_bot_state(patch)
        if core_bridge and core_bridge.set_bot_state then
            return core_bridge.set_bot_state(patch)
        end
        return false
    end

    function ctx.take_screenshot(cb)
        if core_bridge and core_bridge.take_screenshot then
            core_bridge.take_screenshot(cb)
        elseif cb then
            cb(false, "screenshot_unavailable")
        end
    end

    function ctx.quit_game()
        if core_bridge and core_bridge.quit_game then
            core_bridge.quit_game()
        end
    end

    function ctx.is_mobile()
        return _G.MONET_VERSION ~= nil
    end

    return ctx
end

local function unload_plugin_record(id)
    local rec = M.installed[id]
    if not rec then return end
    if rec.mod and type(rec.mod.on_unload) == "function" then
        pcall(rec.mod.on_unload)
    end
    M.installed[id] = nil
end

local function rebuild_order()
    local list = {}
    for id, rec in pairs(M.installed) do
        table.insert(list, { id = id, name = (rec.mod and rec.mod.name) or id })
    end
    table.sort(list, function(a, b) return a.name < b.name end)
    M.order = {}
    for _, it in ipairs(list) do
        table.insert(M.order, it.id)
    end
end

local function load_plugin_file(path, fallback_id)
    local fn, lerr = loadfile(path)
    if not fn then
        return false, "syntax: " .. tostring(lerr)
    end
    local ok, mod = pcall(fn)
    if not ok or type(mod) ~= "table" then
        return false, "runtime: " .. tostring(mod)
    end
    local id = tostring(mod.id or fallback_id or ""):gsub("[^%w_%-]", "_")
    if id == "" then
        return false, "missing_plugin_id"
    end

    unload_plugin_record(id)

    local ctx = build_plugin_context(id)
    local ok_init, init_err = true, nil
    if type(mod.on_load) == "function" then
        ok_init, init_err = pcall(mod.on_load, ctx)
    end

    M.installed[id] = {
        id = id,
        path = path,
        mod = mod,
        ctx = ctx,
        error = (not ok_init) and tostring(init_err) or nil
    }
    rebuild_order()

    if mod.icon_url and mod.icon_url ~= "" then
        get_icon_texture(id, mod.icon_url)
    end
    return ok_init, init_err
end

function M.scan_and_load()
    init_dirs()
    local found_files = {}

    for _, dir in ipairs(M.SCAN_DIRS) do
        if doesDirectoryExist(dir) and type(findFirstFile) == "function" then
            local handle, fname = findFirstFile(dir .. "\\*.lua")
            while handle and fname do
                if not fname:find("^_") and fname ~= "." and fname ~= ".." then
                    local base_id = fname:gsub("%.lua$", "")
                    found_files[base_id] = dir .. "\\" .. fname
                end
                fname = findNextFile(handle)
            end
            if handle and type(findClose) == "function" then
                pcall(findClose, handle)
            end
        end
    end

    for base_id, fpath in pairs(found_files) do
        load_plugin_file(fpath, base_id)
    end
end

function M.init(bridge)
    core_bridge = bridge
    init_dirs()
    M.catalog = {}
    for _, item in ipairs(DEFAULT_CATALOG) do
        table.insert(M.catalog, item)
    end
    M.scan_and_load()
    M.fetch_catalog(true)
end

function M.check_updates(notify_toast)
    M.updates = {}
    local names = {}
    for _, item in ipairs(M.catalog) do
        if type(item) == "table" and item.id and M.installed[item.id] then
            local rec = M.installed[item.id]
            local need = false
            if type(item.checksum) == "string" and item.checksum ~= "" and rec.path then
                local raw = read_all_bytes(rec.path)
                local local_sum = raw and compute_checksum(raw) or nil
                if local_sum and local_sum ~= item.checksum then
                    need = true
                end
            elseif type(item.version) == "string" and rec.mod and rec.mod.version and item.version ~= rec.mod.version then
                need = true
            end
            if need then
                M.updates[item.id] = true
                table.insert(names, tostring(item.name or item.id))
            end
        end
    end
    if notify_toast and #names > 0 then
        ui.push_toast(u8"Обновление плагинов", u8("Доступно обновление: " .. table.concat(names, ", ") .. ". Откройте вкладку Plugins."), {
            kind = "info",
            duration = 6.0
        })
    end
end

function M.fetch_catalog(silent)
    if M.catalog_loading then return end
    M.catalog_loading = true
    M.catalog_error = nil

    local req_url = CATALOG_URL .. "?t=" .. tostring(os.time())
    http.request("GET", req_url, nil, function(ok, code, data, raw_err)
        M.catalog_loading = false
        if ok and code >= 200 and code < 300 and type(data) == "table" and type(data.plugins) == "table" then
            M.catalog = data.plugins
            M.catalog_loaded = true
            for _, item in ipairs(M.catalog) do
                if type(item) == "table" and item.id and item.icon_url and item.icon_url ~= "" then
                    get_icon_texture(item.id, item.icon_url)
                end
            end
            M.check_updates(silent == true)
            if not silent then
                ui.push_toast(u8"Плагины", u8("Список плагинов обновлён."), { kind = "success", duration = 3.0 })
            end
        else
            M.catalog_error = "HTTP " .. tostring(code)
            if #M.catalog == 0 then
                for _, item in ipairs(DEFAULT_CATALOG) do
                    table.insert(M.catalog, item)
                end
            end
            if not silent then
                ui.push_toast(u8"Плагины", u8("Не удалось обновить каталог: " .. tostring(raw_err or code)), { kind = "warn", duration = 4.0 })
            end
        end
    end, nil, { follow_redirects = true, timeout = 12 })
end

function M.install_from_catalog(item, is_update)
    if not item or not item.id or not item.download_url or M.downloading[item.id] then return end
    init_dirs()
    M.downloading[item.id] = true

    local dl_url = tostring(item.download_url)
    local sep = dl_url:find("?", 1, true) and "&" or "?"
    dl_url = dl_url .. sep .. "t=" .. tostring(os.time())
    http.request("GET", dl_url, nil, function(ok, code, _, raw)
        M.downloading[item.id] = nil
        if not ok or code < 200 or code >= 300 or type(raw) ~= "string" or #raw < 20 then
            ui.push_toast(u8(is_update and "Ошибка обновления" or "Ошибка установки"), u8((item.name or item.id) .. " (код " .. tostring(code) .. ")"), { kind = "error", duration = 4.5 })
            return
        end

        local safe_id = tostring(item.id):gsub("[^%w_%-]", "_")
        local target_path = M.WRITABLE_DIR .. "\\" .. safe_id .. ".lua"
        if not write_all_bytes(target_path, raw) then
            ui.push_toast(u8"Ошибка записи", u8("Нет прав на запись в " .. tostring(M.WRITABLE_DIR)), { kind = "error", duration = 5.0 })
            return
        end

        local ok_l, err_l = load_plugin_file(target_path, safe_id)
        if ok_l then
            M.updates[item.id] = nil
            local ttl = is_update and "Плагин обновлён" or "Плагин установлен"
            local sub = is_update and ((item.name or item.id) .. " обновлён и перезагружен!") or ((item.name or item.id) .. " готов к работе!")
            ui.push_toast(u8(ttl), u8(sub), { kind = "success", duration = 4.0 })
        else
            ui.push_toast(u8"Ошибка запуска плагина", u8(tostring(err_l)), { kind = "error", duration = 5.0 })
        end
    end, nil, { raw_binary = true, follow_redirects = true, timeout = 18 })
end

function M.reload_plugin(id)
    local rec = M.installed[id]
    if not rec or not rec.path then return end
    local ok_l, err_l = load_plugin_file(rec.path, id)
    if ok_l then
        ui.push_toast(u8"Плагин перезагружен", u8((rec.mod and rec.mod.name) or id), { kind = "success", duration = 3.0 })
    else
        ui.push_toast(u8"Ошибка перезагрузки", u8(tostring(err_l)), { kind = "error", duration = 4.5 })
    end
end

function M.delete_plugin(id)
    local rec = M.installed[id]
    if not rec then return end
    local pname = (rec.mod and rec.mod.name) or id
    local ppath = rec.path
    if M.opened_id == id then
        M.opened_id = nil
    end
    unload_plugin_record(id)
    if ppath then
        pcall(os.remove, ppath)
    end
    for _, dir in ipairs(M.SCAN_DIRS) do
        local alt = dir .. "\\" .. id .. ".lua"
        if doesFileExist(alt) then
            pcall(os.remove, alt)
        end
    end
    M.confirm_delete[id] = nil
    rebuild_order()
    ui.push_toast(u8"Плагин удалён", u8(pname), { kind = "info", duration = 3.5 })
end

function M.tick()
    for _, id in ipairs(M.order) do
        local rec = M.installed[id]
        if rec and rec.mod and type(rec.mod.on_tick) == "function" then
            pcall(rec.mod.on_tick)
        end
    end
end

function M.emit(event_name, payload)
    for _, id in ipairs(M.order) do
        local rec = M.installed[id]
        if rec and rec.mod and type(rec.mod.on_event) == "function" then
            pcall(rec.mod.on_event, event_name, payload)
        end
    end
end

function M.shutdown(quit_game)
    M.emit("script_terminate", { unexpected = not quit_game, quit_game = quit_game })
    for _, id in ipairs(M.order) do
        local rec = M.installed[id]
        if rec and rec.mod and type(rec.mod.on_unload) == "function" then
            pcall(rec.mod.on_unload)
        end
    end
    for _, ic in pairs(M.icons) do
        if ic.tex and imgui.ReleaseTexture then
            pcall(imgui.ReleaseTexture, ic.tex)
        end
    end
    M.icons = {}
end

local function build_store_entries()
    local items = {}
    local seen = {}

    for _, cat in ipairs(M.catalog) do
        if type(cat) == "table" and cat.id then
            seen[cat.id] = true
            local rec = M.installed[cat.id]
            table.insert(items, {
                id = cat.id,
                name = (rec and rec.mod and rec.mod.name) or cat.name or cat.id,
                version = (rec and rec.mod and rec.mod.version) or cat.version or "1.0",
                author = (rec and rec.mod and rec.mod.author) or cat.author or "",
                description = (rec and rec.mod and rec.mod.description) or cat.description or "",
                icon_kind = (rec and rec.mod and rec.mod.icon_kind) or cat.icon_kind or "plugins",
                icon_url = (rec and rec.mod and rec.mod.icon_url) or cat.icon_url or "",
                installed = (rec ~= nil),
                cat = cat,
                rec = rec
            })
        end
    end

    for _, id in ipairs(M.order) do
        if not seen[id] then
            local rec = M.installed[id]
            local mod = rec.mod or {}
            table.insert(items, {
                id = id,
                name = mod.name or id,
                version = mod.version or "1.0",
                author = mod.author or "Local",
                description = mod.description or "Локальный плагин",
                icon_kind = mod.icon_kind or "plugins",
                icon_url = mod.icon_url or "",
                installed = true,
                cat = nil,
                rec = rec
            })
        end
    end

    return items
end

local function render_plugin_card(entry, card_w, ar, ag, ab)
    local ap = ui.get_apple()
    local dl = imgui.GetWindowDrawList()
    local lh = imgui.GetTextLineHeight()
    local desc_u8 = u8(entry.description or "")
    local text_wrap_w = math.max(180.0, card_w - 94.0)
    local ts_d = imgui.CalcTextSize(desc_u8)
    local d_lines = math.max(1, math.min(4, math.ceil((ts_d.x + 10.0) / text_wrap_w)))
    local card_h = math.max(114.0, 74.0 + d_lines * (lh + 2.0))

    local no_sb = imgui.WindowFlags.NoScrollbar + imgui.WindowFlags.NoScrollWithMouse
    imgui.PushStyleVarVec2(imgui.StyleVar.WindowPadding, imgui.ImVec2(14, 12))
    imgui.BeginChild("##PlgCard_" .. entry.id, imgui.ImVec2(-1, card_h), true, no_sb)
    local cw = imgui.GetContentRegionAvail().x
    local p_top = imgui.GetCursorScreenPos()
    local cdl = imgui.GetWindowDrawList()

    local icon_sz = 46.0
    local ic_p1 = imgui.ImVec2(p_top.x, p_top.y)
    local ic_p2 = imgui.ImVec2(p_top.x + icon_sz, p_top.y + icon_sz)
    local tex = get_icon_texture(entry.id, entry.icon_url)
    local icon_opts = { tex = tex }
    if entry.is_add_card then
        icon_opts.bg = { ar, ag, ab, 0.14 }
        icon_opts.border = { ar, ag, ab, 0.35 }
    end
    ui.draw_plugin_icon(cdl, ic_p1, ic_p2, entry.icon_kind, icon_opts)

    imgui.SetCursorScreenPos(imgui.ImVec2(p_top.x + icon_sz + 14.0, p_top.y))
    imgui.BeginGroup()
    imgui.TextUnformatted(u8(entry.name))
    if not entry.is_add_card then
        imgui.SameLine()
        local meta = "v" .. tostring(entry.version or "1.0")
        if entry.author and entry.author ~= "" then
            meta = meta .. " · " .. tostring(entry.author)
        end
        imgui.TextDisabled("%s", u8(meta))
        if M.updates[entry.id] then
            imgui.SameLine()
            imgui.TextColored(imgui.ImVec4(0.24, 0.90, 0.52, 1.0), u8"· Доступно обновление")
        end
    end
    imgui.PushTextWrapPos(math.max(180.0, cw - 4.0))
    imgui.TextDisabled("%s", desc_u8)
    imgui.PopTextWrapPos()
    imgui.EndGroup()

    local btn_h = 30.0
    local bot_y = p_top.y + (card_h - 24.0) - btn_h
    imgui.SetCursorScreenPos(imgui.ImVec2(p_top.x, math.max(imgui.GetCursorScreenPos().y + 4.0, bot_y)))

    if entry.is_add_card then
        if ui.button("plg_add_custom", imgui.ImVec2(cw, btn_h), u8"Установить", {
            bg = { ar, ag, ab, 0.85 },
            bg_hover = { math.min(1, ar + 0.08), math.min(1, ag + 0.08), math.min(1, ab + 0.08), 1.0 }
        }) then
            ui.push_toast(u8"Добавить плагин", u8"Добавление пользовательских плагинов сейчас в разработке.", {
                kind = "info",
                duration = 4.5
            })
        end
    elseif entry.installed then
        local sq = btn_h
        local gap = 8.0
        local has_upd = (M.updates[entry.id] == true) and (entry.cat ~= nil)
        local is_dl = (M.downloading[entry.id] == true)

        if has_upd then
            local rem_w = math.max(120.0, cw - (sq * 2.0 + gap * 3.0))
            local upd_w = math.floor(rem_w * 0.62)
            local open_w = math.max(70.0, rem_w - upd_w)
            local upd_lbl = is_dl and u8"Обновление..." or u8"Обновить и перезагрузить"
            if ui.button("plg_upd_" .. entry.id, imgui.ImVec2(upd_w, btn_h), upd_lbl, {
                bg = { 0.14, 0.52, 0.30, 0.92 },
                bg_hover = { 0.18, 0.68, 0.38, 1.0 }
            }) then
                if not is_dl then
                    M.install_from_catalog(entry.cat, true)
                end
            end
            imgui.SameLine(0, gap)
            if ui.button("plg_open_" .. entry.id, imgui.ImVec2(open_w, btn_h), u8"Открыть") then
                M.opened_id = entry.id
            end
        else
            local open_w = math.max(100.0, cw - (sq * 2.0 + gap * 2.0))
            if entry.rec and entry.rec.error then
                if ui.button("plg_err_" .. entry.id, imgui.ImVec2(open_w, btn_h), u8"Открыть (ошибка загрузки)", {
                    bg = { 0.34, 0.16, 0.18, 0.92 },
                    bg_hover = { 0.82, 0.25, 0.28, 1.0 }
                }) then
                    M.opened_id = entry.id
                end
            else
                if ui.button("plg_open_" .. entry.id, imgui.ImVec2(open_w, btn_h), u8"Открыть", {
                    bg = { ar, ag, ab, 0.90 },
                    bg_hover = { math.min(1, ar + 0.08), math.min(1, ag + 0.08), math.min(1, ab + 0.08), 1.0 }
                }) then
                    M.opened_id = entry.id
                end
            end
        end

        imgui.SameLine(0, gap)
        if ui.icon_refresh_btn("plg_rel_" .. entry.id, sq, { tooltip = u8"Перезагрузить плагин" }) then
            M.reload_plugin(entry.id)
        end

        imgui.SameLine(0, gap)
        local now = os.clock()
        local armed = (M.confirm_delete[entry.id] or 0) > now
        if ui.icon_trash_btn("plg_del_" .. entry.id, sq, {
            confirm = armed,
            tooltip = armed and u8"Нажмите еще раз для удаления" or u8"Удалить плагин"
        }) then
            if armed then
                M.delete_plugin(entry.id)
            else
                M.confirm_delete[entry.id] = now + 4.0
            end
        end
    else
        local is_dl = M.downloading[entry.id] == true
        local lbl = is_dl and u8"Загрузка..." or u8"Установить"
        if ui.button("plg_inst_" .. entry.id, imgui.ImVec2(cw, btn_h), lbl, {
            bg = is_dl and { 0.18, 0.20, 0.26, 0.90 } or { ar, ag, ab, 0.88 },
            bg_hover = is_dl and { 0.22, 0.24, 0.30, 0.95 } or { math.min(1, ar + 0.08), math.min(1, ag + 0.08), math.min(1, ab + 0.08), 1.0 }
        }) then
            if not is_dl and entry.cat then
                M.install_from_catalog(entry.cat)
            end
        end
    end

    imgui.EndChild()
    imgui.PopStyleVar()
    imgui.Spacing()
end

function M.render(ar, ag, ab)
    init_dirs()

    if M.opened_id and M.installed[M.opened_id] then
        local rec = M.installed[M.opened_id]
        local mod = rec.mod or {}
        local no_sb = imgui.WindowFlags.NoScrollbar + imgui.WindowFlags.NoScrollWithMouse

        imgui.PushStyleVarVec2(imgui.StyleVar.WindowPadding, imgui.ImVec2(12, 8))
        imgui.BeginChild("##PluginHeaderBar", imgui.ImVec2(-1, 46), true, no_sb)
        local hw = imgui.GetContentRegionAvail().x
        local start_x = imgui.GetCursorPosX()
        local start_y = imgui.GetCursorPosY()
        local row_h = 30.0
        local lh = imgui.GetTextLineHeight()

        if ui.back_button("plg_back_btn", 98, row_h, u8"Назад") then
            M.opened_id = nil
            imgui.EndChild()
            imgui.PopStyleVar()
            return
        end

        imgui.SameLine(0, 12)
        local p_ic = imgui.GetCursorScreenPos()
        local hdl = imgui.GetWindowDrawList()
        local tex = get_icon_texture(rec.id, mod.icon_url)
        ui.draw_plugin_icon(hdl, p_ic, imgui.ImVec2(p_ic.x + row_h, p_ic.y + row_h), mod.icon_kind or "plugins", { tex = tex })
        imgui.Dummy(imgui.ImVec2(row_h, row_h))

        imgui.SameLine(0, 10)
        imgui.SetCursorPosY(start_y + (row_h - lh) * 0.5)
        imgui.TextUnformatted(u8(mod.name or rec.id))
        if mod.version then
            imgui.SameLine(0, 8)
            imgui.SetCursorPosY(start_y + (row_h - lh) * 0.5)
            imgui.TextDisabled("%s", "v" .. tostring(mod.version))
        end

        imgui.SameLine()
        imgui.SetCursorPos(imgui.ImVec2(start_x + math.max(200.0, hw - row_h), start_y))
        if ui.icon_refresh_btn("plg_hdr_rel", row_h, { tooltip = u8"Перезагрузить плагин" }) then
            M.reload_plugin(rec.id)
        end
        imgui.EndChild()
        imgui.PopStyleVar()
        imgui.Spacing()

        local body_flags = imgui.WindowFlags.NoScrollWithMouse
        imgui.BeginChild("##PluginBody_" .. rec.id, imgui.ImVec2(-1, 0), true, body_flags)
        local bw = imgui.GetContentRegionAvail().x
        local bh = imgui.GetContentRegionAvail().y
        if rec.error then
            imgui.TextColored(imgui.ImVec4(0.95, 0.36, 0.36, 1.0), u8"Ошибка запуска плагина:")
            imgui.TextWrapped("%s", u8(tostring(rec.error)))
        elseif type(mod.on_render) == "function" then
            local ok_r, err_r = pcall(mod.on_render, bw, bh, rec.ctx)
            if not ok_r then
                imgui.TextColored(imgui.ImVec4(0.95, 0.36, 0.36, 1.0), u8"Ошибка отрисовки плагина:")
                imgui.TextWrapped("%s", u8(tostring(err_r)))
            end
        else
            imgui.TextDisabled(u8"У этого плагина нет графического интерфейса.")
        end
        ui.smooth_scroll("plg_body_" .. rec.id, 72.0)
        imgui.EndChild()
        return
    else
        M.opened_id = nil
    end

    local no_sb = imgui.WindowFlags.NoScrollbar + imgui.WindowFlags.NoScrollWithMouse
    imgui.PushStyleVarVec2(imgui.StyleVar.WindowPadding, imgui.ImVec2(12, 8))
    imgui.BeginChild("##PluginsTop", imgui.ImVec2(-1, 46), true, no_sb)
    local tw = imgui.GetContentRegionAvail().x
    local tx0 = imgui.GetCursorPosX()
    local ty0 = imgui.GetCursorPosY()
    local lh_top = imgui.GetTextLineHeight()
    local top_h = 30.0
    imgui.SetCursorPosY(ty0 + (top_h - lh_top) * 0.5)
    imgui.TextUnformatted(u8"Магазин и менеджер плагинов")
    imgui.SameLine(0, 6)
    imgui.SetCursorPosY(ty0 + (top_h - lh_top) * 0.5)
    imgui.TextDisabled("(%d)", #M.order)

    imgui.SameLine()
    imgui.SetCursorPos(imgui.ImVec2(tx0 + math.max(240.0, tw - 178.0), ty0))
    if ui.button("plg_rescan", imgui.ImVec2(142, top_h), M.catalog_loading and u8"Обновление..." or u8"Обновить список") then
        M.scan_and_load()
        M.fetch_catalog(false)
    end
    imgui.SameLine(0, 6)
    imgui.SetCursorPosY(ty0)
    if ui.icon_refresh_btn("plg_top_rel", top_h, { tooltip = u8"Пересканировать папку плагинов" }) then
        M.scan_and_load()
        ui.push_toast(u8"Плагины", u8"Папка плагинов пересканирована.", { kind = "info", duration = 2.5 })
    end
    imgui.EndChild()
    imgui.PopStyleVar()
    imgui.Spacing()

    local list_flags = imgui.WindowFlags.NoScrollWithMouse
    imgui.BeginChild("##PluginsList", imgui.ImVec2(-1, 0), true, list_flags)
    local card_w = imgui.GetContentRegionAvail().x

    local entries = build_store_entries()
    for _, entry in ipairs(entries) do
        render_plugin_card(entry, card_w, ar, ag, ab)
    end

    render_plugin_card({
        id = "__add_custom__",
        name = "Добавить плагин",
        description = "Подключение пользовательских .lua плагинов по ссылке или локальному пути.",
        icon_kind = "plus",
        is_add_card = true
    }, card_w, ar, ag, ab)

    ui.smooth_scroll("plugins_store", 74.0)
    imgui.EndChild()
end

return M
