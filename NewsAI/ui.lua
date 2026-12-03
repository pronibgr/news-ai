-- Собственные кастомные ультра-плавные компоненты mimgui с нуля (ImDrawList + os.clock lerp)
local imgui = require 'mimgui'

local M = {}

local anim_state = {}
local theme_anim = { r = 0.23, g = 0.51, b = 0.96 }
local tab_anim = {}
local snowflakes = {}
for i = 1, 42 do
    snowflakes[i] = {
        x = math.random(),
        y = math.random(),
        speed = 0.035 + math.random() * 0.075,
        drift = (math.random() - 0.5) * 0.02,
        size = 1.4 + math.random() * 2.2,
        alpha = 0.14 + math.random() * 0.36
    }
end

function M.saturate(v)
    if v < 0.0 then return 0.0 end
    if v > 1.0 then return 1.0 end
    return v
end

function M.lerp(a, b, t)
    return a + (b - a) * M.saturate(t)
end

-- Frame-rate independent exponential smoothing (идеальная плавность на любом FPS)
function M.damp(cur, target, speed, dt)
    if dt <= 0.0 then return cur end
    local factor = 1.0 - math.exp(-speed * dt)
    return cur + (target - cur) * factor
end

-- Круглый бейдж (i) с подсказкой при наведении
function M.info_badge(id, tooltip_text)
    local p = imgui.GetCursorScreenPos()
    local dl = imgui.GetWindowDrawList()
    local r = 8.0
    local cx, cy = p.x + r, p.y + r + 1.0

    imgui.InvisibleButton("##info_" .. id, imgui.ImVec2(r * 2 + 2, r * 2 + 2))
    local hovered = imgui.IsItemHovered()
    local ar, ag, ab = M.get_accent()

    local bg = hovered and M.col32(ar, ag, ab, 0.90) or M.col32(0.22, 0.26, 0.34, 0.85)
    dl:AddCircleFilled(imgui.ImVec2(cx, cy), r, bg, 16)
    dl:AddText(imgui.ImVec2(cx - 2.0, cy - 6.5), M.col32(1.0, 1.0, 1.0, 1.0), "i")

    if hovered then
        imgui.BeginTooltip()
        imgui.PushTextWrapPos(290.0)
        imgui.TextUnformatted(tooltip_text)
        imgui.PopTextWrapPos()
        imgui.EndTooltip()
    end
end

