-- osc-simplified.lua
--
-- Minimal floating on-screen controller: one rounded box with previous /
-- skip back / play-pause / skip forward / next buttons, a seekbar and two
-- timecodes. Derived from mpv's built-in osc.lua with everything except the
-- "box" layout removed.
--
-- Options:  script-opts/osc-simplified.conf
-- Bindings: script-binding osc_simplified/visibility   cycle visibility modes
-- Messages: script-message-to osc_simplified osc-visibility <auto|always|never|cycle>
--           script-message-to osc_simplified osc-show
--           script-message-to osc_simplified osc-hide

local assdraw = require "mp.assdraw"
local msg     = require "mp.msg"
local utils   = require "mp.utils"

local user_opts = {
    enabled                = true,
    light_mode             = false,
    border                 = false,
    scale                  = 1,
    box_width              = 200,
    box_height             = 60,
    box_padding            = 8,
    box_radius             = 10,
    boxalpha               = 160,
    blur                   = true,
    blur_strength          = 12,
    seek_bar_height        = 8,
    seek_bar_radius        = 0,
    seek_bar_color_top     = "#000000",
    seek_bar_color_bottom  = "#131313",
    seek_bar_accent_fill   = true,
    seek_bar_fill_color    = "#2E7DE2",
    seek_bar_knob_radius   = 6,
    seek_bar_knob_color    = "#FBFBFB",
    seek_bar_knob_edge_color = "#878787",
    seek_bar_knob_light_top   = 7,
    seek_bar_knob_light_right = 7,
    seek_bar_knob_light_angle = 45,
    chapter_mark_gap       = 6,
    valign                 = 0.8,
    halign                 = 0,
    showwindowed           = true,
    showfullscreen         = true,
    visibility             = "auto",
    visibility_modes       = "never_auto_always",
    hidetimeout            = 500,
    fadeduration           = 200,
    fadein                 = true,
    deadzonesize           = 0.5,
    minmousemove           = 0,
    seekbarkeyframes       = true,
    scrollcontrols         = true,
    livemarkers            = true,
    timetotal              = false,
    remaining_playtime     = true,
    timems                 = false,
    unicodeminus           = false,
    tooltipborder          = 1,
    background_color       = "#111111",
    buttons_color          = "#FFFFFF",
    buttons_alpha          = 120,
    timecode_color         = "#FFFFFF",
    time_pos_color         = "#FFFFFF",
    time_pos_outline_color = "#000000",
    held_element_color     = "#999999",
    tick_delay             = 1 / 60,
    tick_delay_follow_display_fps = false,

    playlist_prev_mbtn_left_command  = "playlist-prev",
    playlist_prev_mbtn_mid_command   = "",
    playlist_prev_mbtn_right_command = "script-binding select/select-playlist; script-message-to osc_simplified osc-hide",
    playlist_next_mbtn_left_command  = "playlist-next",
    playlist_next_mbtn_mid_command   = "",
    playlist_next_mbtn_right_command = "script-binding select/select-playlist; script-message-to osc_simplified osc-hide",
    skip_backward_mbtn_left_command  = "add chapter -1",
    skip_backward_mbtn_mid_command   = "",
    skip_backward_mbtn_right_command = "seek -60",
    skip_forward_mbtn_left_command   = "add chapter 1",
    skip_forward_mbtn_mid_command    = "",
    skip_forward_mbtn_right_command  = "seek 60",
    play_pause_mbtn_left_command     = "cycle pause",
    play_pause_mbtn_mid_command      = "",
    play_pause_mbtn_right_command    = "",
}

local defaults = {}
for k, v in pairs(user_opts) do defaults[k] = v end

local on_options_changed  -- defined at the bottom
require("mp.options").read_options(user_opts, "osc-simplified",
    function(changed) on_options_changed(changed) end)
if not user_opts.enabled then return end

local ICON_FONT     = "IINAOSC"
local UNICODE_MINUS = "\226\136\146"  -- U+2212
local icons = {
    prev          = "\238\128\128",  -- U+E000
    skip_backward = "\238\128\129",  -- U+E001
    play          = "\238\128\130",  -- U+E002
    pause         = "\238\128\131",  -- U+E003
    skip_forward  = "\238\128\132",  -- U+E004
    next          = "\238\128\133",  -- U+E005
}

local osc_param = {   -- calculated by osc_init()
    playresy = 0,
    playresx = 0,
    display_aspect = 1,
    areas = {},
}

local tick_delay = 1 / 60
local osc_styles

local state = {
    showtime = nil,                 -- time of last mouse move
    touchtime = nil,                -- time of last touch event
    osc_visible = false,
    anistart = nil,                 -- time the fade animation started
    anitype = nil,                  -- "in" | "out" | nil
    animation = nil,                -- current fade alpha
    mouse_down_counter = 0,         -- for softrepeat
    active_element = nil,           -- index into elements[] of the held element
    active_event_source = nil,      -- mouse button that started the hold
    rightTC_trem = true,            -- right timecode shows remaining (true) or total time
    tc_ms = false,                  -- timecodes with milliseconds
    screen_sizeX = nil, screen_sizeY = nil,
    initREQ = false,
    last_mouseX = nil, last_mouseY = nil,
    last_touchX = -1, last_touchY = -1,
    mouse_in_window = false,
    fullscreen = false,
    tick_timer = nil,
    tick_last_time = 0,
    hide_timer = nil,
    idle = false,
    enabled = true,
    input_enabled = true,
    showhide_enabled = false,
    osd = mp.create_osd_overlay("ass-events"),
    blur_loaded = nil,              -- blur shader is in glsl-shaders (nil: not checked yet)
    blur_missing = false,           -- blur shader isn't installed
    blur_alpha = 0,                 -- blur opacity last sent
    chapter_list = {},
    chapter_marks = true,           -- leave room for chapter marks below the timeline
    visibility_modes = {},
}

--
-- Styles
--

local function ass_color(hex)  -- "#RRGGBB" -> "BBGGRR"
    return hex:sub(6, 7) .. hex:sub(4, 5) .. hex:sub(2, 3)
end

-- The Windows accent colour as "#RRGGBB", or nil if it can't be read.
local read_accent_color
do
    local ok, ffi = pcall(require, "ffi")
    local advapi = ok and ffi.os == "Windows" and pcall(ffi.cdef, [[
        long RegGetValueA(void *key, const char *subkey, const char *value, unsigned long flags,
                          unsigned long *type, void *data, unsigned long *size);
    ]]) and ffi.load("advapi32")
    read_accent_color = function()
        if not advapi then return nil end
        local HKEY_CURRENT_USER = ffi.cast("void *", ffi.cast("intptr_t", ffi.cast("int32_t", 0x80000001)))
        local RRF_RT_REG_DWORD = 0x10
        local value, size = ffi.new("unsigned long[1]"), ffi.new("unsigned long[1]", 4)
        if advapi.RegGetValueA(HKEY_CURRENT_USER, "Software\\Microsoft\\Windows\\DWM", "AccentColor",
                               RRF_RT_REG_DWORD, nil, value, size) ~= 0 then
            return nil
        end
        local abgr = tonumber(value[0])
        return string.format("#%02X%02X%02X", abgr % 256, math.floor(abgr / 256) % 256,
                             math.floor(abgr / 65536) % 256)
    end
