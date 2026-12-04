local imgui = require 'mimgui'

local M = {}

local anim_state = {}
local theme_anim = { r = 0.23, g = 0.51, b = 0.96, apple = 0.0 }
local tab_anim = {}
local seg_anim = {}

function M.saturate(v)
    if v < 0.0 then return 0.0 end
    if v > 1.0 then return 1.0 end
    return v
end

function M.lerp(a, b, t)
    return a + (b - a) * M.saturate(t)
end

function M.damp(cur, target, speed, dt)
    if dt <= 0.0 then return cur end
    local factor = 1.0 - math.exp(-speed * dt)
    return cur + (target - cur) * factor
end

local function style_alpha()
    local st = imgui.GetStyle()
    return (st and st.Alpha) or 1.0
end

function M.col32(r, g, b, a)
    local eff_a = M.saturate((a or 1.0) * style_alpha())
    return imgui.ColorConvertFloat4ToU32(imgui.ImVec4(r, g, b, eff_a))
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

function M.step_accent(target_rgb, dt, style_name)
    theme_anim.r = M.damp(theme_anim.r, target_rgb[1], 8.5, dt)
    theme_anim.g = M.damp(theme_anim.g, target_rgb[2], 8.5, dt)
    theme_anim.b = M.damp(theme_anim.b, target_rgb[3], 8.5, dt)
    if style_name ~= nil then
        local target_ap = (style_name == "Apple") and 1.0 or 0.0
        theme_anim.apple = M.damp(theme_anim.apple, target_ap, 10.0, dt)
    end
    return theme_anim.r, theme_anim.g, theme_anim.b
end

function M.get_accent()
    return theme_anim.r, theme_anim.g, theme_anim.b
end

function M.get_apple()
    return theme_anim.apple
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

function M.info_badge(id, tooltip_text)
    local p = imgui.GetCursorScreenPos()
    local dl = imgui.GetWindowDrawList()
    local r = 8.0
    local cx, cy = p.x + r, p.y + r + 1.0

    imgui.InvisibleButton("##info_" .. id, imgui.ImVec2(r * 2 + 2, r * 2 + 2))
    local hovered = imgui.IsItemHovered()
    local ar, ag, ab = M.get_accent()

    local bg = hovered and M.col32(ar, ag, ab, 0.90) or M.col32(0.24, 0.27, 0.34, 0.85)
    dl:AddCircleFilled(imgui.ImVec2(cx, cy), r, bg, 20)
    dl:AddText(imgui.ImVec2(cx - 2.0, cy - 6.5), M.col32(1.0, 1.0, 1.0, 1.0), "i")

    if hovered then
        imgui.BeginTooltip()
        imgui.PushTextWrapPos(290.0)
        imgui.TextUnformatted(tooltip_text)
        imgui.PopTextWrapPos()
        imgui.EndTooltip()
    end
end

function M.draw_smooth_box(dl, p1, p2, radius, bg_col, border_col, thickness, glow_rgb, glow_alpha)
    local pad = 2.0
    local x1, y1 = p1.x + pad, p1.y + pad
    local x2, y2 = p2.x - pad, p2.y - pad
    local w = x2 - x1
    local h = y2 - y1
    if w <= 4.0 or h <= 4.0 then return end

    local eff_r = math.max(1.0, math.min(radius, math.min(w, h) * 0.5))

    local function trace_squircle(ax1, ay1, ax2, ay2, rad)
        local aw, ah = ax2 - ax1, ay2 - ay1
        local r = math.max(1.0, math.min(rad, math.min(aw, ah) * 0.495))
        local lead = math.min(r * 1.12, math.min(aw, ah) * 0.499)
        local k = lead * 0.56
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

    if glow_rgb and (glow_alpha or 1.0) > 0.01 then
        local ga = glow_alpha or 1.0
        local layers = {
            { expand = 9.5, alpha = 0.030 * ga, thick = 4.2 },
            { expand = 6.5, alpha = 0.055 * ga, thick = 3.4 },
            { expand = 4.0, alpha = 0.090 * ga, thick = 2.6 },
            { expand = 2.0, alpha = 0.140 * ga, thick = 1.9 },
            { expand = 0.7, alpha = 0.200 * ga, thick = 1.2 }
        }
        dl:PushClipRectFullScreen()
        for _, l in ipairs(layers) do
            local gx1, gy1 = x1 - l.expand, y1 - l.expand
            local gx2, gy2 = x2 + l.expand, y2 + l.expand
            local gr = math.min(eff_r + l.expand, math.min(gx2 - gx1, gy2 - gy1) * 0.5)
            dl:AddRect(
                imgui.ImVec2(gx1, gy1),
                imgui.ImVec2(gx2, gy2),
                M.col32(glow_rgb[1], glow_rgb[2], glow_rgb[3], l.alpha),
                gr,
                nil,
                l.thick
            )
        end
        dl:PopClipRect()
    end

    if bg_col then
        trace_squircle(x1, y1, x2, y2, eff_r)
        dl:PathFillConvex(bg_col)
    end

    if border_col then
        trace_squircle(x1, y1, x2, y2, eff_r)
        dl:PathStroke(border_col, true, thickness or 1.1)
    end
end

function M.draw_nav_icon(dl, kind, cx, cy, col)
    if kind == "workspace" then
        dl:AddRect(imgui.ImVec2(cx - 6, cy - 5), imgui.ImVec2(cx + 6, cy + 5), col, 2.0, nil, 1.3)
        dl:AddLine(imgui.ImVec2(cx - 6, cy - 1.5), imgui.ImVec2(cx + 6, cy - 1.5), col, 1.1)
    elseif kind == "cache" or kind == "memory" then
        dl:AddRect(imgui.ImVec2(cx - 5.5, cy - 5.5), imgui.ImVec2(cx + 5.5, cy - 1.5), col, 1.5, nil, 1.2)
        dl:AddRect(imgui.ImVec2(cx - 5.5, cy + 0.5), imgui.ImVec2(cx + 5.5, cy + 4.5), col, 1.5, nil, 1.2)
    elseif kind == "analytics" then
        dl:AddRectFilled(imgui.ImVec2(cx - 5.5, cy + 0.5), imgui.ImVec2(cx - 2.5, cy + 5), col, 1.0)
        dl:AddRectFilled(imgui.ImVec2(cx - 1.5, cy - 4.5), imgui.ImVec2(cx + 1.5, cy + 5), col, 1.0)
        dl:AddRectFilled(imgui.ImVec2(cx + 2.5, cy - 1.5), imgui.ImVec2(cx + 5.5, cy + 5), col, 1.0)
    elseif kind == "style" then
        dl:AddCircle(imgui.ImVec2(cx, cy), 5.5, col, 16, 1.3)
        dl:AddCircleFilled(imgui.ImVec2(cx - 1.5, cy - 1.5), 1.6, col, 10)
        dl:AddCircleFilled(imgui.ImVec2(cx + 2.0, cy + 1.5), 1.4, col, 10)
    elseif kind == "config" then
        dl:AddLine(imgui.ImVec2(cx - 6, cy - 3), imgui.ImVec2(cx + 6, cy - 3), col, 1.2)
        dl:AddCircleFilled(imgui.ImVec2(cx - 2, cy - 3), 2.1, col, 12)
        dl:AddLine(imgui.ImVec2(cx - 6, cy + 3), imgui.ImVec2(cx + 6, cy + 3), col, 1.2)
        dl:AddCircleFilled(imgui.ImVec2(cx + 2, cy + 3), 2.1, col, 12)
    elseif kind == "training" then

        dl:AddLine(imgui.ImVec2(cx, cy - 4.2), imgui.ImVec2(cx - 4.4, cy + 3.6), col, 1.25)
        dl:AddLine(imgui.ImVec2(cx, cy - 4.2), imgui.ImVec2(cx + 4.4, cy + 3.6), col, 1.25)
        dl:AddLine(imgui.ImVec2(cx - 4.4, cy + 3.6), imgui.ImVec2(cx + 4.4, cy + 3.6), col, 1.15)
        dl:AddCircleFilled(imgui.ImVec2(cx, cy - 4.2), 2.1, col, 12)
        dl:AddCircleFilled(imgui.ImVec2(cx - 4.4, cy + 3.6), 2.0, col, 12)
        dl:AddCircleFilled(imgui.ImVec2(cx + 4.4, cy + 3.6), 2.0, col, 12)
    elseif kind == "plugins" then
        dl:AddRect(imgui.ImVec2(cx - 5.5, cy - 5.5), imgui.ImVec2(cx - 1.0, cy - 1.0), col, 1.3, nil, 1.2)
        dl:AddRect(imgui.ImVec2(cx + 1.0, cy - 5.5), imgui.ImVec2(cx + 5.5, cy - 1.0), col, 1.3, nil, 1.2)
        dl:AddRect(imgui.ImVec2(cx - 5.5, cy + 1.0), imgui.ImVec2(cx - 1.0, cy + 5.5), col, 1.3, nil, 1.2)
        dl:AddRectFilled(imgui.ImVec2(cx + 1.5, cy + 1.5), imgui.ImVec2(cx + 5.8, cy + 5.8), col, 1.3)
    elseif kind == "plus" then
        dl:AddLine(imgui.ImVec2(cx - 5.5, cy), imgui.ImVec2(cx + 5.5, cy), col, 1.8)
        dl:AddLine(imgui.ImVec2(cx, cy - 5.5), imgui.ImVec2(cx, cy + 5.5), col, 1.8)
    elseif kind == "telegram" then
        dl:AddTriangleFilled(
            imgui.ImVec2(cx + 6.0, cy - 4.5),
            imgui.ImVec2(cx - 6.0, cy - 0.5),
            imgui.ImVec2(cx + 1.5, cy + 5.5),
            col
        )
        dl:AddLine(imgui.ImVec2(cx - 1.5, cy + 2.0), imgui.ImVec2(cx + 5.5, cy - 4.2), M.col32(0.08, 0.10, 0.14, 0.9), 1.3)
    elseif kind == "about" then
        dl:AddCircle(imgui.ImVec2(cx, cy), 5.5, col, 18, 1.2)
        dl:AddCircleFilled(imgui.ImVec2(cx, cy - 2.3), 1.0, col, 10)
        dl:AddLine(imgui.ImVec2(cx, cy - 0.3), imgui.ImVec2(cx, cy + 3.4), col, 1.4)
    end