-- Векторное ультра-нежное скругление (непрерывная кривая Безье / squircle + мягкое внешнее свечение)
function M.draw_smooth_box(dl, p1, p2, radius, bg_col, border_col, thickness, glow_rgb, glow_alpha)
    -- Отступ 4px внутрь, чтобы мягкое свечение (glow) не обрезалось ClipRect окна
    local pad = 4.0
    local x1, y1 = p1.x + pad, p1.y + pad
    local x2, y2 = p2.x - pad, p2.y - pad
    local w = x2 - x1
    local h = y2 - y1
    if w <= 4.0 or h <= 4.0 then return end

    local function trace_squircle(ax1, ay1, ax2, ay2, rad)
        local aw, ah = ax2 - ax1, ay2 - ay1
        local r = math.max(1.0, math.min(rad, math.min(aw, ah) * 0.495))
        -- Для супер-мягкого перехода (эффект squircle) чуть удлиняем вход касательной
        local lead = math.min(r * 1.18, math.min(aw, ah) * 0.499)
        local k = lead * 0.62
        local segs = 28

        dl:PathClear()
        dl:PathLineTo(imgui.ImVec2(ax1 + lead, ay1))
        dl:PathLineTo(imgui.ImVec2(ax2 - lead, ay1))
        dl:PathBezierCurveTo(imgui.ImVec2(ax2 - lead + k, ay1), imgui.ImVec2(ax2, ay1 + lead - k), imgui.ImVec2(ax2, ay1 + lead), segs)
        dl:PathLineTo(imgui.ImVec2(ax2, ay2 - lead))
        dl:PathBezierCurveTo(imgui.ImVec2(ax2, ay2 - lead + k), imgui.ImVec2(ax2 - lead + k, ay2), imgui.ImVec2(ax2 - lead, ay2), segs)
        dl:PathLineTo(imgui.ImVec2(ax1 + lead, ay2))
        dl:PathBezierCurveTo(imgui.ImVec2(ax1 + lead - k, ay2), imgui.ImVec2(ax1, ay2 - lead + k), imgui.ImVec2(ax1, ay2 - lead), segs)
        dl:PathLineTo(imgui.ImVec2(ax1, ay1 + lead))
        dl:PathBezierCurveTo(imgui.ImVec2(ax1, ay1 + lead - k), imgui.ImVec2(ax1 + lead - k, ay1), imgui.ImVec2(ax1 + lead, ay1), segs)
    end

    -- 3 слоя мягкого векторного внешнего свечения / тени
    if glow_rgb then
        local ga = glow_alpha or 1.0
        local layers = {
            { expand = 3.2, alpha = 0.06 * ga, thick = 2.4 },
            { expand = 1.8, alpha = 0.12 * ga, thick = 1.8 },
            { expand = 0.8, alpha = 0.18 * ga, thick = 1.2 }
        }
        for _, l in ipairs(layers) do
            trace_squircle(x1 - l.expand, y1 - l.expand, x2 + l.expand, y2 + l.expand, radius + l.expand)
            dl:PathStroke(M.col32(glow_rgb[1], glow_rgb[2], glow_rgb[3], l.alpha), true, l.thick)
        end
    end

    if bg_col then
        trace_squircle(x1, y1, x2, y2, radius)
        dl:PathFillConvex(bg_col)
    end

    if border_col then
        trace_squircle(x1, y1, x2, y2, radius)
        dl:PathStroke(border_col, true, thickness or 1.1)
    end
end

function M.ease_out_cubic(t)
    t = M.saturate(t)
    local inv = 1.0 - t
    return 1.0 - inv * inv * inv
end

function M.col32(r, g, b, a)
    return imgui.ColorConvertFloat4ToU32(imgui.ImVec4(r, g, b, a or 1.0))
end

function M.lerp_col32(c1, c2, t, alpha_mul)
    t = M.saturate(t)
    local a = (alpha_mul or 1.0)
    return M.col32(
        c1[1] + (c2[1] - c1[1]) * t,
        c1[2] + (c2[2] - c1[2]) * t,
        c1[3] + (c2[3] - c1[3]) * t,
        ((c1[4] or 1.0) + ((c2[4] or 1.0) - (c1[4] or 1.0)) * t) * a
    )
end

-- Плавный переход акцентного цвета при смене темы
function M.step_accent(target_rgb, dt)
    local speed = dt * 8.5
    theme_anim.r = M.lerp(theme_anim.r, target_rgb[1], speed)
    theme_anim.g = M.lerp(theme_anim.g, target_rgb[2], speed)
    theme_anim.b = M.lerp(theme_anim.b, target_rgb[3], speed)
    return theme_anim.r, theme_anim.g, theme_anim.b
end

function M.get_accent()
    return theme_anim.r, theme_anim.g, theme_anim.b
end

local function get_anim(id, init_val)
    if not anim_state[id] then
        anim_state[id] = {
            hover = 0.0,
            press = 0.0,
            val = init_val or 0.0
        }
    end
    return anim_state[id]
end