end

local function set_osc_styles()
    state.fill_color = user_opts.seek_bar_accent_fill and read_accent_color() or user_opts.seek_bar_fill_color

    local light    = user_opts.light_mode
    local buttons  = light and "000000" or ass_color(user_opts.buttons_color)
    local timecode = light and "000000" or ass_color(user_opts.timecode_color)
    local bg       = light and "FFFFFF" or ass_color(user_opts.background_color)
    local outline  = light and "000000" or "FFFFFF"

    osc_styles = {
        bigButtons  = string.format("{\\blur0\\bord0\\1c&H%s\\3c&HFFFFFF\\fs%d\\fn%s}",
                                    buttons, light and 20 or 18, ICON_FONT),
        timecodes   = string.format("{\\blur0\\bord0\\1c&H%s\\3c&HFFFFFF\\fs9}", timecode),
        box         = string.format("{\\rDefault\\blur0\\bord%d\\1c&H%s\\3c&H%s}",
                                    user_opts.border and 2 or 0, bg, outline),
        timePosBar  = string.format("{\\blur0\\bord%s\\1c&H%s\\3c&H%s\\fs8}", user_opts.tooltipborder,
                                    ass_color(user_opts.time_pos_color),
                                    ass_color(user_opts.time_pos_outline_color)),
        elementDown = "{\\1c&H" .. ass_color(user_opts.held_element_color) .. "}",
    }
end

--
-- Helpers
--

local function kill_animation()
    state.anistart, state.animation, state.anitype = nil, nil, nil
end

--
-- Background blur
--
-- shaders/osc-blur.glsl blurs the video behind the box. It gets the box's geometry and fade here,
-- right before each update of the overlay, so the two change together.
--

local BLUR_SHADER = "~~/shaders/osc-blur.glsl"
local BLUR_BORDER = 2       -- \bord of the box style, in virtual coordinates
local BLUR_TEXEL_SIGMA = 4  -- blur strength in the shrunken texture; the shader samples 3 sigma

-- Adds the shader to the ones in use (again, if something else has reset the list).
local function blur_load()
    if state.blur_loaded == nil then
        local path = mp.command_native({"expand-path", BLUR_SHADER})
        state.blur_loaded = false
        state.blur_missing = utils.file_info(path) == nil
        if state.blur_missing then msg.warn("No background blur: " .. path .. " is missing") end
    end
    if not state.blur_loaded and not state.blur_missing then
        mp.commandv("change-list", "glsl-shaders", "append", BLUR_SHADER)
        state.blur_loaded = true
    end
    return state.blur_loaded
end

-- keeps parameters the user set for other shaders
local function blur_set_geometry(params)
    local opts = mp.get_property_native("glsl-shader-opts") or {}
    local changed = false
    for k, v in pairs(params) do
        k, v = "osc-blur/" .. k, string.format("%.4f", v)
        if opts[k] ~= v then opts[k], changed = v, true end
    end
    if changed then mp.set_property_native("glsl-shader-opts", opts) end
end

-- Returns the opacity the blur should have, after updating its geometry.
local function blur_update(visible)
    -- shader parameters need vo=gpu-next
    if not visible or not user_opts.blur or user_opts.boxalpha <= 0 or user_opts.blur_strength <= 0
       or mp.get_property("current-vo") ~= "gpu-next" then
        return 0
    end

    local box = osc_param.box
    local dim = mp.get_property_native("osd-dimensions")
    local fade = 1 - (state.animation or 0) / 255
    if not box or not dim or dim.w <= 0 or dim.h <= 0 then return 0 end

    -- box in window pixels, including its border
    -- (the overlay's resolution is cut to whole numbers when it's drawn)
    local sx, sy = dim.w / math.floor(osc_param.playresx), dim.h / math.floor(osc_param.playresy)
    local b = user_opts.border and BLUR_BORDER or 0
    local w, h = (box.x2 - box.x1 + 2 * b) * sx, (box.y2 - box.y1 + 2 * b) * sy
    -- relative to the visible part of the video
    local ml, mt = math.max(dim.ml, 0), math.max(dim.mt, 0)
    local mr, mb = math.max(dim.mr, 0), math.max(dim.mb, 0)
    local x, y = (box.x1 - b) * sx - ml, (box.y1 - b) * sy - mt
    local vw, vh = dim.w - ml - mr, dim.h - mt - mb
    local bar_x, bar_y = ml + mr > 0 and 1 or 0, mt + mb > 0 and 1 or 0

    -- a rotated video is only turned (not yet mirrored into place) where the shader runs
    local rotate = mp.get_property_number("video-out-params/rotate", 0) % 360
    if rotate == 90 or rotate == 180 then x = vw - x - w end
    if rotate == 270 or rotate == 180 then y = vh - y - h end

    local sigma = math.max(user_opts.blur_strength * sy, 0.5)
    local shrink = math.max(sigma / BLUR_TEXEL_SIGMA, 1)
    local pad = 3 * sigma
    blur_set_geometry({
        ob_vw = vw, ob_vh = vh, ob_x = x, ob_y = y, ob_w = w, ob_h = h,
        ob_radius = math.min(box.radius > 0 and (box.radius + b) * sy or 0, w / 2, h / 2),
        ob_sigma = sigma / shrink, ob_pad = pad,
        ob_tw = math.ceil((w + 2 * pad) / shrink), ob_th = math.ceil((h + 2 * pad) / shrink),
        ob_bar_x = bar_x, ob_bar_y = bar_y,
    })
    return blur_load() and fade or 0
end

-- Doesn't wait for the change to be made, so that the overlay update sent right after this is carried
-- out together with it and no frame shows one without the other.
local function blur_set_alpha(alpha)
    if alpha == state.blur_alpha then return end
    state.blur_alpha = alpha
    mp.command_native_async({"change-list", "glsl-shader-opts", "append",
                             string.format("osc-blur/ob_alpha=%.4f", alpha)}, function() end)
end

local function set_osd(res_x, res_y, text, z)
    -- also when the box itself is unchanged: the video behind it may have moved
    blur_set_alpha(blur_update(text ~= ""))
    local osd = state.osd
    if osd.res_x == res_x and osd.res_y == res_y and osd.data == text then return end
    osd.res_x, osd.res_y, osd.data, osd.z = res_x, res_y, text, z
    osd:update()
end