end

function M.color_circle(id, radius, rgb, is_selected, tooltip_label)
    local dt = imgui.GetIO().DeltaTime
    local p = imgui.GetCursorScreenPos()
    local dl = imgui.GetWindowDrawList()
    local box = radius * 2.0 + 8.0
    local cx, cy = p.x + box * 0.5, p.y + box * 0.5

    local clicked = imgui.InvisibleButton("##ccol_" .. id, imgui.ImVec2(box, box))
    local hovered = imgui.IsItemHovered()

    local dat = get_anim("ccol_" .. id, is_selected and 1.0 or 0.0)
    dat.hover = M.damp(dat.hover, hovered and 1.0 or 0.0, 16.0, dt)
    dat.val   = M.damp(dat.val, is_selected and 1.0 or 0.0, 14.0, dt)

    local draw_r = radius + dat.hover * 1.6 - dat.val * 0.4
    if dat.val > 0.03 then
        dl:AddCircle(
            imgui.ImVec2(cx, cy),
            radius + 3.2 * dat.val,
            M.col32(1.0, 1.0, 1.0, 0.92 * dat.val),
            28,
            1.8
        )
    end
    dl:AddCircleFilled(
        imgui.ImVec2(cx, cy),
        draw_r,
        M.col32(rgb[1], rgb[2], rgb[3], 1.0),
        28
    )
    dl:AddCircle(
        imgui.ImVec2(cx, cy),
        draw_r,
        M.col32(1.0, 1.0, 1.0, 0.14 + dat.hover * 0.28),
        28,
        1.0
    )

    if hovered and tooltip_label then
        imgui.BeginTooltip()
        imgui.TextUnformatted(tooltip_label)
        imgui.EndTooltip()
    end

    return clicked
end

function M.icon_close_btn(id, size, opts)
    opts = opts or {}
    local dt = imgui.GetIO().DeltaTime
    local p = imgui.GetCursorScreenPos()
    local dl = imgui.GetWindowDrawList()
    local ap = theme_anim.apple
    local dat = get_anim("xbtn_" .. id)

    local clicked = imgui.InvisibleButton("##xbtn_" .. id, imgui.ImVec2(size, size))
    local hovered = imgui.IsItemHovered()
    local held = imgui.IsItemActive()

    dat.hover = M.damp(dat.hover, hovered and 1.0 or 0.0, 18.0, dt)
    dat.press = M.damp(dat.press, held and 1.0 or 0.0, 22.0, dt)

    local cx = p.x + size * 0.5
    local cy = p.y + size * 0.5
    local a_mul = opts.alpha or 1.0

    if opts.apple_traffic and ap > 0.05 then
        local r = (size * 0.5 - 2.0) * (1.0 - dat.press * 0.08)

        local def_bg = { 0.16, 0.18, 0.24, 0.72 }
        local def_hov = { 0.85, 0.25, 0.28, 1.0 }
        local ap_bg = { 1.0, 0.37, 0.34, 0.90 + dat.hover * 0.10 }

        local c_def_r = M.lerp(def_bg[1], def_hov[1], dat.hover)
        local c_def_g = M.lerp(def_bg[2], def_hov[2], dat.hover)
        local c_def_b = M.lerp(def_bg[3], def_hov[3], dat.hover)
        local c_def_a = M.lerp(def_bg[4], def_hov[4], dat.hover)

        local fill_col = M.col32(
            M.lerp(c_def_r, ap_bg[1], ap),
            M.lerp(c_def_g, ap_bg[2], ap),
            M.lerp(c_def_b, ap_bg[3], ap),
            M.lerp(c_def_a, ap_bg[4], ap) * a_mul
        )
        dl:AddCircleFilled(imgui.ImVec2(cx, cy), r, fill_col, 24)
        if ap < 0.9 then
            dl:AddCircle(imgui.ImVec2(cx, cy), r, M.col32(0.85, 0.30, 0.32, (0.35 + dat.hover * 0.55) * (1.0 - ap) * a_mul), 24, 1.0)
        end

        local cross_a = M.lerp(0.82 + dat.hover * 0.18, dat.hover * 0.95, ap) * a_mul
        if cross_a > 0.02 then
            local xr = r * 0.36
            local cr_col = ap > 0.5
                and M.col32(0.28, 0.02, 0.02, cross_a)
                or M.col32(0.96, 0.97, 1.0, cross_a)
            dl:AddLine(imgui.ImVec2(cx - xr, cy - xr), imgui.ImVec2(cx + xr, cy + xr), cr_col, 1.55)
            dl:AddLine(imgui.ImVec2(cx + xr, cy - xr), imgui.ImVec2(cx - xr, cy + xr), cr_col, 1.55)
        end
    else
        local rad = opts.circle and (size * 0.5 - 1.0) or M.lerp(6.0, 9.0, ap)
        local bg_norm = opts.bg or { 0.18, 0.15, 0.19, 0.72 }
        local bg_hov  = opts.bg_hover or { 0.88, 0.25, 0.28, 0.98 }
        local pad = dat.press * 0.9
        if opts.circle then
            dl:AddCircleFilled(imgui.ImVec2(cx, cy), (size * 0.5) - pad, M.lerp_col32(bg_norm, bg_hov, dat.hover, a_mul), 24)
            dl:AddCircle(imgui.ImVec2(cx, cy), (size * 0.5) - pad, M.col32(0.90, 0.32, 0.35, (0.25 + dat.hover * 0.65) * a_mul), 24, 1.0)
        else
            local p1 = imgui.ImVec2(p.x + pad, p.y + pad)
            local p2 = imgui.ImVec2(p.x + size - pad, p.y + size - pad)
            dl:AddRectFilled(p1, p2, M.lerp_col32(bg_norm, bg_hov, dat.hover, a_mul), rad)
            dl:AddRect(p1, p2, M.col32(0.90, 0.32, 0.35, (0.28 + dat.hover * 0.62) * a_mul), rad, nil, 1.0)
        end
        local xr = size * 0.21
        local c_col = M.lerp_col32({ 0.75, 0.78, 0.85, 0.90 }, { 1.0, 1.0, 1.0, 1.0 }, dat.hover, a_mul)
        dl:AddLine(imgui.ImVec2(cx - xr, cy - xr), imgui.ImVec2(cx + xr, cy + xr), c_col, 1.55)
        dl:AddLine(imgui.ImVec2(cx + xr, cy - xr), imgui.ImVec2(cx - xr, cy + xr), c_col, 1.55)
    end

    return clicked