-- Кастомная кнопка с нуля: плавный hover/active lerp, скругление, обводка, опциональный прогресс-бар
function M.button(id, size, label, opts)
    opts = opts or {}
    local dt = imgui.GetIO().DeltaTime
    local p = imgui.GetCursorScreenPos()
    local dl = imgui.GetWindowDrawList()
    local dat = get_anim("btn_" .. id)

    local clicked = imgui.InvisibleButton("##cbtn_" .. id, size)
    local hovered = imgui.IsItemHovered()
    local held = imgui.IsItemActive()

    dat.hover = M.lerp(dat.hover, hovered and 1.0 or 0.0, dt * 14.0)
    dat.press = M.lerp(dat.press, held and 1.0 or 0.0, dt * 18.0)

    local ar, ag, ab = M.get_accent()
    local base_col = opts.bg or { 0.13, 0.16, 0.22, 0.95 }
    local hov_col = opts.bg_hover or { math.min(1, ar + 0.06), math.min(1, ag + 0.06), math.min(1, ab + 0.06), 1.0 }
    local act_col = opts.bg_active or { math.max(0, base_col[1] - 0.05), math.max(0, base_col[2] - 0.05), math.max(0, base_col[3] - 0.05), 1.0 }

    local rounding = opts.rounding or 7.0
    local pad = dat.press * 1.2
    local p1 = imgui.ImVec2(p.x + pad, p.y + pad)
    local p2 = imgui.ImVec2(p.x + size.x - pad, p.y + size.y - pad)

    -- Плавный цвет фона
    local t_col = M.lerp_col32(base_col, hov_col, dat.hover, opts.alpha or 1.0)
    if dat.press > 0.05 then
        local c_cur = {
            base_col[1] + (hov_col[1] - base_col[1]) * dat.hover,
            base_col[2] + (hov_col[2] - base_col[2]) * dat.hover,
            base_col[3] + (hov_col[3] - base_col[3]) * dat.hover,
            1.0
        }
        t_col = M.lerp_col32(c_cur, act_col, dat.press, opts.alpha or 1.0)
    end
    dl:AddRectFilled(p1, p2, t_col, rounding)

    -- Тонкая акцентная обводка при наведении или явная обводка
    local border_a = (opts.border_alpha or 0.18) + dat.hover * 0.45
    local bcol = opts.border_col or { ar, ag, ab }
    dl:AddRect(p1, p2, M.col32(bcol[1], bcol[2], bcol[3], border_a * (opts.alpha or 1.0)), rounding, nil, 1.0)

    -- Центрированный текст
    local text_col = opts.text_col or { 0.96, 0.97, 1.00, 1.00 }
    local ts = imgui.CalcTextSize(label)
    local tx = p.x + (size.x - ts.x) * 0.5
    local ty = p.y + (size.y - ts.y) * 0.5
    dl:AddText(imgui.ImVec2(tx, ty), M.col32(text_col[1], text_col[2], text_col[3], (text_col[4] or 1.0) * (opts.alpha or 1.0)), label)

    return clicked
end