-- scale factor between real and virtual ASS coordinates
local function get_virt_scale_factor()
    local w, h = mp.get_osd_size()
    if w <= 0 or h <= 0 then return 0, 0 end
    return osc_param.playresx / w, osc_param.playresy / h
end

local function recently_touched()
    return state.touchtime ~= nil and state.touchtime + 1 >= mp.get_time()
end

-- mouse position in virtual ASS coordinates
local function get_virt_mouse_pos()
    local sx, sy = get_virt_scale_factor()
    if recently_touched() then
        return state.last_touchX * sx, state.last_touchY * sy
    elseif state.mouse_in_window then
        local x, y = mp.get_mouse_pos()
        return x * sx, y * sy
    end
    return -1, -1
end

local function set_virt_mouse_area(x0, y0, x1, y1, name)
    local sx, sy = get_virt_scale_factor()
    mp.set_mouse_area(x0 / sx, y0 / sy, x1 / sx, y1 / sy, name)
end

-- linear map of val from [x0, x1] to [y0, y1]
local function scale_value(x0, x1, y0, y1, val)
    return y0 + (val - x0) * (y1 - y0) / (x1 - x0)
end

local function limit_range(min, max, val)
    return math.max(min, math.min(max, val))
end

-- hitbox (top-left, bottom-right) of a w*h box positioned at x,y with ASS alignment an
local function get_hitbox_coords(x, y, an, w, h)
    local col = (an - 1) % 3              -- 0 left, 1 centre, 2 right
    local row = math.floor((an - 1) / 3)  -- 0 bottom, 1 middle, 2 top
    local x1 = x - w * col / 2
    local y1 = y - h * (2 - row) / 2
    return x1, y1, x1 + w, y1 + h
end

local function mouse_hit_coords(x1, y1, x2, y2)
    local mx, my = get_virt_mouse_pos()
    return mx >= x1 and mx <= x2 and my >= y1 and my <= y2
end

local function mouse_hit(element)
    local hb = element.hitbox
    return mouse_hit_coords(hb.x1, hb.y1, hb.x2, hb.y2)
end

-- slider value -> element x
local function get_slider_ele_pos_for(element, val)
    local s = element.slider
    return limit_range(s.min.ele_pos, s.max.ele_pos,
        scale_value(s.min.value, s.max.value, s.min.ele_pos, s.max.ele_pos, val))
end

-- slider value under the mouse
local function get_slider_value(element)
    local s = element.slider
    return limit_range(s.min.value, s.max.value,
        scale_value(s.min.glob_pos, s.max.glob_pos, s.min.value, s.max.value, get_virt_mouse_pos()))
end

-- position an object of size obj inside frame; align -1 .. +1
local function get_align(align, frame, obj, margin)
    return (frame / 2) + (((frame / 2) - margin - (obj / 2)) * align)
end

local function mult_alpha(a, b)
    return 255 - (1 - a / 255) * (1 - b / 255) * 255
end

local function add_area(name, x1, y1, x2, y2)
    osc_param.areas[name] = osc_param.areas[name] or {}
    table.insert(osc_param.areas[name], {x1 = x1, y1 = y1, x2 = x2, y2 = y2})
end

local function ass_append_alpha(ass, alpha)
    local ar = {}
    for i = 1, 4 do
        ar[i] = state.animation and mult_alpha(alpha[i], state.animation) or alpha[i]
    end
    ass:append(string.format("{\\1a&H%X&\\2a&H%X&\\3a&H%X&\\4a&H%X&}", ar[1], ar[2], ar[3], ar[4]))
end

local function get_hidetimeout()
    return user_opts.visibility == "always" and -1 or user_opts.hidetimeout
end

local function get_touchtimeout()
    if state.touchtime == nil then return 0 end
    return state.touchtime + (get_hidetimeout() / 1000) - mp.get_time()
end

local tick
-- Request a (rate-limited) tick, which re-renders the OSC.
local function request_tick()
    if state.tick_timer == nil then
        state.tick_timer = mp.add_timeout(0, tick)
    end
    if not state.tick_timer:is_enabled() then
        state.tick_timer.timeout = math.max(0, tick_delay - (mp.get_time() - state.tick_last_time))
        state.tick_timer:resume()
    end
end

local function request_init()
    state.initREQ = true
    request_tick()
end

-- request_init() plus an immediate update
local function request_init_resize()
    request_init()
    state.tick_timer:kill()
    state.tick_timer.timeout = 0
    state.tick_timer:resume()
end

local function render_wipe()
    blur_set_alpha(0)
    state.osd.data = ""  -- lets set_osd update immediately on re-enable
    state.osd:remove()
end

--
-- Timeline
--
-- ASS has no gradients, so the bar and the knob are drawn as one shape per colour. They're laid out on
-- whole screen pixels: shapes that meet between pixels would leave faint seams, and overlapping ones
-- would show through each other while fading. Neighbours only overlap by a sliver, because libass draws
-- shapes up to 1/16 pixel too small on each side.
--

local NO_MARKS_SHRINK = 5  -- how much lower the box is without chapter marks, in virtual units
local PIXELS_PER_UNIT = 2  -- screen pixels per virtual unit at scale 1; options in pixels refer to this
local DRAW_SCALE      = 16 -- precision of the drawings: 1/16 pixel (\p5)
local OVERLAP         = 1 / 8 -- pixels
local KNOB_COLORS     = 32 -- number of colours in the knob's gradient

local function round(x) return math.floor(x + 0.5) end

local function hex_to_rgb(hex)
    return tonumber(hex:sub(2, 3), 16), tonumber(hex:sub(4, 5), 16), tonumber(hex:sub(6, 7), 16)
end

-- colour at t (0..1) between two "#RRGGBB", as "BBGGRR"
local function mix_color(from, to, t)
    local r1, g1, b1 = hex_to_rgb(from)
    local r2, g2, b2 = hex_to_rgb(to)
    return string.format("%02X%02X%02X", round(b1 + (b2 - b1) * t), round(g1 + (g2 - g1) * t),
                         round(r1 + (r2 - r1) * t))
end