end

function M.icon_refresh_btn(id, size, opts)
    opts = opts or {}
    local dt = imgui.GetIO().DeltaTime
    local p = imgui.GetCursorScreenPos()
    local dl = imgui.GetWindowDrawList()
    local ap = theme_anim.apple
    local ar, ag, ab = M.get_accent()
    local dat = get_anim("rbtn_" .. id)

    local clicked = imgui.InvisibleButton("##rbtn_" .. id, imgui.ImVec2(size, size))
    local hovered = imgui.IsItemHovered()
    local held = imgui.IsItemActive()

    dat.hover = M.damp(dat.hover, hovered and 1.0 or 0.0, 16.0, dt)
    dat.press = M.damp(dat.press, held and 1.0 or 0.0, 22.0, dt)
    if clicked then
        dat.val = (dat.val or 0.0) + math.pi * 2.0
    end
    dat.rot = M.damp(dat.rot or 0.0, dat.val or 0.0, 10.0, dt)

    local pad = dat.press * 1.0
    local p1 = imgui.ImVec2(p.x + pad, p.y + pad)
    local p2 = imgui.ImVec2(p.x + size - pad, p.y + size - pad)
    local rad = M.lerp(6.0, 9.0, ap)
    local a_mul = opts.alpha or 1.0

    local bg_norm = ap > 0.5 and { 0.17, 0.17, 0.20, 0.92 } or { 0.11, 0.14, 0.20, 0.94 }
    local bg_hov  = { ar, ag, ab, 0.26 }
    dl:AddRectFilled(p1, p2, M.lerp_col32(bg_norm, bg_hov, dat.hover, a_mul), rad)

    local brd_a = M.lerp(0.22 + dat.hover * 0.55, 0.12 + dat.hover * 0.30, ap) * a_mul
    dl:AddRect(p1, p2, M.col32(ar, ag, ab, brd_a), rad, nil, 1.0)

    local cx = p.x + size * 0.5
    local cy = p.y + size * 0.5
    local r_arc = size * 0.27
    local spin = (dat.rot or 0.0) + dat.hover * 0.45
    local a0 = -0.35 + spin
    local a1 = 4.25 + spin
    local ico_col = M.lerp_col32({ 0.78, 0.83, 0.92, 0.92 }, { 1.0, 1.0, 1.0, 1.0 }, dat.hover, a_mul)

    dl:PathClear()
    dl:PathArcTo(imgui.ImVec2(cx, cy), r_arc, a0, a1, 20)
    dl:PathStroke(ico_col, false, 1.55)

    local ex = cx + r_arc * math.cos(a1)
    local ey = cy + r_arc * math.sin(a1)
    local rx, ry = math.cos(a1), math.sin(a1)
    local tx, ty = -math.sin(a1), math.cos(a1)
    dl:AddTriangleFilled(
        imgui.ImVec2(ex + tx * 3.0, ey + ty * 3.0),
        imgui.ImVec2(ex - tx * 1.2 - rx * 2.5, ey - ty * 1.2 - ry * 2.5),
        imgui.ImVec2(ex - tx * 1.2 + rx * 2.5, ey - ty * 1.2 + ry * 2.5),
        ico_col
    )

    if hovered and opts.tooltip then
        imgui.BeginTooltip()
        imgui.TextUnformatted(opts.tooltip)
        imgui.EndTooltip()
    end

    return clicked
end

function M.button(id, size, label, opts)
    opts = opts or {}
    local dt = imgui.GetIO().DeltaTime
    local p = imgui.GetCursorScreenPos()
    local dl = imgui.GetWindowDrawList()
    local dat = get_anim("btn_" .. id)
    local ap = theme_anim.apple

    local clicked = imgui.InvisibleButton("##cbtn_" .. id, size)
    local hovered = imgui.IsItemHovered()
    local held = imgui.IsItemActive()

    dat.hover = M.damp(dat.hover, hovered and 1.0 or 0.0, 16.0, dt)
    dat.press = M.damp(dat.press, held and 1.0 or 0.0, 22.0, dt)

    local ar, ag, ab = M.get_accent()
    local def_bg = opts.bg or { 0.12, 0.15, 0.21, 0.95 }
    local ap_bg  = opts.bg or { 0.19, 0.19, 0.22, 0.92 }
    local base_col = {
        M.lerp(def_bg[1], ap_bg[1], ap),
        M.lerp(def_bg[2], ap_bg[2], ap),
        M.lerp(def_bg[3], ap_bg[3], ap),
        M.lerp(def_bg[4] or 0.95, ap_bg[4] or 0.92, ap)
    }

    local hov_col = opts.bg_hover or { math.min(1, ar + 0.05), math.min(1, ag + 0.05), math.min(1, ab + 0.05), 1.0 }
    local act_col = opts.bg_active or { math.max(0, base_col[1] - 0.06), math.max(0, base_col[2] - 0.06), math.max(0, base_col[3] - 0.06), 1.0 }

    local base_round = opts.rounding or M.lerp(7.0, 10.0, ap)
    local rounding = math.min(base_round, size.y * 0.5)
    local pad = dat.press * 1.4
    local p1 = imgui.ImVec2(p.x + pad, p.y + pad)
    local p2 = imgui.ImVec2(p.x + size.x - pad, p.y + size.y - pad)
    local a_mul = opts.alpha or 1.0

    local t_col = M.lerp_col32(base_col, hov_col, dat.hover, a_mul)
    if dat.press > 0.05 then
        local c_cur = {
            base_col[1] + (hov_col[1] - base_col[1]) * dat.hover,
            base_col[2] + (hov_col[2] - base_col[2]) * dat.hover,
            base_col[3] + (hov_col[3] - base_col[3]) * dat.hover,
            1.0
        }
        t_col = M.lerp_col32(c_cur, act_col, dat.press, a_mul)
    end
    dl:AddRectFilled(p1, p2, t_col, rounding)

    local border_a = M.lerp((opts.border_alpha or 0.20) + dat.hover * 0.45, 0.10 + dat.hover * 0.16, ap)
    local bcol = opts.border_col or (ap > 0.5 and { 1.0, 1.0, 1.0 } or { ar, ag, ab })
    dl:AddRect(p1, p2, M.col32(bcol[1], bcol[2], bcol[3], border_a * a_mul), rounding, nil, 1.0)
    if ap > 0.15 then
        dl:AddLine(
            imgui.ImVec2(p1.x + rounding, p1.y + 1),
            imgui.ImVec2(p2.x - rounding, p1.y + 1),
            M.col32(1.0, 1.0, 1.0, 0.10 * ap * a_mul),
            1.0
        )
    end

    local text_col = opts.text_col or { 0.96, 0.97, 1.00, 1.00 }
    local ts = imgui.CalcTextSize(label)
    local tx = p.x + (size.x - ts.x) * 0.5
    local ty = p.y + (size.y - ts.y) * 0.5
    dl:AddText(imgui.ImVec2(tx, ty), M.col32(text_col[1], text_col[2], text_col[3], (text_col[4] or 1.0) * a_mul), label)

    return clicked
end