-- Широкая жёлтая кнопка приостановки автопубликации с обратным прогресс-баром СПРАВА НАЛЕВО внизу
function M.countdown_pause_button(id, width, height, label, remaining, total, is_paused, alpha)
    alpha = alpha or 1.0
    local dt = imgui.GetIO().DeltaTime
    local p = imgui.GetCursorScreenPos()
    local dl = imgui.GetWindowDrawList()
    local dat = get_anim("cdbtn_" .. id)

    local clicked = imgui.InvisibleButton("##cdbtn_" .. id, imgui.ImVec2(width, height))
    local hovered = imgui.IsItemHovered()
    local held = imgui.IsItemActive()

    dat.hover = M.lerp(dat.hover, hovered and 1.0 or 0.0, dt * 14.0)
    dat.press = M.lerp(dat.press, held and 1.0 or 0.0, dt * 18.0)

    local bg_norm = is_paused and { 0.24, 0.21, 0.12, 0.94 } or { 0.68, 0.46, 0.08, 0.94 }
    local bg_hov  = is_paused and { 0.34, 0.29, 0.15, 1.00 } or { 0.80, 0.55, 0.10, 1.00 }
    local bar_col = is_paused and { 0.55, 0.50, 0.28, 0.70 } or { 0.98, 0.76, 0.18, 1.00 }

    local pad = dat.press * 1.0
    local p1 = imgui.ImVec2(p.x + pad, p.y + pad)
    local p2 = imgui.ImVec2(p.x + width - pad, p.y + height - pad)

    dl:AddRectFilled(p1, p2, M.lerp_col32(bg_norm, bg_hov, dat.hover, alpha), 7.0)
    dl:AddRect(p1, p2, M.col32(0.98, 0.76, 0.18, (0.45 + dat.hover * 0.40) * alpha), 7.0, nil, 1.0)

    -- Обратный прогресс-бар СПРАВА НАЛЕВО по низу кнопки (или плавное заполнение, уходящее влево)
    local frac = 0.0
    if total > 0.01 then
        frac = M.saturate(remaining / total)
    end
    local bar_h = 4.0
    local bar_y1 = p2.y - bar_h - 1.0
    local bar_y2 = p2.y - 1.0
    -- Подложка полосы
    dl:AddRectFilled(imgui.ImVec2(p1.x + 4, bar_y1), imgui.ImVec2(p2.x - 4, bar_y2), M.col32(0.08, 0.07, 0.04, 0.55 * alpha), 2.0)
    -- Заполненная часть справа налево: от правого края (или сжимается к левому краю справа налево)
    if frac > 0.005 then
        local usable_w = (p2.x - p1.x) - 8.0
        local fill_w = usable_w * frac
        -- Привязка к левому краю, правый край уезжает справа налево по мере истечения таймера
        dl:AddRectFilled(
            imgui.ImVec2(p1.x + 4, bar_y1),
            imgui.ImVec2(p1.x + 4 + fill_w, bar_y2),
            M.col32(bar_col[1], bar_col[2], bar_col[3], bar_col[4] * alpha),
            2.0
        )
    end

    -- Текст по центру (чуть выше прогресс-бара)
    local ts = imgui.CalcTextSize(label)
    local tx = p.x + (width - ts.x) * 0.5
    local ty = p.y + (height - bar_h - ts.y) * 0.5
    dl:AddText(imgui.ImVec2(tx, ty), M.col32(1.0, 0.97, 0.88, alpha), label)

    return clicked
end

-- Анимированный широкий элемент прогрузки "Обработка объявления..."
function M.loading_bar(id, width, height, elapsed, alpha)
    alpha = alpha or 1.0
    if alpha <= 0.01 or height <= 1.0 then return end
    local p = imgui.GetCursorScreenPos()
    local dl = imgui.GetWindowDrawList()
    local ar, ag, ab = M.get_accent()

    imgui.Dummy(imgui.ImVec2(width, height))
    local p2 = imgui.ImVec2(p.x + width, p.y + height)

    -- Капсула фона
    dl:AddRectFilled(p, p2, M.col32(0.09, 0.12, 0.18, 0.95 * alpha), 7.0)
    dl:AddRect(p, p2, M.col32(ar, ag, ab, 0.55 * alpha), 7.0, 0, 1.0)

    -- Бегущая световая волна внутри полосы
    local cycle = (elapsed * 0.85) % 1.4
    local wave_w = width * 0.36
    local wx1 = p.x + (cycle - 0.35) * width
    local wx2 = wx1 + wave_w
    local cx1 = math.max(p.x + 2, wx1)
    local cx2 = math.min(p2.x - 2, wx2)
    if cx2 > cx1 then
        dl:AddRectFilledMultiColor(
            imgui.ImVec2(cx1, p.y + 2),
            imgui.ImVec2(cx2, p2.y - 2),
            M.col32(ar, ag, ab, 0.08 * alpha),
            M.col32(ar, ag, ab, 0.42 * alpha),
            M.col32(ar, ag, ab, 0.42 * alpha),
            M.col32(ar, ag, ab, 0.08 * alpha)
        )
    end

    -- Волна из 3 прыгающих точек слева + текст "Обработка объявления..." + время справа
    local dot_x0 = p.x + 16
    local dot_y0 = p.y + height * 0.5
    for i = 0, 2 do
        local phase = elapsed * 6.0 - i * 0.7
        local dy = math.sin(phase) * 3.0
        local da = 0.45 + 0.55 * ((math.sin(phase) + 1.0) * 0.5)
        dl:AddCircleFilled(imgui.ImVec2(dot_x0 + i * 9, dot_y0 + dy), 2.5, M.col32(ar, ag, ab, da * alpha))
    end

    local dots = string.rep(".", (math.floor(elapsed * 2.5) % 3) + 1)
    local txt = "Обработка объявления" .. dots
    local ts = imgui.CalcTextSize(txt)
    dl:AddText(imgui.ImVec2(p.x + 48, p.y + (height - ts.y) * 0.5), M.col32(0.92, 0.95, 1.0, alpha), txt)

    local time_txt = string.format("%.1fs", elapsed)
    local tts = imgui.CalcTextSize(time_txt)
    dl:AddText(imgui.ImVec2(p2.x - tts.x - 14, p.y + (height - tts.y) * 0.5), M.col32(ar, ag, ab, alpha), time_txt)