-- clockwise outline of a w*h rectangle with rounded corners
local function rounded_outline(w, h, radius)
    local points, steps = {}, radius > 0 and 16 or 0
    for corner, c in ipairs({{w - radius, radius}, {w - radius, h - radius}, {radius, h - radius}, {radius, radius}}) do
        for i = 0, steps do
            local a = math.pi / 2 * (corner - 2 + (steps > 0 and i / steps or 0))
            points[#points + 1] = {c[1] + radius * math.cos(a), c[2] + radius * math.sin(a)}
        end
    end
    return points
end

-- the part of a convex outline where sign * coordinate <= sign * limit (axis 1: x, 2: y)
local function cut(points, axis, sign, limit)
    local out = {}
    local a = points[#points]
    for _, b in ipairs(points) do
        local da, db = sign * (a[axis] - limit), sign * (b[axis] - limit)
        if (da < 0 and db > 0) or (da > 0 and db < 0) then
            local t = da / (da - db)
            out[#out + 1] = {a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t}
        end
        if db <= 0 then out[#out + 1] = b end
        a = b
    end
    return out
end

local function cut_to_rect(points, x0, y0, x1, y1)
    for _, edge in ipairs({{1, -1, x0}, {1, 1, x1}, {2, -1, y0}, {2, 1, y1}}) do
        points = cut(points, edge[1], edge[2], edge[3])
        if #points < 3 then return nil end
    end
    return points
end

local function draw_outline(points)
    local out = {}
    for i, p in ipairs(points) do
        out[i] = string.format("%s%d %d", i == 1 and "m " or i == 2 and "l " or "",
                               round(p[1] * DRAW_SCALE), round(p[2] * DRAW_SCALE))
    end
    return table.concat(out, " ")
end

-- Shapes ({color, drawing}) of the bar: solid up to split, a gradient from top to bottom after it.
local function bar_shapes(w, h, radius, split)
    local outline, shapes = rounded_outline(w, h, radius), {}
    local done = split > 0 and cut_to_rect(outline, 0, 0, split, h)
    if done then shapes[1] = {color = ass_color(state.fill_color), draw_outline(done)} end
    for y = 0, h - 1 do
        local row = cut_to_rect(outline, split, y - OVERLAP, w, y + 1 + OVERLAP)
        if row then
            shapes[#shapes + 1] = {draw_outline(row), color = mix_color(user_opts.seek_bar_color_top,
                user_opts.seek_bar_color_bottom, h > 1 and y / (h - 1) or 0)}
        end
    end
    return shapes
end

-- Shapes of the knob: a radial gradient that starts at the light spot and reaches the edge colour
-- where a line from there, going down and to the left at the given angle, leaves the knob.
local function knob_shapes(d, unit)
    local r = d / 2
    local lx = d - user_opts.seek_bar_knob_light_right * unit
    local ly = user_opts.seek_bar_knob_light_top * unit
    local angle = math.rad(user_opts.seek_bar_knob_light_angle)
    local dx, dy = -math.cos(angle), math.sin(angle)
    local ox, oy = lx - r, ly - r
    local along = ox * dx + oy * dy
    local reach = -along + math.sqrt(math.max(along * along - (ox * ox + oy * oy) + r * r, 0))
    if reach <= 0 then reach = d end

    local function level_at(x, y)
        local dist = math.sqrt((x + 0.5 - lx) ^ 2 + (y + 0.5 - ly) ^ 2)
        return round(math.min(dist / reach, 1) * (KNOB_COLORS - 1))
    end

    local outline, levels = rounded_outline(d, d, r), {}
    for y = 0, d - 1 do
        local x = 0
        while x < d do
            local level, start = level_at(x, y), x
            repeat x = x + 1 until x >= d or level_at(x, y) ~= level
            local run = cut_to_rect(outline, start - OVERLAP, y - OVERLAP, x + OVERLAP, y + 1 + OVERLAP)
            if run then
                levels[level] = levels[level] or {}
                table.insert(levels[level], draw_outline(run))
            end
        end
    end

    local shapes = {}
    for level, drawings in pairs(levels) do
        shapes[#shapes + 1] = {table.concat(drawings, " "), color = mix_color(user_opts.seek_bar_knob_color,
            user_opts.seek_bar_knob_edge_color, level / (KNOB_COLORS - 1))}
    end
    return shapes
end

local timeline_cache = {}
-- result of make(...), kept until the arguments or the options change
local function cached_shapes(name, make, ...)
    local key = table.concat({...}, " ")
    local entry = timeline_cache[name]
    if not entry or entry.key ~= key then
        entry = {key = key, shapes = make(...)}
        timeline_cache[name] = entry
    end
    return entry.shapes
end

-- knob_x: position of the knob along the bar in virtual units, nil for none
local function render_timeline(element, knob_x, ass)
    local w, h = mp.get_osd_size()
    if w <= 0 or h <= 0 then return end
    local geo = element.layout.geometry
    -- (the overlay's resolution is cut to whole numbers when it's drawn)
    local sx, sy = w / math.floor(osc_param.playresx), h / math.floor(osc_param.playresy)
    local unit = sy / PIXELS_PER_UNIT

    local function add(shapes, x, y)
        for _, shape in ipairs(shapes) do
            ass:new_event()
            ass:append(string.format("{\\pos(%.5f,%.5f)\\an7\\blur0\\bord0\\fscx%.6f\\fscy%.6f\\1c&H%s&}",
                                     x / sx, y / sy, 100 / sx, 100 / sy, shape.color))
            ass_append_alpha(ass, element.layout.alpha)
            ass:append("{\\p5}" .. shape[1] .. "{\\p0}")
        end
    end

    local bar_x, bar_w = round(element.hitbox.x1 * sx), round(geo.w * sx)
    local bar_h = math.max(1, round(user_opts.seek_bar_height * unit))
    local bar_y = round(geo.y * sy - bar_h / 2)
    local knob_mid = knob_x and round(knob_x * sx)
    add(cached_shapes("bar", bar_shapes, bar_w, bar_h, math.min(user_opts.seek_bar_radius * sy, bar_h / 2),
                      knob_mid or 0), bar_x, bar_y)

    if knob_mid then
        local d = math.max(2, round(2 * user_opts.seek_bar_knob_radius * sy))
        if (d - bar_h) % 2 ~= 0 then d = d + 1 end  -- so that it can be centred on the bar
        add(cached_shapes("knob", knob_shapes, d, unit), bar_x + knob_mid - math.floor(d / 2), bar_y + (bar_h - d) / 2)
    end
end

--
-- Elements
--

local elements = {}

local function prepare_elements()
    -- drop elements without layout or invisible, then sort by layer
    local visible = {}
    for _, element in pairs(elements) do
        if element.layout and element.visible then
            table.insert(visible, element)
        end
    end
    table.sort(visible, function(a, b) return a.layout.layer < b.layout.layer end)
    elements = visible

    for _, element in ipairs(elements) do
        local geo = element.layout.geometry
        local x1, y1, x2, y2 = get_hitbox_coords(geo.x, geo.y, geo.an, geo.w, geo.h)

        -- make the thin seekbar grabbable over the full height of its knob
        if element.type == "slider" then
            local mid_y = (y1 + y2) / 2
            y1 = mid_y - user_opts.seek_bar_knob_radius
            y2 = mid_y + user_opts.seek_bar_knob_radius
        end
        element.hitbox = {x1 = x1, y1 = y1, x2 = x2, y2 = y2}

        local style_ass = assdraw.ass_new()
        style_ass:append("{}")  -- makes new_event insert a line break
        style_ass:new_event()
        if element.type == "slider" then
            -- the chapter marks; the bar and knob are drawn by render_slider
            style_ass:pos(x1, geo.y)
            style_ass:an(7)
        else
            style_ass:pos(geo.x, geo.y)
            style_ass:an(geo.an)
        end
        style_ass:append(element.layout.style)
        element.style_ass = style_ass

        local static_ass = assdraw.ass_new()
        if element.type == "box" then
            static_ass:draw_start()
            static_ass:round_rect_cw(0, 0, geo.w, geo.h, element.layout.box.radius)
            static_ass:draw_stop()

        elseif element.type == "slider" then
            local lo = element.layout.slider
            local s  = element.slider
            s.min.ele_pos  = geo.h / 2
            s.max.ele_pos  = geo.w - (geo.h / 2)
            s.min.glob_pos = x1 + s.min.ele_pos
            s.max.glob_pos = x1 + s.max.ele_pos

            -- a diamond below the bar for each chapter
            static_ass:draw_start()
            local top = (user_opts.seek_bar_height / 2 + user_opts.chapter_mark_gap) / PIXELS_PER_UNIT
            local half = lo.mark_size / 2
            for _, marker in ipairs(s.markerF()) do
                if marker > s.min.value and marker < s.max.value then
                    local mx = get_slider_ele_pos_for(element, marker)
                    static_ass:move_to(mx, top)
                    static_ass:line_to(mx + half, top + half)
                    static_ass:line_to(mx, top + 2 * half)
                    static_ass:line_to(mx - half, top + half)
                end
            end
            static_ass:draw_stop()
        end
        element.static_ass = static_ass

        -- disabled elements are dimmed and don't respond to input
        if not element.enabled then
            element.layout.alpha[1] = mult_alpha(element.layout.alpha[1], 136)
            element.eventresponder = nil
        end
    end
end

local function render_slider(element, elem_ass)
    local lo  = element.layout.slider
    local geo = element.layout.geometry
    local s   = element.slider

    local pos = s.posF()
    render_timeline(element, pos and get_slider_ele_pos_for(element, pos), elem_ass)

    -- hover tooltip, anchored left/right of the cursor depending on the side
    if mouse_hit(element) then
        local value = get_slider_value(element)
        local tx = get_virt_mouse_pos()
        local an
        if value > (s.min.value + s.max.value) / 2 then
            an, tx = 9, tx - 5
        else
            an, tx = 7, tx + 10
        end
        -- just below the bar, or above it when the timecodes are too close
        local ty = user_opts.seek_bar_height / 2 / PIXELS_PER_UNIT
        if not state.chapter_marks then an, ty = an - 6, -ty end
        elem_ass:new_event()
        elem_ass:pos(tx, geo.y + ty)
        elem_ass:an(an)
        elem_ass:append(lo.tooltip_style)
        ass_append_alpha(elem_ass, lo.alpha)
        elem_ass:append(s.tooltipF(value))
    end
end

local function render_elements(master_ass)
    for n, element in ipairs(elements) do
        local style_ass = assdraw.ass_new()
        style_ass:merge(element.style_ass)
        -- a slider's own style is only used for the chapter marks
        ass_append_alpha(style_ass, element.type == "slider" and element.layout.slider.mark_alpha
                                    or element.layout.alpha)

        if element.eventresponder and state.active_element == n then
            if element.eventresponder.render then
                element.eventresponder.render(element)
            end
            if mouse_hit(element) then
                if element.styledown then
                    style_ass:append(osc_styles.elementDown)
                end
                -- held buttons repeat their down action
                if element.softrepeat and state.mouse_down_counter >= 15
                   and state.mouse_down_counter % 5 == 0 then
                    local action = element.eventresponder[state.active_event_source .. "_down"]
                    if action then action(element) end
                end
                state.mouse_down_counter = state.mouse_down_counter + 1
            end
        end

        local elem_ass = assdraw.ass_new()
        elem_ass:merge(style_ass)
        if element.type ~= "button" then
            elem_ass:merge(element.static_ass)
        end

        if element.type == "slider" then
            render_slider(element, elem_ass)
        elseif element.type == "button" then
            local content = element.content
            if type(content) == "function" then content = content() end
            elem_ass:append(content or "")
        end

        master_ass:merge(elem_ass)
    end
end

--
-- Initialisation and layout
--

local function new_element(name, type)
    local element = {
        type = type,
        eventresponder = {},
        visible = true,
        enabled = true,
        softrepeat = false,
        styledown = (type == "button"),
        state = {},
    }
    if type == "slider" then
        element.slider = {min = {value = 0}, max = {value = 100}}
    end
    elements[name] = element
    return element
end

local function add_layout(name)
    local element = elements[name]
    local lo = {layer = 50, alpha = {0, 255, 255, 255}}
    if element.type == "slider" then
        lo.slider = {mark_size = 4, mark_alpha = lo.alpha, tooltip_style = "", alpha = {0, 255, 88, 255}}
    elseif element.type == "box" then
        lo.box = {radius = 0}
    end
    element.layout = lo
    return lo
end

-- Whether the timeline has chapter marks. Keeps its last value while no file is loaded, so that the
-- box doesn't change size and back between two files with chapters.
local function update_chapter_marks()
    if mp.get_property_number("track-list/count", 0) == 0 then return end
    local duration = mp.get_property_number("duration", 0)
    state.chapter_marks = false
    for _, chapter in ipairs(state.chapter_list) do
        -- one at the very start, often the only one, isn't marked
        if chapter.time > 0 and (duration <= 0 or chapter.time < duration) then
            state.chapter_marks = true
        end
    end
end

local function box_layout()
    local box_w, box_h, pad = user_opts.box_width, user_opts.box_height, user_opts.box_padding

    -- make sure the OSC fits into the window
    if osc_param.playresx < box_w + 2 * pad then
        osc_param.playresy = (box_w + 2 * pad) / osc_param.display_aspect
        osc_param.playresx = osc_param.playresy * osc_param.display_aspect
    end

    local posX = math.floor(get_align(user_opts.halign, osc_param.playresx, box_w, 0))
    local posY = math.floor(get_align(user_opts.valign, osc_param.playresy, box_h, 0)) - 30
    -- without chapter marks, close the gap they would be in; everything above it stays where it is
    local shrink = state.chapter_marks and 0 or NO_MARKS_SHRINK
    box_h, posY = box_h - shrink, posY - shrink / 2
    local offX = (box_w - 2 * pad) / 2
    local offY = (box_h - 2 * pad) / 2

    osc_param.areas = {}
    local x1, y1, x2, y2 = get_hitbox_coords(posX, posY, 5, box_w, box_h)
    osc_param.box = {x1 = x1, y1 = y1, x2 = x2, y2 = y2, radius = user_opts.box_radius}
    add_area("input", x1, y1, x2, y2)

    -- show/hide area: from the deadzone edge to the window edge the box is on
    local y0, y1
    if user_opts.valign > 0 then
        y0 = get_align(-1 + 2 * user_opts.deadzonesize, posY - box_h / 2, 0, 0)
        y1 = osc_param.playresy
    else
        y0 = 0
        y1 = (posY + box_h / 2) + get_align(1 - 2 * user_opts.deadzonesize,
            osc_param.playresy - (posY + box_h / 2), 0, 0)
    end
    add_area("showhide", 0, y0, osc_param.playresx, y1)

    new_element("bgbox", "box")
    local lo = add_layout("bgbox")
    lo.geometry = {x = posX, y = posY, an = 5, w = box_w, h = box_h}
    lo.layer = 10
    lo.style = osc_styles.box
    lo.alpha[1] = user_opts.boxalpha
    lo.alpha[3] = user_opts.boxalpha
    lo.box.radius = user_opts.box_radius

    -- button row: prev, skip back, play/pause, skip forward, next
    local buttons_alpha = limit_range(0, 255, user_opts.buttons_alpha)  -- also for marks and timecodes
    local rowY, dist, size = posY - offY + 8, 32, 21
    for i, name in ipairs({"playlist_prev", "skip_backward", "play_pause", "skip_forward", "playlist_next"}) do
        lo = add_layout(name)
        lo.geometry = {x = posX + (i - 3) * dist, y = rowY, an = 5, w = size, h = size}
        lo.style = osc_styles.bigButtons
        lo.alpha[1] = buttons_alpha
    end

    lo = add_layout("seekbar")
    lo.geometry = {x = posX, y = posY + offY - 17.5 + shrink, an = 5, w = offX * 2, h = 5}
    lo.style = osc_styles.timecodes
    lo.slider.tooltip_style = osc_styles.timePosBar
    lo.slider.mark_alpha = {buttons_alpha, 255, 255, 255}

    local bottomY = posY + offY - 1
    lo = add_layout("tc_left")
    lo.geometry = {x = posX - offX, y = bottomY, an = 4, w = 55, h = 8}
    lo.style = osc_styles.timecodes
    lo.alpha[1] = buttons_alpha

    lo = add_layout("tc_right")
    lo.geometry = {x = posX + offX, y = bottomY, an = 6, w = 55, h = 8}
    lo.style = osc_styles.timecodes
    lo.alpha[1] = buttons_alpha
end

local function bind_mouse_buttons(name)
    for _, button in ipairs({"mbtn_left", "mbtn_mid", "mbtn_right"}) do
        local command = user_opts[name .. "_" .. button .. "_command"]
        if command and command ~= "" then
            elements[name].eventresponder[button .. "_up"] = function() mp.command(command) end
        end
    end
end

local function new_button(name, content)
    local ne = new_element(name, "button")
    ne.content = content
    bind_mouse_buttons(name)
    return ne
end

local function chapter_markers()
    local duration = mp.get_property_number("duration")
    local markers = {}
    if duration and duration > 0 then
        for n, chapter in ipairs(state.chapter_list) do
            markers[n] = chapter.time / duration * 100
        end
    end
    return markers
end

local function timecode(property)
    return mp.get_property_osd(state.tc_ms and property .. "/full" or property)
end

local function osc_init()
    -- The script was designed around a canvas at half the display height;
    -- user_opts.scale multiplies on top of that.
    local _, display_h, display_aspect = mp.get_osd_size()
    local user_scale = tonumber(user_opts.scale) or 1
    if user_scale <= 0 then user_scale = 1 end
    osc_param.playresy = display_h / (2 * user_scale)
    if display_aspect > 0 then osc_param.display_aspect = display_aspect end
    osc_param.playresx = osc_param.playresy * osc_param.display_aspect

    state.active_element = nil  -- stop slider seeking so files aren't skipped
    elements = {}

    local pl_count = mp.get_property_number("playlist-count", 0)
    local pl_pos   = mp.get_property_number("playlist-pos", 0) + 1
    local looping  = mp.get_property("loop-playlist", "no") ~= "no"

    new_button("playlist_prev", icons.prev).enabled = pl_pos > 1 or looping
    new_button("playlist_next", icons.next).enabled = pl_pos < pl_count or looping

    new_button("play_pause", function()
        if mp.get_property_bool("paused-for-cache") ~= false or mp.get_property_native("pause") then
            return icons.play
        end
        return icons.pause
    end)

    new_button("skip_backward", icons.skip_backward).softrepeat = true
    new_button("skip_forward", icons.skip_forward).softrepeat = true

    -- seekbar
    local ne = new_element("seekbar", "slider")
    ne.enabled = mp.get_property("percent-pos") ~= nil
    ne.slider.markerF = chapter_markers
    ne.slider.posF = function() return mp.get_property_number("percent-pos") end
    ne.slider.tooltipF = function(pos)
        local duration = mp.get_property_number("duration")
        return (duration and pos) and mp.format_time(duration * pos / 100) or ""
    end
    -- dragging: drop duplicate seeks that pile up while seeking
    ne.eventresponder.mouse_move = function(element)
        if not element.state.mbtn_left then return end
        local seekto = get_slider_value(element)
        if element.state.lastseek ~= seekto then
            mp.commandv("seek", seekto, user_opts.seekbarkeyframes and "absolute-percent"
                                                                   or "absolute-percent+exact")
            element.state.lastseek = seekto
        end
    end
    ne.eventresponder.mbtn_left_down = function(element)
        element.state.mbtn_left = true
        mp.commandv("seek", get_slider_value(element), "absolute-percent+exact")
    end
    ne.eventresponder.mbtn_left_up = function(element)
        element.state.mbtn_left = false
    end
    -- right click jumps to the nearest chapter
    ne.eventresponder.mbtn_right_up = function(element)
        local pos, best, diff = get_slider_value(element), nil, math.huge
        for i, marker in ipairs(chapter_markers()) do
            if math.abs(pos - marker) < diff then
                best, diff = i, math.abs(pos - marker)
            end
        end
        if best then mp.set_property("chapter", best - 1) end
    end
    ne.eventresponder.reset = function(element) element.state.lastseek = nil end
    if user_opts.scrollcontrols then
        ne.eventresponder.wheel_up_press   = function() mp.commandv("osd-auto", "seek", 10) end
        ne.eventresponder.wheel_down_press = function() mp.commandv("osd-auto", "seek", -10) end
    end

    -- left timecode: current position, click toggles milliseconds
    ne = new_element("tc_left", "button")
    ne.content = function() return timecode("playback-time") end
    ne.eventresponder.mbtn_left_up = function()
        state.tc_ms = not state.tc_ms
        request_init()
    end

    -- right timecode: remaining or total time, click toggles
    ne = new_element("tc_right", "button")
    ne.visible = mp.get_property_number("duration", 0) > 0
    ne.content = function()
        if not state.rightTC_trem then return timecode("duration") end
        local minus = user_opts.unicodeminus and UNICODE_MINUS or "-"
        return minus .. timecode(user_opts.remaining_playtime and "playtime-remaining" or "time-remaining")
    end
    ne.eventresponder.mbtn_left_up = function() state.rightTC_trem = not state.rightTC_trem end

    update_chapter_marks()
    box_layout()
    prepare_elements()
end

--
-- Show / hide
--

local function osc_visible(visible)
    state.osc_visible = visible
    request_tick()
end

local function show_osc()
    -- can be called while disabled due to async unbinding
    if not state.enabled then return end
    state.showtime = mp.get_time()
    if user_opts.fadeduration > 0 and user_opts.fadein then
        if not state.osc_visible then
            state.anitype = "in"
            request_tick()
        end
    else
        osc_visible(true)
        state.anitype = nil
    end
end

local function hide_osc()
    if not state.enabled then
        -- tick() is a no-op while disabled, so remove the OSC directly
        state.osc_visible = false
        render_wipe()
    elseif user_opts.fadeduration > 0 then
        if state.osc_visible then
            state.anitype = "out"
            request_tick()
        end
    else
        osc_visible(false)
    end
end

local function mouse_leave()
    if get_hidetimeout() >= 0 and get_touchtimeout() <= 0 then
        hide_osc()
    end
    state.last_mouseX, state.last_mouseY = nil, nil
    state.mouse_in_window = false
end

local function handle_touch(_, touchpoints)
    if touchpoints and #touchpoints > 0 then
        state.touchtime = mp.get_time()
        state.last_touchX = touchpoints[1].x
        state.last_touchY = touchpoints[1].y
    end
end

--
-- Event handling
--

local function element_action(element, action)
    return element and element.eventresponder and element.eventresponder[action]
end

local function process_event(source, what)
    local action = what and (source .. "_" .. what) or source

    if what == "down" or what == "press" then
        for n, element in ipairs(elements) do
            if mouse_hit(element) and element.eventresponder
               and (element.eventresponder[source .. "_up"] or element.eventresponder[action]) then
                if what == "down" then
                    state.active_element = n
                    state.active_event_source = source
                end
                local fn = element_action(element, action)
                if fn then fn(element) end
            end
        end

    elseif what == "up" then
        local element = elements[state.active_element]
        if element then
            local fn = element_action(element, action)
            if fn and mouse_hit(element) then fn(element) end
            fn = element_action(element, "reset")
            if fn then fn(element) end
        end
        state.active_element = nil
        state.mouse_down_counter = 0

    elseif source == "mouse_move" then
        state.mouse_in_window = true
        local mx, my = get_virt_mouse_pos()
        local min = user_opts.minmousemove
        if min == 0 or (state.last_mouseX and state.last_mouseY and
           (math.abs(mx - state.last_mouseX) >= min or math.abs(my - state.last_mouseY) >= min)) then
            show_osc()
        end
        state.last_mouseX, state.last_mouseY = mx, my

        local element = elements[state.active_element]
        local fn = element_action(element, action)
        if fn then fn(element) end
    end

    request_tick()  -- icons may have changed
end

local function enable_showhide()
    if state.enabled and not state.showhide_enabled then
        mp.enable_key_bindings("showhide", "allow-vo-dragging+allow-hide-cursor")
        state.showhide_enabled = true
    end
end

local function disable_showhide()
    if state.showhide_enabled then
        mp.disable_key_bindings("showhide")
        state.showhide_enabled = false
    end
end

local function enable_osc(enable)
    state.enabled = enable
    if enable then
        enable_showhide()
    else
        hide_osc()  -- immediate while disabled
        disable_showhide()
    end
end

--
-- Rendering
--

local function render()
    local screen_w, screen_h = mp.get_osd_size()
    local now = mp.get_time()

    if state.screen_sizeX ~= screen_w or state.screen_sizeY ~= screen_h then
        request_init_resize()
        state.screen_sizeX, state.screen_sizeY = screen_w, screen_h
    end

    if state.active_element then
        -- a mouse button is held: postpone re-init until release, because
        -- re-creating the elements would break the pending mouse-up
        request_tick()
    elseif state.initREQ then
        osc_init()
        state.initREQ = false
        if not state.last_mouseX or not state.last_mouseY then
            state.last_mouseX, state.last_mouseY = get_virt_mouse_pos()
        end
    end

    -- fade animation
    if state.anitype then
        state.anistart = state.anistart or now
        local finish = state.anistart + user_opts.fadeduration / 1000
        if now < finish then
            if state.anitype == "in" then
                osc_visible(true)
                state.animation = scale_value(state.anistart, finish, 255, 0, now)
            else
                state.animation = scale_value(state.anistart, finish, 0, 255, now)
            end
        else
            if state.anitype == "out" then osc_visible(false) end
            kill_animation()
        end
    else
        kill_animation()
    end

    for _, c in ipairs(osc_param.areas.showhide) do
        set_virt_mouse_area(c.x1, c.y1, c.x2, c.y2, "showhide")
    end
    enable_showhide()

    -- input area is only active while the OSC is visible
    local mouse_over_osc = false
    for _, c in ipairs(osc_param.areas.input) do
        if state.osc_visible then
            set_virt_mouse_area(c.x1, c.y1, c.x2, c.y2, "input")
        end
        if state.osc_visible ~= state.input_enabled then
            if state.osc_visible then
                mp.enable_key_bindings("input")
            else
                mp.disable_key_bindings("input")
            end
            state.input_enabled = state.osc_visible
        end
        if mouse_hit_coords(c.x1, c.y1, c.x2, c.y2) then
            mouse_over_osc = true
        end
    end

    -- autohide
    if state.showtime and get_hidetimeout() >= 0 then
        local timeout = state.showtime + get_hidetimeout() / 1000 - now
        if timeout <= 0 and get_touchtimeout() <= 0 then
            if not state.active_element and not mouse_over_osc then
                hide_osc()
            end
        else
            -- re-check once the timeout has passed
            state.hide_timer = state.hide_timer or mp.add_timeout(0, tick)
            state.hide_timer.timeout = timeout
            state.hide_timer:kill()
            state.hide_timer:resume()
        end
    end

    local ass = assdraw.ass_new()
    if state.osc_visible then
        render_elements(ass)
    end
    set_osd(osc_param.playresx, osc_param.playresy, ass.text, 1000)
end

tick = function()
    if not state.enabled then return end

    if state.idle then
        render_wipe()
        disable_showhide()
    elseif (state.fullscreen and user_opts.showfullscreen)
        or (not state.fullscreen and user_opts.showwindowed) then
        render()
    else
        render_wipe()
    end

    state.tick_last_time = mp.get_time()

    if state.anitype then
        -- keep ticking while animating (or up to 1s past the deadline)
        if not state.idle and (not state.anistart or
           mp.get_time() < 1 + state.anistart + user_opts.fadeduration / 1000) then
            request_tick()
        else
            kill_animation()
        end
    end
end

-- Duration is only watched to move chapter markers on live streams, which is
-- rare and costly, so only when there are chapters and livemarkers is on.
local function on_duration() request_init() end
local duration_watched = false
local function update_duration_watch()
    local want = user_opts.livemarkers and #state.chapter_list > 0
    if want ~= duration_watched then
        if want then
            mp.observe_property("duration", "native", on_duration)
        else
            mp.unobserve_property(on_duration)
        end
        duration_watched = want
    end
end

local function set_tick_delay(_, display_fps)
    if display_fps and display_fps > 0 and user_opts.tick_delay_follow_display_fps then
        tick_delay = 1 / display_fps
    else
        tick_delay = user_opts.tick_delay
    end
end

--
-- Visibility modes
--

-- mode: auto | always | never | cycle
local function visibility_mode(mode, no_osd)
    if mode == "cycle" then
        local modes = state.visibility_modes
        mode = modes[1]
        for i, m in ipairs(modes) do
            if m == user_opts.visibility then
                mode = modes[i % #modes + 1]
                break
            end
        end
        if not mode then return end
    end

    if mode == "auto" then
        if state.enabled then hide_osc() end
        enable_osc(true)
    elseif mode == "always" then
        enable_osc(true)
        show_osc()
    elseif mode == "never" then
        enable_osc(false)
    else
        msg.warn("Ignoring unknown visibility mode '" .. mode .. "'")
        return
    end

    user_opts.visibility = mode
    mp.set_property_native("user-data/osc/visibility", mode)

    if not no_osd and (mp.get_property_number("osd-level") or 0) >= 1 then
        mp.osd_message("OSC visibility: " .. mode)
    end

    -- input state is recalculated on the next render (stays off in "never")
    mp.disable_key_bindings("input")
    state.input_enabled = false
    request_tick()
end

-- Invalid colours fall back to their defaults; unknown modes are dropped.
local function validate_user_opts()
    for _, key in ipairs({"background_color", "buttons_color", "timecode_color",
                          "time_pos_color", "time_pos_outline_color", "held_element_color",
                          "seek_bar_color_top", "seek_bar_color_bottom", "seek_bar_fill_color",
                          "seek_bar_knob_color", "seek_bar_knob_edge_color"}) do
        if not user_opts[key]:find("^#%x%x%x%x%x%x$") then
            msg.warn(string.format("'%s' is not a valid colour for %s, using %s",
                user_opts[key], key, defaults[key]))
            user_opts[key] = defaults[key]
        end
    end

    for _, key in ipairs({"seek_bar_height", "seek_bar_radius", "chapter_mark_gap"}) do
        user_opts[key] = math.max(user_opts[key], 0)
    end

    state.visibility_modes = {}
    for mode in user_opts.visibility_modes:gmatch("[^_]+") do
        if mode == "auto" or mode == "always" or mode == "never" then
            table.insert(state.visibility_modes, mode)
        else
            msg.warn("Ignoring unknown visibility mode '" .. mode .. "' in list")
        end
    end
end

on_options_changed = function(changed)
    validate_user_opts()
    set_osc_styles()
    timeline_cache = {}
    if changed.timetotal then state.rightTC_trem = not user_opts.timetotal end
    if changed.timems then state.tc_ms = user_opts.timems end
    set_tick_delay(nil, mp.get_property_number("display-fps"))
    visibility_mode(user_opts.visibility, true)
    update_duration_watch()
    request_init()
end

--
-- Registration
--

mp.register_event("shutdown", function() mp.del_property("user-data/osc") end)
mp.register_event("start-file", function()
    set_osc_styles()  -- the accent colour may have changed
    timeline_cache = {}
    request_init()
end)
mp.observe_property("track-list", "native", request_init)
mp.observe_property("playlist-count", "native", request_init)
mp.observe_property("playlist-pos", "native", request_init)
mp.observe_property("chapter-list", "native", function(_, list)
    list = list or {}
    table.sort(list, function(a, b) return a.time < b.time end)
    state.chapter_list = list
    update_duration_watch()
    request_init()
end)
mp.observe_property("fullscreen", "bool", function(_, val)
    state.fullscreen = val
    request_init_resize()
end)
mp.observe_property("idle-active", "bool", function(_, val)
    state.idle = val
    request_tick()
end)
mp.observe_property("display-fps", "number", set_tick_delay)
mp.observe_property("pause", "bool", request_tick)
mp.observe_property("vo-configured", "bool", request_tick)
mp.observe_property("playback-time", "number", request_tick)
mp.observe_property("osd-dimensions", "native", request_init_resize)
mp.observe_property("osd-scale-by-window", "native", request_init_resize)
mp.observe_property("touch-pos", "native", handle_touch)
mp.observe_property("glsl-shaders", "native", function(_, list)
    if not state.blur_loaded then return end
    state.blur_loaded = false
    for _, path in ipairs(list or {}) do
        if path == BLUR_SHADER then state.blur_loaded = true end
    end
end)

mp.set_key_bindings({
    {"mouse_move",  function() process_event("mouse_move", nil) end},
    {"mouse_leave", mouse_leave},
}, "showhide", "force")

local function button_binding(key, source)
    return {key, function() process_event(source, "up") end,
                 function() process_event(source, "down") end}
end
mp.set_key_bindings({
    button_binding("mbtn_left", "mbtn_left"),
    button_binding("mbtn_mid", "mbtn_mid"),
    button_binding("mbtn_right", "mbtn_right"),
    button_binding("shift+mbtn_left", "mbtn_mid"),  -- touchpad middle click
    {"wheel_up",            function() process_event("wheel_up", "press") end},
    {"wheel_down",          function() process_event("wheel_down", "press") end},
    {"mbtn_left_dbl",       "ignore"},
    {"shift+mbtn_left_dbl", "ignore"},
    {"mbtn_right_dbl",      "ignore"},
}, "input", "force")
mp.enable_key_bindings("input")

mp.register_script_message("osc-visibility", visibility_mode)
mp.register_script_message("osc-show", show_osc)
mp.register_script_message("osc-hide", function()
    if user_opts.visibility == "auto" then osc_visible(false) end
end)
mp.add_key_binding(nil, "visibility", function() visibility_mode("cycle") end)

validate_user_opts()
set_osc_styles()
state.rightTC_trem = not user_opts.timetotal
state.tc_ms = user_opts.timems
set_tick_delay(nil, mp.get_property_number("display-fps"))
visibility_mode(user_opts.visibility, true)
update_duration_watch()
set_virt_mouse_area(0, 0, 0, 0, "input")