function M.segmented(id, options, current_val, height)
    height = height or 30
    local dt = imgui.GetIO().DeltaTime
    local dl = imgui.GetWindowDrawList()
    local ap = theme_anim.apple
    local ar, ag, ab = M.get_accent()
    local start_p = imgui.GetCursorScreenPos()
    local avail_w = imgui.GetContentRegionAvail().x
    local n = #options
    local seg_w = avail_w / math.max(1, n)

    if not seg_anim[id] then
        seg_anim[id] = { x = start_p.x, w = seg_w }
    end
    local sa = seg_anim[id]

    local bg_r = M.lerp(7.0, 10.0, ap)
    local track_col = ap > 0.5 and M.col32(0.14, 0.14, 0.16, 0.95) or M.col32(0.09, 0.11, 0.16, 0.95)
    dl:AddRectFilled(start_p, imgui.ImVec2(start_p.x + avail_w, start_p.y + height), track_col, bg_r)
    dl:AddRect(start_p, imgui.ImVec2(start_p.x + avail_w, start_p.y + height), M.col32(1, 1, 1, M.lerp(0.06, 0.10, ap)), bg_r, nil, 1.0)

    local target_x = start_p.x
    local new_val = current_val
    for i, opt in ipairs(options) do
        local sx = start_p.x + (i - 1) * seg_w
        if opt.id == current_val then target_x = sx end
        imgui.SetCursorScreenPos(imgui.ImVec2(sx, start_p.y))
        if imgui.InvisibleButton("##seg_" .. id .. "_" .. opt.id, imgui.ImVec2(seg_w, height)) then
            new_val = opt.id
            target_x = sx
        end
    end

    sa.x = M.damp(sa.x, target_x, 18.0, dt)
    sa.w = M.damp(sa.w, seg_w, 18.0, dt)

    local pill_col = ap > 0.5 and M.col32(0.28, 0.28, 0.31, 1.0) or M.col32(ar, ag, ab, 0.88)
    dl:AddRectFilled(
        imgui.ImVec2(sa.x + 2, start_p.y + 2),
        imgui.ImVec2(sa.x + sa.w - 2, start_p.y + height - 2),
        pill_col,
        math.max(4.0, bg_r - 2.0)
    )

    for i, opt in ipairs(options) do
        local sx = start_p.x + (i - 1) * seg_w
        local ts = imgui.CalcTextSize(opt.label)
        local is_sel = (new_val == opt.id)
        local tc = is_sel and M.col32(1, 1, 1, 1) or M.col32(0.65, 0.68, 0.76, 1)
        dl:AddText(imgui.ImVec2(sx + (seg_w - ts.x) * 0.5, start_p.y + (height - ts.y) * 0.5), tc, opt.label)
    end

    imgui.SetCursorScreenPos(imgui.ImVec2(start_p.x, start_p.y + height))
    imgui.Dummy(imgui.ImVec2(avail_w, 2))
    return new_val ~= current_val, new_val
end

function M.toggle(id, label, value)
    local dt = imgui.GetIO().DeltaTime
    local p = imgui.GetCursorScreenPos()
    local dl = imgui.GetWindowDrawList()
    local ap = theme_anim.apple

    local w = M.lerp(38.0, 44.0, ap)
    local h = M.lerp(20.0, 24.0, ap)
    local r = h * 0.5
    local dat = get_anim("tog_" .. id, value and 1.0 or 0.0)

    local clicked = imgui.InvisibleButton("##ctog_" .. id, imgui.ImVec2(w, h))
    local hovered = imgui.IsItemHovered()
    local held = imgui.IsItemActive()
    if clicked then value = not value end

    dat.val   = M.damp(dat.val, value and 1.0 or 0.0, 16.0, dt)
    dat.hover = M.damp(dat.hover, hovered and 1.0 or 0.0, 14.0, dt)
    dat.press = M.damp(dat.press, held and 1.0 or 0.0, 20.0, dt)

    local ar, ag, ab = M.get_accent()
    local on_r = M.lerp(ar, 0.204, ap)
    local on_g = M.lerp(ag, 0.780, ap)
    local on_b = M.lerp(ab, 0.349, ap)

    local off_col = {
        M.lerp(0.18, 0.22, ap) + dat.hover * 0.04,
        M.lerp(0.21, 0.22, ap) + dat.hover * 0.04,
        M.lerp(0.28, 0.24, ap) + dat.hover * 0.04,
        1.0
    }
    local on_col = { on_r, on_g, on_b, 1.0 }

    dl:AddRectFilled(p, imgui.ImVec2(p.x + w, p.y + h), M.lerp_col32(off_col, on_col, dat.val), r)

    local knob_r = r - M.lerp(3.0, 2.5, ap)
    local stretch = dat.press * (ap * 3.5)
    local kx = M.lerp(p.x + r, p.x + w - r, dat.val)
    if ap > 0.2 then
        dl:AddCircleFilled(imgui.ImVec2(kx, p.y + r + 1.0), knob_r + 0.5, M.col32(0, 0, 0, 0.25 * ap), 20)
    end
    if stretch > 0.2 then
        local dir = dat.val > 0.5 and -stretch or stretch
        dl:AddRectFilled(
            imgui.ImVec2(math.min(kx, kx + dir) - knob_r, p.y + r - knob_r),
            imgui.ImVec2(math.max(kx, kx + dir) + knob_r, p.y + r + knob_r),
            M.col32(1, 1, 1, 1),
            knob_r
        )
    else
        dl:AddCircleFilled(imgui.ImVec2(kx, p.y + r), knob_r, M.col32(1, 1, 1, 1), 24)
    end

    if label and label ~= "" then
        imgui.SameLine(0, 10)
        local tp = imgui.GetCursorScreenPos()
        dl:AddText(imgui.ImVec2(tp.x, p.y + (h - imgui.GetTextLineHeight()) * 0.5), M.col32(0.93, 0.95, 0.99, 1.0), label)
        imgui.Dummy(imgui.ImVec2(imgui.CalcTextSize(label).x + 6, h))
    end
    return clicked, value
end