end

-- Кастомный свитч-тогл с плавным бегунком и цветом
function M.toggle(id, label, value)
    local dt = imgui.GetIO().DeltaTime
    local p = imgui.GetCursorScreenPos()
    local dl = imgui.GetWindowDrawList()
    local w, h = 38, 20
    local r = h * 0.5
    local dat = get_anim("tog_" .. id, value and 1.0 or 0.0)

    local clicked = imgui.InvisibleButton("##ctog_" .. id, imgui.ImVec2(w, h))
    local hovered = imgui.IsItemHovered()
    if clicked then value = not value end

    dat.val = M.lerp(dat.val, value and 1.0 or 0.0, dt * 15.0)
    dat.hover = M.lerp(dat.hover, hovered and 1.0 or 0.0, dt * 14.0)

    local ar, ag, ab = M.get_accent()
    local off_col = { 0.18 + dat.hover * 0.05, 0.21 + dat.hover * 0.05, 0.28 + dat.hover * 0.05, 1.0 }
    local on_col  = { ar, ag, ab, 1.0 }

    dl:AddRectFilled(p, imgui.ImVec2(p.x + w, p.y + h), M.lerp_col32(off_col, on_col, dat.val), r)
    local knob_x = M.lerp(p.x + r, p.x + w - r, dat.val)
    dl:AddCircleFilled(imgui.ImVec2(knob_x, p.y + r), r - 2.8, M.col32(1.0, 1.0, 1.0, 1.0))

    if label and label ~= "" then
        imgui.SameLine()
        local tp = imgui.GetCursorScreenPos()
        dl:AddText(imgui.ImVec2(tp.x, p.y + (h - imgui.GetTextLineHeight()) * 0.5), M.col32(0.92, 0.94, 0.98, 1.0), label)
        imgui.Dummy(imgui.ImVec2(imgui.CalcTextSize(label).x + 6, h))
    end
    return clicked, value
end

