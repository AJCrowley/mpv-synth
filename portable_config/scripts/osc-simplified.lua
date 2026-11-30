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

local user_opts = {
    enabled                = true,
    light_mode             = false,
    border                 = true,
    scale                  = 1,
    box_width              = 200,
    box_height             = 55,
    box_padding            = 8,
    box_radius             = 10,
    boxalpha               = 80,
    seek_bar_radius        = 2,
    seek_bar_knob_radius   = 6,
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
    cache_state = nil,
    idle = false,
    enabled = true,
    input_enabled = true,
    showhide_enabled = false,
    osd = mp.create_osd_overlay("ass-events"),
    chapter_list = {},
    visibility_modes = {},
}

--
-- Styles
--

local function ass_color(hex)  -- "#RRGGBB" -> "BBGGRR"
    return hex:sub(6, 7) .. hex:sub(4, 5) .. hex:sub(2, 3)
end

local function set_osc_styles()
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

local function set_osd(res_x, res_y, text, z)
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

local function cache_enabled()
    return state.cache_state and #state.cache_state["seekable-ranges"] > 0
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
    state.osd.data = ""  -- lets set_osd update immediately on re-enable
    state.osd:remove()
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
        style_ass:pos(geo.x, geo.y)
        style_ass:an(geo.an)
        style_ass:append(element.layout.style)
        element.style_ass = style_ass

        local static_ass = assdraw.ass_new()
        if element.type == "box" then
            static_ass:draw_start()
            static_ass:round_rect_cw(0, 0, geo.w, geo.h, element.layout.box.radius)
            static_ass:draw_stop()

        elseif element.type == "slider" then
            local lo = element.layout.slider
            local r  = user_opts.seek_bar_radius
            local s  = element.slider
            s.min.ele_pos  = geo.h / 2
            s.max.ele_pos  = geo.w - (geo.h / 2)
            s.min.glob_pos = x1 + s.min.ele_pos
            s.max.glob_pos = x1 + s.max.ele_pos

            static_ass:draw_start()
            -- outline: outer box minus inner "hole"
            static_ass:round_rect_cw(0, 0, geo.w, geo.h, r)
            static_ass:round_rect_ccw(lo.border, lo.border, geo.w - lo.border, geo.h - lo.border, r)

            -- chapter marker nibbles, top and bottom
            for _, marker in ipairs(s.markerF()) do
                if marker > s.min.value and marker < s.max.value then
                    local mx = get_slider_ele_pos_for(element, marker)
                    static_ass:rect_cw(mx - 1, lo.border, mx + 1, lo.border + lo.gap)
                    static_ass:rect_cw(mx - 1, geo.h - lo.border - lo.gap, mx + 1, geo.h - lo.border)
                end
            end
        end
        element.static_ass = static_ass

        -- disabled elements are dimmed and don't respond to input
        if not element.enabled then
            element.layout.alpha[1] = 136
            element.eventresponder = nil
        end
    end
end

local function render_slider(element, elem_ass)
    local lo  = element.layout.slider
    local geo = element.layout.geometry
    local s   = element.slider
    local mid = geo.h / 2

    -- cached ranges, drawn clockwise so they don't cut a slit out of the knob
    for _, range in ipairs(s.seekRangesF() or {}) do
        local x0 = get_slider_ele_pos_for(element, range["start"])
        local x1 = get_slider_ele_pos_for(element, range["end"])
        elem_ass:round_rect_cw(x0, mid - 1, x1, mid + 1, 1)
    end

    -- knob (must be drawn before draw_stop)
    local pos = s.posF()
    if pos then
        local x = get_slider_ele_pos_for(element, pos)
        local r = user_opts.seek_bar_knob_radius
        elem_ass:round_rect_cw(x - r, mid - r, x + r, mid + r, r)
    end
    elem_ass:draw_stop()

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
        elem_ass:new_event()
        elem_ass:pos(tx, element.hitbox.y1 + mid)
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
        ass_append_alpha(style_ass, element.layout.alpha)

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
        lo.slider = {border = 1, gap = 1, tooltip_style = "", alpha = {0, 255, 88, 255}}
    elseif element.type == "box" then
        lo.box = {radius = 0}
    end
    element.layout = lo
    return lo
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
    local offX = (box_w - 2 * pad) / 2
    local offY = (box_h - 2 * pad) / 2

    osc_param.areas = {}
    add_area("input", get_hitbox_coords(posX, posY, 5, box_w, box_h))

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
    local rowY, dist, size = posY - offY + 8, 32, 21
    for i, name in ipairs({"playlist_prev", "skip_backward", "play_pause", "skip_forward", "playlist_next"}) do
        lo = add_layout(name)
        lo.geometry = {x = posX + (i - 3) * dist, y = rowY, an = 5, w = size, h = size}
        lo.style = osc_styles.bigButtons
    end

    lo = add_layout("seekbar")
    lo.geometry = {x = posX, y = posY + offY - 10, an = 5, w = offX * 2, h = 5}
    lo.style = osc_styles.timecodes
    lo.slider.tooltip_style = osc_styles.timePosBar

    local bottomY = posY + offY + 2
    lo = add_layout("tc_left")
    lo.geometry = {x = posX - offX, y = bottomY, an = 4, w = 55, h = 8}
    lo.style = osc_styles.timecodes

    lo = add_layout("tc_right")
    lo.geometry = {x = posX + offX, y = bottomY, an = 6, w = 55, h = 8}
    lo.style = osc_styles.timecodes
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
    ne.slider.seekRangesF = function()
        local duration = mp.get_property_number("duration")
        if not cache_enabled() or not duration or duration <= 0 then return nil end
        local ranges = {}
        for _, range in ipairs(state.cache_state["seekable-ranges"]) do
            ranges[#ranges + 1] = {
                ["start"] = 100 * range["start"] / duration,
                ["end"]   = 100 * range["end"] / duration,
            }
        end
        return ranges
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
                          "time_pos_color", "time_pos_outline_color", "held_element_color"}) do
        if not user_opts[key]:find("^#%x%x%x%x%x%x$") then
            msg.warn(string.format("'%s' is not a valid colour for %s, using %s",
                user_opts[key], key, defaults[key]))
            user_opts[key] = defaults[key]
        end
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
mp.register_event("start-file", request_init)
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
mp.observe_property("demuxer-cache-state", "native", function(_, st)
    state.cache_state = st
    request_tick()
end)
mp.observe_property("vo-configured", "bool", request_tick)
mp.observe_property("playback-time", "number", request_tick)
mp.observe_property("osd-dimensions", "native", request_init_resize)
mp.observe_property("osd-scale-by-window", "native", request_init_resize)
mp.observe_property("touch-pos", "native", handle_touch)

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