local function draw_custom_slider(id, label, val, min_v, max_v, fmt, is_int, step)
    local dt = imgui.GetIO().DeltaTime
    local dl = imgui.GetWindowDrawList()
    local ap = theme_anim.apple
    local ar, ag, ab = M.get_accent()
    local avail_w = imgui.GetContentRegionAvail().x

    local p = imgui.GetCursorScreenPos()
    local disp_val = (not is_int and math.abs(val) < 0.0001) and 0.0 or val
    local val_str = is_int and string.format(fmt or "%d", math.floor(disp_val + 0.5)) or string.format(fmt or "%.2f", disp_val)
    local lbl_ts = imgui.CalcTextSize(label)
    local val_ts = imgui.CalcTextSize(val_str)

    dl:AddText(imgui.ImVec2(p.x, p.y), M.col32(0.88, 0.91, 0.97, 1.0), label)
    dl:AddText(imgui.ImVec2(p.x + avail_w - val_ts.x, p.y), M.col32(ar, ag, ab, 1.0), val_str)

    local track_y = p.y + lbl_ts.y + 8.0
    local track_h = M.lerp(4.5, 4.0, ap)
    local pad_x = 9.0
    local track_x1 = p.x + pad_x
    local track_x2 = p.x + avail_w - pad_x
    local track_w = math.max(10.0, track_x2 - track_x1)

    imgui.SetCursorScreenPos(imgui.ImVec2(p.x, track_y - 9.0))
    imgui.InvisibleButton("##cslider_" .. id, imgui.ImVec2(avail_w, 20.0))
    local hovered = imgui.IsItemHovered()
    local active = imgui.IsItemActive()

    local dat = get_anim("sld_" .. id, (val - min_v) / math.max(0.0001, max_v - min_v))
    dat.hover = M.damp(dat.hover, (hovered or active) and 1.0 or 0.0, 15.0, dt)

    local changed = false
    if active then
        local mx = imgui.GetIO().MousePos.x
        local t = M.saturate((mx - track_x1) / track_w)
        local nv = min_v + (max_v - min_v) * t
        if step and step > 0 then
            nv = min_v + math.floor((nv - min_v) / step + 0.5) * step
            if nv < min_v then nv = min_v end
            if nv > max_v then nv = max_v end
        end
        if is_int then
            nv = math.floor(nv + 0.5)
        else
            nv = math.floor(nv * 1000 + 0.5) / 1000
            if math.abs(nv) < 0.0001 then nv = 0.0 end
        end
        if math.abs(nv - val) > 0.0001 then
            val = nv
            changed = true
        end
    end
    local released = (dat.was_active == true) and (not active)
    dat.was_active = active

    local target_t = M.saturate((val - min_v) / math.max(0.0001, max_v - min_v))
    dat.val = M.damp(dat.val, target_t, active and 35.0 or 18.0, dt)

    dl:AddRectFilled(
        imgui.ImVec2(track_x1, track_y - track_h * 0.5),
        imgui.ImVec2(track_x2, track_y + track_h * 0.5),
        M.col32(0.18, 0.20, 0.26, 0.95),
        track_h * 0.5
    )
    local fill_x = track_x1 + track_w * dat.val
    local fill_col = ap > 0.5 and M.col32(0.04, 0.52, 1.0, 1.0) or M.col32(ar, ag, ab, 1.0)
    if min_v < 0.0 and max_v > 0.0 then
        local zero_x = track_x1 + track_w * ((-min_v) / (max_v - min_v))
        dl:AddLine(
            imgui.ImVec2(zero_x, track_y - 5.0),
            imgui.ImVec2(zero_x, track_y + 5.0),
            M.col32(0.70, 0.75, 0.85, 0.45),
            1.4
        )
        local fx1, fx2 = math.min(zero_x, fill_x), math.max(zero_x, fill_x)
        if (fx2 - fx1) > 1.0 then
            dl:AddRectFilled(
                imgui.ImVec2(fx1, track_y - track_h * 0.5),
                imgui.ImVec2(fx2, track_y + track_h * 0.5),
                fill_col,
                track_h * 0.5
            )
        end
    elseif fill_x > track_x1 + 1.0 then
        dl:AddRectFilled(
            imgui.ImVec2(track_x1, track_y - track_h * 0.5),
            imgui.ImVec2(fill_x, track_y + track_h * 0.5),
            fill_col,
            track_h * 0.5
        )
    end

    local knob_r = M.lerp(6.5, 8.5, ap) + dat.hover * 1.6
    if ap > 0.2 then
        dl:AddCircleFilled(imgui.ImVec2(fill_x, track_y + 1.2), knob_r + 1.0, M.col32(0, 0, 0, 0.30 * ap), 24)
        dl:AddCircleFilled(imgui.ImVec2(fill_x, track_y), knob_r, M.col32(1, 1, 1, 1), 24)
    else
        dl:AddCircleFilled(imgui.ImVec2(fill_x, track_y), knob_r + 1.8, M.col32(ar, ag, ab, 0.30 + dat.hover * 0.35), 20)
        dl:AddCircleFilled(imgui.ImVec2(fill_x, track_y), knob_r, M.col32(0.95, 0.97, 1.0, 1.0), 20)
    end

    imgui.SetCursorScreenPos(imgui.ImVec2(p.x, track_y + 12.0))
    imgui.Dummy(imgui.ImVec2(avail_w, 2.0))
    return changed, val, released
end

function M.slider_float(id, label, val, min_v, max_v, fmt, step)
    return draw_custom_slider(id, label, val, min_v, max_v, fmt or "%.1f", false, step)
end

function M.slider_int(id, label, val, min_v, max_v, fmt, step)
    return draw_custom_slider(id, label, val, min_v, max_v, fmt or "%d", true, step)
end