-- Верхняя панель вкладок с плавно скользящей нижней акцентной линией
function M.tab_bar(id, tabs, active_idx)
    local dt = imgui.GetIO().DeltaTime
    local dl = imgui.GetWindowDrawList()
    local ar, ag, ab = M.get_accent()
    local start_p = imgui.GetCursorScreenPos()

    if not tab_anim[id] then
        tab_anim[id] = { x = start_p.x, w = 90.0 }
    end
    local ta = tab_anim[id]
    local target_x, target_w = ta.x, ta.w
    local new_idx = active_idx

    for i, name in ipairs(tabs) do
        local p = imgui.GetCursorScreenPos()
        local ts = imgui.CalcTextSize(name)
        local btn_w = math.max(84, ts.x + 28)
        local btn_h = 32

        local dat = get_anim("tab_" .. id .. "_" .. i)
        local clicked = imgui.InvisibleButton("##ctab_" .. id .. "_" .. i, imgui.ImVec2(btn_w, btn_h))
        local hovered = imgui.IsItemHovered()
        if clicked then new_idx = i end

        local is_act = (new_idx == i)
        dat.hover = M.lerp(dat.hover, hovered and 1.0 or 0.0, dt * 14.0)
        dat.val = M.lerp(dat.val, is_act and 1.0 or 0.0, dt * 14.0)

        local bg_c = M.lerp_col32({ 0.10, 0.12, 0.17, 0.55 + dat.hover * 0.25 }, { ar, ag, ab, 0.22 }, dat.val)
        dl:AddRectFilled(p, imgui.ImVec2(p.x + btn_w, p.y + btn_h), bg_c, 6.0)

        local txt_c = M.lerp_col32({ 0.62 + dat.hover * 0.25, 0.66 + dat.hover * 0.25, 0.74 + dat.hover * 0.20, 1.0 }, { 1.0, 1.0, 1.0, 1.0 }, dat.val)
        dl:AddText(imgui.ImVec2(p.x + (btn_w - ts.x) * 0.5, p.y + (btn_h - ts.y) * 0.5), txt_c, name)

        if is_act then
            target_x = p.x
            target_w = btn_w
        end
        if i < #tabs then imgui.SameLine() end
    end

    ta.x = M.lerp(ta.x, target_x, dt * 16.0)
    ta.w = M.lerp(ta.w, target_w, dt * 16.0)
    dl:AddRectFilled(
        imgui.ImVec2(ta.x + 6, start_p.y + 30),
        imgui.ImVec2(ta.x + ta.w - 6, start_p.y + 33),
        M.col32(ar, ag, ab, 1.0),
        2.0
    )
    return new_idx
end

-- Боковая вкладка настроек с плавно появляющейся левой полоской
function M.side_tab(id, label, is_active)
    local dt = imgui.GetIO().DeltaTime
    local p = imgui.GetCursorScreenPos()
    local dl = imgui.GetWindowDrawList()
    local ar, ag, ab = M.get_accent()
    local w = imgui.GetContentRegionAvail().x
    local h = 34
    local dat = get_anim("stab_" .. id)

    local clicked = imgui.InvisibleButton("##cstab_" .. id, imgui.ImVec2(w, h))
    local hovered = imgui.IsItemHovered()
    dat.hover = M.lerp(dat.hover, hovered and 1.0 or 0.0, dt * 14.0)
    dat.val = M.lerp(dat.val, is_active and 1.0 or 0.0, dt * 14.0)

    local bg = M.lerp_col32({ 0.10, 0.12, 0.17, 0.45 + dat.hover * 0.30 }, { ar, ag, ab, 0.22 }, dat.val)
    dl:AddRectFilled(p, imgui.ImVec2(p.x + w, p.y + h), bg, 6.0)

    if dat.val > 0.02 then
        local bar_h = (h - 10) * dat.val
        local by = p.y + (h - bar_h) * 0.5
        dl:AddRectFilled(imgui.ImVec2(p.x + 2, by), imgui.ImVec2(p.x + 5, by + bar_h), M.col32(ar, ag, ab, dat.val), 2.0)
    end

    local ts = imgui.CalcTextSize(label)
    local tc = M.lerp_col32({ 0.68 + dat.hover * 0.25, 0.72 + dat.hover * 0.25, 0.80, 1.0 }, { 1.0, 1.0, 1.0, 1.0 }, dat.val)
    dl:AddText(imgui.ImVec2(p.x + 14, p.y + (h - ts.y) * 0.5), tc, label)

    return clicked
end

function M.draw_snow(win_pos, win_size, dt, enabled)
    if not enabled then return end
    local dl = imgui.GetWindowDrawList()
    for _, f in ipairs(snowflakes) do
        f.y = f.y + f.speed * dt
        f.x = f.x + f.drift * dt
        if f.y > 1.0 then f.y = 0.0; f.x = math.random() end
        if f.x < 0.0 then f.x = 1.0 elseif f.x > 1.0 then f.x = 0.0 end
        local px = win_pos.x + f.x * win_size.x
        local py = win_pos.y + f.y * win_size.y
        dl:AddCircleFilled(imgui.ImVec2(px, py), f.size, M.col32(0.86, 0.93, 1.0, f.alpha))
    end
end

return M