function M.sidebar_nav(id, items, active_idx, width, item_h)
    item_h = item_h or 36
    local dt = imgui.GetIO().DeltaTime
    local dl = imgui.GetWindowDrawList()
    local ap = theme_anim.apple
    local ar, ag, ab = M.get_accent()
    local start_p = imgui.GetCursorScreenPos()

    if not tab_anim[id] then
        tab_anim[id] = { y = start_p.y }
    end
    local ta = tab_anim[id]
    local target_y = start_p.y
    local new_idx = active_idx

    local item_ys = {}
    for i, item in ipairs(items) do
        local iy = start_p.y + (i - 1) * (item_h + 4)
        item_ys[i] = iy
        imgui.SetCursorScreenPos(imgui.ImVec2(start_p.x, iy))
        local clicked = imgui.InvisibleButton("##vnav_" .. id .. "_" .. i, imgui.ImVec2(width, item_h))
        local hovered = imgui.IsItemHovered()
        if clicked then new_idx = i end

        local dat = get_anim("vnav_" .. id .. "_" .. i)
        dat.hover = M.damp(dat.hover, hovered and 1.0 or 0.0, 15.0, dt)
        dat.val   = M.damp(dat.val, (new_idx == i) and 1.0 or 0.0, 15.0, dt)
        if new_idx == i then target_y = iy end
    end

    ta.y = M.damp(ta.y, target_y, 17.0, dt)

    local r = M.lerp(7.0, 10.0, ap)
    local pill_col = ap > 0.5 and M.col32(ar, ag, ab, 0.24) or M.col32(ar, ag, ab, 0.18)
    dl:AddRectFilled(imgui.ImVec2(start_p.x, ta.y), imgui.ImVec2(start_p.x + width, ta.y + item_h), pill_col, r)
    if ap < 0.8 then
        dl:AddRectFilled(
            imgui.ImVec2(start_p.x + 2, ta.y + 7),
            imgui.ImVec2(start_p.x + 5, ta.y + item_h - 7),
            M.col32(ar, ag, ab, 1.0 - ap * 0.4),
            2.0
        )
    end

    for i, item in ipairs(items) do
        local iy = item_ys[i]
        local dat = get_anim("vnav_" .. id .. "_" .. i)
        if dat.hover > 0.02 and new_idx ~= i then
            dl:AddRectFilled(
                imgui.ImVec2(start_p.x, iy),
                imgui.ImVec2(start_p.x + width, iy + item_h),
                M.col32(1, 1, 1, 0.05 * dat.hover),
                r
            )
        end
        local icon_col = M.lerp_col32({ 0.56 + dat.hover * 0.25, 0.60 + dat.hover * 0.25, 0.68 + dat.hover * 0.22, 1.0 }, { ar, ag, ab, 1.0 }, dat.val)
        local txt_col  = M.lerp_col32({ 0.65 + dat.hover * 0.25, 0.69 + dat.hover * 0.25, 0.78 + dat.hover * 0.18, 1.0 }, { 1.0, 1.0, 1.0, 1.0 }, dat.val)
        M.draw_nav_icon(dl, item.icon, start_p.x + 18, iy + item_h * 0.5, icon_col)
        local ts = imgui.CalcTextSize(item.label)
        dl:AddText(imgui.ImVec2(start_p.x + 34, iy + (item_h - ts.y) * 0.5), txt_col, item.label)
    end

    imgui.SetCursorScreenPos(imgui.ImVec2(start_p.x, start_p.y + #items * (item_h + 4)))
    imgui.Dummy(imgui.ImVec2(width, 2))
    return new_idx
end

function M.side_tabs_group(id, labels, active_idx, width, item_h)
    item_h = item_h or 34
    width = width or imgui.GetContentRegionAvail().x
    local dt = imgui.GetIO().DeltaTime
    local dl = imgui.GetWindowDrawList()
    local ap = theme_anim.apple
    local ar, ag, ab = M.get_accent()
    local start_p = imgui.GetCursorScreenPos()

    local key = "side_" .. id
    if not tab_anim[key] then
        tab_anim[key] = { y = start_p.y + (active_idx - 1) * (item_h + 4) }
    end
    local ta = tab_anim[key]
    local target_y = start_p.y
    local new_idx = active_idx

    local item_ys = {}
    for i, lbl in ipairs(labels) do
        local iy = start_p.y + (i - 1) * (item_h + 4)
        item_ys[i] = iy
        imgui.SetCursorScreenPos(imgui.ImVec2(start_p.x, iy))
        local clicked = imgui.InvisibleButton("##stgrp_" .. id .. "_" .. i, imgui.ImVec2(width, item_h))
        local hovered = imgui.IsItemHovered()
        if clicked then new_idx = i end

        local dat = get_anim("stgrp_" .. id .. "_" .. i)
        dat.hover = M.damp(dat.hover, hovered and 1.0 or 0.0, 15.0, dt)
        dat.val   = M.damp(dat.val, (new_idx == i) and 1.0 or 0.0, 15.0, dt)
        if new_idx == i then target_y = iy end
    end

    ta.y = M.damp(ta.y, target_y, 17.0, dt)

    local r = M.lerp(6.0, 9.0, ap)
    local pill_col = ap > 0.5 and M.col32(ar, ag, ab, 0.24) or M.col32(ar, ag, ab, 0.18)
    dl:AddRectFilled(imgui.ImVec2(start_p.x, ta.y), imgui.ImVec2(start_p.x + width, ta.y + item_h), pill_col, r)
    if ap < 0.8 then
        dl:AddRectFilled(
            imgui.ImVec2(start_p.x + 2, ta.y + 6),
            imgui.ImVec2(start_p.x + 5, ta.y + item_h - 6),
            M.col32(ar, ag, ab, 1.0 - ap * 0.4),
            2.0
        )
    end

    for i, lbl in ipairs(labels) do
        local iy = item_ys[i]
        local dat = get_anim("stgrp_" .. id .. "_" .. i)
        if dat.hover > 0.02 and new_idx ~= i then
            dl:AddRectFilled(
                imgui.ImVec2(start_p.x, iy),
                imgui.ImVec2(start_p.x + width, iy + item_h),
                M.col32(1, 1, 1, 0.05 * dat.hover),
                r
            )
        end
        local ts = imgui.CalcTextSize(lbl)
        local tc = M.lerp_col32({ 0.65 + dat.hover * 0.25, 0.69 + dat.hover * 0.25, 0.78 + dat.hover * 0.18, 1.0 }, { 1.0, 1.0, 1.0, 1.0 }, dat.val)
        dl:AddText(imgui.ImVec2(start_p.x + 14, iy + (item_h - ts.y) * 0.5), tc, lbl)
    end

    imgui.SetCursorScreenPos(imgui.ImVec2(start_p.x, start_p.y + #labels * (item_h + 4)))
    imgui.Dummy(imgui.ImVec2(width, 2))
    return new_idx
end

function M.countdown_pause_button(id, width, height, label, remaining, total, is_paused, alpha)
    alpha = alpha or 1.0
    local dt = imgui.GetIO().DeltaTime
    local p = imgui.GetCursorScreenPos()
    local dl = imgui.GetWindowDrawList()
    local dat = get_anim("cdbtn_" .. id)

    local clicked = imgui.InvisibleButton("##cdbtn_" .. id, imgui.ImVec2(width, height))
    local hovered = imgui.IsItemHovered()
    local held = imgui.IsItemActive()

    dat.hover = M.damp(dat.hover, hovered and 1.0 or 0.0, 15.0, dt)
    dat.press = M.damp(dat.press, held and 1.0 or 0.0, 20.0, dt)

    local bg_norm = is_paused and { 0.24, 0.21, 0.12, 0.94 } or { 0.68, 0.46, 0.08, 0.94 }
    local bg_hov  = is_paused and { 0.34, 0.29, 0.15, 1.00 } or { 0.80, 0.55, 0.10, 1.00 }
    local bar_col = is_paused and { 0.55, 0.50, 0.28, 0.70 } or { 0.98, 0.76, 0.18, 1.00 }

    local pad = dat.press * 1.0
    local p1 = imgui.ImVec2(p.x + pad, p.y + pad)
    local p2 = imgui.ImVec2(p.x + width - pad, p.y + height - pad)
    local r = M.lerp(7.0, 10.0, theme_anim.apple)

    dl:AddRectFilled(p1, p2, M.lerp_col32(bg_norm, bg_hov, dat.hover, alpha), r)
    dl:AddRect(p1, p2, M.col32(0.98, 0.76, 0.18, (0.45 + dat.hover * 0.40) * alpha), r, nil, 1.0)

    local frac = total > 0.01 and M.saturate(remaining / total) or 0.0
    local bar_h = 4.0
    local bar_y1 = p2.y - bar_h - 1.0
    local bar_y2 = p2.y - 1.0
    dl:AddRectFilled(imgui.ImVec2(p1.x + 4, bar_y1), imgui.ImVec2(p2.x - 4, bar_y2), M.col32(0.08, 0.07, 0.04, 0.55 * alpha), 2.0)
    if frac > 0.005 then
        local usable_w = (p2.x - p1.x) - 8.0
        local fill_w = usable_w * frac
        dl:AddRectFilled(
            imgui.ImVec2(p1.x + 4, bar_y1),
            imgui.ImVec2(p1.x + 4 + fill_w, bar_y2),
            M.col32(bar_col[1], bar_col[2], bar_col[3], bar_col[4] * alpha),
            2.0
        )
    end

    local ts = imgui.CalcTextSize(label)
    local tx = p.x + (width - ts.x) * 0.5
    local ty = p.y + (height - bar_h - ts.y) * 0.5
    dl:AddText(imgui.ImVec2(tx, ty), M.col32(1.0, 0.97, 0.88, alpha), label)

    return clicked
end

function M.loading_bar(id, width, height, elapsed, alpha)
    alpha = alpha or 1.0
    if alpha <= 0.01 or height <= 1.0 then return end
    local p = imgui.GetCursorScreenPos()
    local dl = imgui.GetWindowDrawList()
    local ar, ag, ab = M.get_accent()
    local r = M.lerp(7.0, 10.0, theme_anim.apple)

    imgui.Dummy(imgui.ImVec2(width, height))
    local p2 = imgui.ImVec2(p.x + width, p.y + height)

    dl:AddRectFilled(p, p2, M.col32(0.09, 0.12, 0.18, 0.95 * alpha), r)
    dl:AddRect(p, p2, M.col32(ar, ag, ab, 0.55 * alpha), r, nil, 1.0)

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

    local dot_x0 = p.x + 16
    local dot_y0 = p.y + height * 0.5
    for i = 0, 2 do
        local phase = elapsed * 6.0 - i * 0.7
        local dy = math.sin(phase) * 3.0
        local da = 0.45 + 0.55 * ((math.sin(phase) + 1.0) * 0.5)
        dl:AddCircleFilled(imgui.ImVec2(dot_x0 + i * 9, dot_y0 + dy), 2.5, M.col32(ar, ag, ab, da * alpha), 12)
    end

    local dots = string.rep(".", (math.floor(elapsed * 2.5) % 3) + 1)
    local txt = "Обработка объявления" .. dots
    local ts = imgui.CalcTextSize(txt)
    dl:AddText(imgui.ImVec2(p.x + 48, p.y + (height - ts.y) * 0.5), M.col32(0.92, 0.95, 1.0, alpha), txt)

    local time_txt = string.format("%.1fs", elapsed)
    local tts = imgui.CalcTextSize(time_txt)
    dl:AddText(imgui.ImVec2(p2.x - tts.x - 14, p.y + (height - tts.y) * 0.5), M.col32(ar, ag, ab, alpha), time_txt)
end

function M.dot_label(text, rgba, filled, dot_rgba)
    local p = imgui.GetCursorScreenPos()
    local dl = imgui.GetWindowDrawList()
    local lh = imgui.GetTextLineHeight()
    local dc = dot_rgba or rgba
    local dr = 3.6
    local cx = p.x + dr + 1.0
    local cy = p.y + lh * 0.5

    if filled ~= false then
        dl:AddCircleFilled(imgui.ImVec2(cx, cy), dr, M.col32(dc[1], dc[2], dc[3], dc[4] or 1.0), 16)
    else
        dl:AddCircle(imgui.ImVec2(cx, cy), dr, M.col32(dc[1], dc[2], dc[3], dc[4] or 1.0), 16, 1.35)
    end

    local tx = p.x + dr * 2.0 + 8.0
    if text and text ~= "" then
        dl:AddText(imgui.ImVec2(tx, p.y), M.col32(rgba[1], rgba[2], rgba[3], rgba[4] or 1.0), text)
        local ts = imgui.CalcTextSize(text)
        imgui.Dummy(imgui.ImVec2(dr * 2.0 + 8.0 + ts.x, lh))
    else
        imgui.Dummy(imgui.ImVec2(dr * 2.0 + 2.0, lh))
    end
end

local scroll_anim = {}
local toast_queue = {}
local toast_seq = 0

function M.smooth_scroll(id, step_px)
    local io = imgui.GetIO()
    local dt = math.min(0.05, math.max(0.001, io.DeltaTime))
    local now = os.clock()
    local cur_y = imgui.GetScrollY()
    local max_y = imgui.GetScrollMaxY()
    local st = scroll_anim[id]

    if not st or (st.last_seen and (now - st.last_seen) > 0.35) then
        st = { cur = cur_y, target = cur_y, last_applied = cur_y, last_seen = now }
        scroll_anim[id] = st
    else
        st.last_seen = now
        if imgui.IsMouseDown(0) and st.last_applied ~= nil then
            local expected = math.max(0.0, math.min(max_y, st.last_applied))
            if math.abs(cur_y - expected) > 4.0 then
                st.cur = cur_y
                st.target = cur_y
            end
        end
    end

    if max_y > 0.5 then
        local hov_flags = (imgui.HoveredFlags and imgui.HoveredFlags.ChildWindows) or 1
        if imgui.IsWindowHovered(hov_flags) and math.abs(io.MouseWheel) > 0.001 then
            st.target = math.max(0.0, math.min(max_y, st.target - io.MouseWheel * (step_px or 88.0)))
        end
    else
        st.target = 0.0
    end

    st.target = math.max(0.0, math.min(max_y, st.target))
    st.cur = M.damp(st.cur, st.target, 14.0, dt)
    if math.abs(st.cur - st.target) < 0.25 then
        st.cur = st.target
    end
    st.cur = math.max(0.0, math.min(max_y, st.cur))
    imgui.SetScrollY(st.cur)
    st.last_applied = st.cur
end

function M.icon_trash_btn(id, size, opts)
    opts = opts or {}
    local dt = imgui.GetIO().DeltaTime
    local p = imgui.GetCursorScreenPos()
    local dl = imgui.GetWindowDrawList()
    local ap = theme_anim.apple
    local dat = get_anim("tbtn_" .. id)

    local clicked = imgui.InvisibleButton("##tbtn_" .. id, imgui.ImVec2(size, size))
    local hovered = imgui.IsItemHovered()
    local held = imgui.IsItemActive()
    local confirm = opts.confirm == true

    dat.hover = M.damp(dat.hover, hovered and 1.0 or 0.0, 16.0, dt)
    dat.press = M.damp(dat.press, held and 1.0 or 0.0, 22.0, dt)
    dat.val   = M.damp(dat.val or 0.0, confirm and 1.0 or 0.0, 14.0, dt)

    local pad = dat.press * 1.0
    local p1 = imgui.ImVec2(p.x + pad, p.y + pad)
    local p2 = imgui.ImVec2(p.x + size - pad, p.y + size - pad)
    local rad = M.lerp(6.0, 9.0, ap)
    local a_mul = opts.alpha or 1.0

    local bg_norm = ap > 0.5 and { 0.17, 0.17, 0.20, 0.92 } or { 0.14, 0.12, 0.16, 0.94 }
    local bg_hov = { 0.86, 0.26, 0.28, 0.28 + dat.val * 0.56 }
    local bg_t = math.max(dat.hover, dat.val)
    dl:AddRectFilled(p1, p2, M.lerp_col32(bg_norm, bg_hov, bg_t, a_mul), rad)

    local brd_a = M.lerp(0.24 + bg_t * 0.55, 0.12 + bg_t * 0.42, ap) * a_mul
    dl:AddRect(p1, p2, M.col32(0.92, 0.32, 0.34, brd_a), rad, nil, 1.0)

    local cx = p.x + size * 0.5
    local cy = p.y + size * 0.5
    local ico_col = M.lerp_col32({ 0.80, 0.72, 0.76, 0.92 }, { 1.0, 0.96, 0.96, 1.0 }, bg_t, a_mul)

    if confirm then
        local r = size * 0.22
        dl:AddLine(imgui.ImVec2(cx - r, cy + 0.5), imgui.ImVec2(cx - r * 0.2, cy + r * 0.8), ico_col, 1.75)
        dl:AddLine(imgui.ImVec2(cx - r * 0.2, cy + r * 0.8), imgui.ImVec2(cx + r * 1.1, cy - r * 0.7), ico_col, 1.75)
    else
        local w = size * 0.22
        local h = size * 0.26
        dl:AddLine(imgui.ImVec2(cx - w - 1.5, cy - h + 1.0), imgui.ImVec2(cx + w + 1.5, cy - h + 1.0), ico_col, 1.4)
        dl:AddLine(imgui.ImVec2(cx - w * 0.45, cy - h - 1.2), imgui.ImVec2(cx + w * 0.45, cy - h - 1.2), ico_col, 1.4)
        dl:AddRect(imgui.ImVec2(cx - w + 0.5, cy - h + 2.0), imgui.ImVec2(cx + w - 0.5, cy + h), ico_col, 1.5, nil, 1.3)
        dl:AddLine(imgui.ImVec2(cx - w * 0.32, cy - h * 0.15), imgui.ImVec2(cx - w * 0.32, cy + h * 0.65), ico_col, 1.1)
        dl:AddLine(imgui.ImVec2(cx + w * 0.32, cy - h * 0.15), imgui.ImVec2(cx + w * 0.32, cy + h * 0.65), ico_col, 1.1)
    end

    if hovered and opts.tooltip then
        imgui.BeginTooltip()
        imgui.TextUnformatted(opts.tooltip)
        imgui.EndTooltip()
    end

    return clicked
end

function M.back_button(id, width, height, label, opts)
    opts = opts or {}
    local w = width or 106
    local h = height or 30
    local dt = imgui.GetIO().DeltaTime
    local p = imgui.GetCursorScreenPos()
    local dl = imgui.GetWindowDrawList()
    local dat = get_anim("back_" .. id)
    local ap = theme_anim.apple
    local ar, ag, ab = M.get_accent()

    local clicked = imgui.InvisibleButton("##back_" .. id, imgui.ImVec2(w, h))
    local hovered = imgui.IsItemHovered()
    local held = imgui.IsItemActive()

    dat.hover = M.damp(dat.hover, hovered and 1.0 or 0.0, 16.0, dt)
    dat.press = M.damp(dat.press, held and 1.0 or 0.0, 22.0, dt)

    local pad = dat.press * 1.1
    local p1 = imgui.ImVec2(p.x + pad, p.y + pad)
    local p2 = imgui.ImVec2(p.x + w - pad, p.y + h - pad)
    local rad = math.min(M.lerp(7.0, 10.0, ap), h * 0.5)

    local bg_norm = ap > 0.5 and { 0.18, 0.18, 0.21, 0.92 } or { 0.11, 0.14, 0.20, 0.95 }
    local bg_hov  = { ar, ag, ab, 0.30 }
    dl:AddRectFilled(p1, p2, M.lerp_col32(bg_norm, bg_hov, dat.hover), rad)
    local brd_a = M.lerp(0.22 + dat.hover * 0.50, 0.10 + dat.hover * 0.20, ap)
    dl:AddRect(p1, p2, M.col32(ar, ag, ab, brd_a), rad, nil, 1.0)

    local shift_x = dat.hover * 2.0
    local cy = p.y + h * 0.5
    local ax = p.x + 15.0 - shift_x
    local txt_col = M.lerp_col32({ 0.86, 0.90, 0.96, 0.95 }, { 1.0, 1.0, 1.0, 1.0 }, dat.hover)
    dl:AddLine(imgui.ImVec2(ax, cy), imgui.ImVec2(ax + 9.0, cy), txt_col, 1.5)
    dl:AddLine(imgui.ImVec2(ax, cy), imgui.ImVec2(ax + 4.0, cy - 4.0), txt_col, 1.5)
    dl:AddLine(imgui.ImVec2(ax, cy), imgui.ImVec2(ax + 4.0, cy + 4.0), txt_col, 1.5)

    local lbl = label or "Назад"
    local ts = imgui.CalcTextSize(lbl)
    dl:AddText(imgui.ImVec2(p.x + 30.0, p.y + (h - ts.y) * 0.5), txt_col, lbl)
    return clicked
end

function M.draw_plugin_icon(dl, p1, p2, kind, opts)
    opts = opts or {}
    local ap = theme_anim.apple
    local ar, ag, ab = M.get_accent()
    local rad = M.lerp(9.0, 12.0, ap)

    if opts.tex then
        dl:AddRectFilled(p1, p2, M.col32(0.08, 0.10, 0.14, 0.90), rad)
        dl:AddImageRounded(opts.tex, p1, p2, imgui.ImVec2(0, 0), imgui.ImVec2(1, 1), M.col32(1, 1, 1, 1), rad, 15)
        dl:AddRect(p1, p2, M.col32(1.0, 1.0, 1.0, M.lerp(0.10, 0.14, ap)), rad, nil, 1.0)
        return
    end

    local cx = (p1.x + p2.x) * 0.5
    local cy = (p1.y + p2.y) * 0.5
    local bg = opts.bg or { ar, ag, ab, 0.18 }
    local brd = opts.border or { ar, ag, ab, M.lerp(0.42, 0.28, ap) }
    dl:AddRectFilled(p1, p2, M.col32(bg[1], bg[2], bg[3], bg[4] or 0.20), rad)
    dl:AddRect(p1, p2, M.col32(brd[1], brd[2], brd[3], brd[4] or 0.35), rad, nil, 1.0)

    local ic = opts.icon_col or { math.min(1, ar + 0.18), math.min(1, ag + 0.18), math.min(1, ab + 0.18), 1.0 }
    local col = M.col32(ic[1], ic[2], ic[3], ic[4] or 1.0)
    M.draw_nav_icon(dl, kind or "plugins", cx, cy, col)
end

function M.push_toast(title, text, opts)
    opts = opts or {}
    toast_seq = toast_seq + 1
    table.insert(toast_queue, {
        id = toast_seq,
        title = tostring(title or "NewsAI"),
        text = tostring(text or ""),
        kind = opts.kind or "info",
        duration = tonumber(opts.duration) or 5.5,
        created_at = os.clock(),
        alpha = 0.0,
        dismissed = false
    })
    while #toast_queue > 4 do
        table.remove(toast_queue, 1)
    end
end

function M.has_toasts()
    return #toast_queue > 0
end

function M.render_toasts(anchor_rect)
    if #toast_queue == 0 then return end
    local io = imgui.GetIO()
    local dt = math.min(0.05, math.max(0.001, io.DeltaTime))
    local sw, sh = io.DisplaySize.x, io.DisplaySize.y
    local ar, ag, ab = M.get_accent()
    local ap = theme_anim.apple
    local now = os.clock()

    local t_w = 348.0
    local lh = imgui.GetTextLineHeight()
    local wrap_w = t_w - 42.0

    local right_x = sw - 18.0
    local bottom_y = sh - 18.0
    if type(anchor_rect) == "table" and anchor_rect.open then
        right_x = math.min(sw - 14.0, (anchor_rect.x + anchor_rect.w) - 16.0)
        bottom_y = math.min(sh - 14.0, (anchor_rect.y + anchor_rect.h) - 16.0)
    end
    if type(anchor_rect) == "table" and anchor_rect.reserve_bottom then
        bottom_y = math.min(bottom_y, anchor_rect.reserve_bottom)
    end

    local no_bg = (imgui.WindowFlags and imgui.WindowFlags.NoBackground) or 128
    local flags = imgui.WindowFlags.NoTitleBar + imgui.WindowFlags.NoResize +
                  imgui.WindowFlags.NoMove + imgui.WindowFlags.NoScrollbar +
                  imgui.WindowFlags.NoFocusOnAppearing + no_bg

    local cursor_y = bottom_y
    local i = #toast_queue
    while i >= 1 do
        local t = toast_queue[i]
        local expired = t.dismissed or ((now - t.created_at) >= t.duration)
        t.alpha = M.damp(t.alpha, expired and 0.0 or 1.0, 12.0, dt)
        if expired and t.alpha <= 0.02 then
            table.remove(toast_queue, i)
        else
            local ts = imgui.CalcTextSize(t.text)
            local lines = math.max(1, math.ceil((ts.x + 12.0) / wrap_w))
            for _ in t.text:gmatch("\n") do lines = lines + 1 end
            local t_h = math.max(66.0, 38.0 + lines * (lh + 2.0))
            local pos_x = math.max(14.0, right_x - t_w)
            local slide = (1.0 - t.alpha) * 14.0
            local pos_y = math.max(14.0, cursor_y - t_h + slide)
            cursor_y = pos_y - 10.0

            imgui.SetNextWindowPos(imgui.ImVec2(pos_x, pos_y), imgui.Cond.Always)
            imgui.SetNextWindowSize(imgui.ImVec2(t_w, t_h), imgui.Cond.Always)

            imgui.PushStyleVarFloat(imgui.StyleVar.Alpha, t.alpha)
            imgui.PushStyleVarFloat(imgui.StyleVar.WindowBorderSize, 0.0)
            imgui.PushStyleVarVec2(imgui.StyleVar.WindowPadding, imgui.ImVec2(14, 10))
            imgui.PushStyleColor(imgui.Col.WindowBg, imgui.ImVec4(0, 0, 0, 0))

            if imgui.Begin("##NewsAIToast_" .. t.id, nil, flags) then
                local dl = imgui.GetWindowDrawList()
                local wp = imgui.GetWindowPos()
                local ws = imgui.GetWindowSize()

                local dot_rgb = { ar, ag, ab }
                if t.kind == "success" then
                    dot_rgb = { 0.22, 0.88, 0.50 }
                elseif t.kind == "warn" then
                    dot_rgb = { 0.94, 0.72, 0.30 }
                elseif t.kind == "error" then
                    dot_rgb = { 0.94, 0.34, 0.36 }
                end

                local rad = M.lerp(11.0, 15.0, ap)
                M.draw_smooth_box(
                    dl, wp, imgui.ImVec2(wp.x + ws.x, wp.y + ws.y),
                    rad,
                    ap > 0.5 and M.col32(0.11, 0.115, 0.135, 0.96) or M.col32(0.06, 0.075, 0.105, 0.96),
                    M.col32(dot_rgb[1], dot_rgb[2], dot_rgb[3], 0.48),
                    1.05,
                    dot_rgb,
                    0.18
                )

                dl:AddCircleFilled(imgui.ImVec2(wp.x + 18, wp.y + 18), 4.0, M.col32(dot_rgb[1], dot_rgb[2], dot_rgb[3], 0.98), 16)
                dl:AddText(imgui.ImVec2(wp.x + 28, wp.y + 11), M.col32(0.95, 0.96, 0.99, 1.0), t.title)

                imgui.SetCursorPos(imgui.ImVec2(ws.x - 30, 8))
                if M.icon_close_btn("toast_x_" .. t.id, 19, { circle = true }) then
                    t.dismissed = true
                end

                imgui.SetCursorPos(imgui.ImVec2(14, 31))
                imgui.PushTextWrapPos(t_w - 28)
                imgui.TextColored(imgui.ImVec4(0.76, 0.80, 0.88, 1.0), "%s", t.text)
                imgui.PopTextWrapPos()
            end
            imgui.End()
            imgui.PopStyleColor()
            imgui.PopStyleVar(3)
        end
        i = i - 1
    end
end

return M
