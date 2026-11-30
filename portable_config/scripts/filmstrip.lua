-- filmstrip.lua
--
-- Filmstrip thumbnail overlay for the uosc timeline. Generates evenly spaced
-- thumbnail slices across the whole file, composites them into a single BGRA
-- image and shows it underneath the uosc timeline. It slides up from the bottom
-- edge when the cursor gets close to the timeline, and back down when it leaves.
--
-- Layering: overlay-add draws above the video but below the OSD layer, so the
--           uosc seekbar, timecodes and controls are always drawn on top.
-- Loading:  the strip stays hidden until every thumbnail has been generated.
--
-- Options:  script-opts/filmstrip.conf
-- Messages: script-message filmstrip-show     force the filmstrip visible
--           script-message filmstrip-hide     force the filmstrip hidden
--           script-message filmstrip-rebuild  clear forcing, regenerate all thumbnails

local utils = require "mp.utils"

local options = {
    enabled                  = true,
    thumbnail_count          = 150,
    thumbnail_height_percent = 80,
    slice_align              = "centre",   -- left | centre | right
    animation_duration       = 100,        -- ms, 0 = no animation
    animation_fps            = 30,
    idle_timeout             = 0,          -- ms before hiding after the cursor leaves
    max_concurrent           = 4,
    hwdec                    = "auto",     -- auto | no
    process_priority         = "normal",   -- idle | low | normal | high
    overlay_id               = 10,         -- 0-63, must not clash with other scripts
    mpv_path                 = "mpv",
    temp_dir                 = "",         -- empty = %TEMP%
}

require("mp.options").read_options(options, "filmstrip")
if not options.enabled or options.thumbnail_count < 1 then return end

options.animation_fps = math.max(1, options.animation_fps)
options.max_concurrent = math.max(1, options.max_concurrent)

-- ─────────────────────────────────────────────────────────────────────────────
-- Platform / temp files
-- ─────────────────────────────────────────────────────────────────────────────

local is_windows = (mp.get_property("platform") or "") == "windows"
                   or package.config:sub(1, 1) == "\\"
local sep = is_windows and "\\" or "/"
local pid = utils.getpid()

if options.temp_dir == "" then
    options.temp_dir = is_windows and (os.getenv("TEMP") or os.getenv("TMP") or "C:\\Temp") or "/tmp"
end

local function tmpfile(label)
    return options.temp_dir .. sep .. "filmstrip_" .. pid .. "_" .. label
end

-- Thumbnail subprocesses are mpv instances: on Windows use mpv's own --priority,
-- elsewhere wrap them in nice(1).
local WIN_PRIORITY  = { idle = "idle", low = "belownormal", normal = "normal", high = "abovenormal" }
local NICE_PRIORITY = { idle = 19, low = 10, normal = 0, high = -10 }

local function priority_wrap(args)
    local level = options.process_priority:lower()
    if is_windows then
        table.insert(args, 2, "--priority=" .. (WIN_PRIORITY[level] or "normal"))
    elseif (NICE_PRIORITY[level] or 0) ~= 0 then
        table.insert(args, 1, tostring(NICE_PRIORITY[level]))
        table.insert(args, 1, "-n")
        table.insert(args, 1, "nice")
    end
    return args
end

local function hwdec_value()
    local v = tostring(options.hwdec):lower()
    if v == "yes" or v == "true" then return "auto" end
    if v == "false" then return "no" end
    return v
end

-- ─────────────────────────────────────────────────────────────────────────────
-- uosc settings (the strip has to match the uosc timeline)
-- ─────────────────────────────────────────────────────────────────────────────

-- uosc's own defaults, used for any key not overridden in uosc.conf.
local UOSC_DEFAULTS = {
    timeline_size        = "40",
    scale                = "1",
    scale_fullscreen     = "1.3",
    timeline_persistency = "",
}

local uosc_cache = nil

-- Returns uosc's effective settings: defaults plus uncommented uosc.conf lines.
local function uosc_conf()
    if uosc_cache then return uosc_cache end
    local conf = {}
    for k, v in pairs(UOSC_DEFAULTS) do conf[k] = v end
    local path = mp.command_native({ "expand-path", "~~/script-opts/uosc.conf" })
    local f = path and io.open(path, "r")
    if f then
        for line in f:lines() do
            local k, v = line:match("^([%w_]+)=(.-)%s*$")
            if k then conf[k] = v end
        end
        f:close()
    end
    conf.persistency = {}
    for token in conf.timeline_persistency:gmatch("[^,%s]+") do
        conf.persistency[token] = true
    end
    uosc_cache = conf
    return conf
end

-- uosc uses scale_fullscreen when fullscreen OR maximized, times the HiDPI scale.
local function fullscreen_or_maximized()
    return mp.get_property_bool("fullscreen") or mp.get_property_bool("window-maximized") or false
end

local function uosc_timeline_height()
    local conf  = uosc_conf()
    local size  = tonumber(conf.timeline_size) or 40
    local scale = fullscreen_or_maximized() and tonumber(conf.scale_fullscreen) or tonumber(conf.scale) or 1
    scale = scale * (mp.get_property_number("display-hidpi-scale") or 1)
    return math.max(1, math.floor(size * scale + 0.5))
end

-- ─────────────────────────────────────────────────────────────────────────────
-- State
-- ─────────────────────────────────────────────────────────────────────────────

local thumbs        = {}
local next_pending  = 1      -- index of the next thumbnail to spawn
local active_procs  = 0
local generation    = 0      -- bumped on every build/cleanup so stale callbacks are ignored
local current_path  = nil
local all_ready     = false

local osd_w, osd_h  = 0, 0
local bar_y, bar_w, bar_h          -- strip geometry (always starts at x = 0)
local canvas_w, canvas_h           -- dimensions of the composite file
local composite_path = nil

local overlay_shown   = false
local last_overlay_y  = nil
local target_visible  = false      -- where the strip is resting or heading
local progress        = 0          -- 0 = off-screen, 1 = resting on the bar
local anim_timer      = nil

local idle_timer, resize_timer, build_timer, vp_timer
local build_pending = false
local force_state   = nil          -- nil | "show" | "hide"
local paused        = false
local mouse         = nil

local function kill(timer) if timer then timer:kill() end return nil end

-- ─────────────────────────────────────────────────────────────────────────────
-- Overlay + slide animation
-- ─────────────────────────────────────────────────────────────────────────────

local function ease(t)  -- cubic ease-in-out
    return t < 0.5 and 4 * t * t * t or 1 - (-2 * t + 2) ^ 3 / 2
end

local function place_overlay(p)
    local y = math.floor(osd_h + (bar_y - osd_h) * ease(p) + 0.5)
    if y == last_overlay_y then return end
    last_overlay_y = y
    overlay_shown  = true
    mp.command_native_async({
        "overlay-add", options.overlay_id, 0, y, composite_path, 0, "bgra",
        canvas_w, canvas_h, canvas_w * 4,
    }, function() end)
end

local function remove_overlay()
    if not overlay_shown then return end
    mp.command_native_async({ "overlay-remove", options.overlay_id }, function() end)
    overlay_shown  = false
    last_overlay_y = nil
end

-- Hide instantly and forget any animation in progress.
local function reset_overlay()
    anim_timer = kill(anim_timer)
    remove_overlay()
    target_visible, progress = false, 0
end

local function animate(show)
    if target_visible == show then return end
    target_visible = show
    anim_timer = kill(anim_timer)

    local frames = options.animation_duration / 1000 * options.animation_fps
    if frames < 1 then
        progress = show and 1 or 0
        if show then place_overlay(1) else remove_overlay() end
        return
    end

    local step = (show and 1 or -1) / frames
    anim_timer = mp.add_periodic_timer(1 / options.animation_fps, function()
        progress = math.max(0, math.min(1, progress + step))
        if progress == 0 then
            anim_timer = kill(anim_timer)
            remove_overlay()
        else
            place_overlay(progress)
            if progress == 1 then anim_timer = kill(anim_timer) end
        end
    end)
end

-- ─────────────────────────────────────────────────────────────────────────────
-- Geometry
-- ─────────────────────────────────────────────────────────────────────────────

local function resolve_geometry()
    local osd = mp.get_property_native("osd-dimensions")
    if not osd or osd.w <= 1 or osd.h <= 0 then return false end
    osd_w, osd_h = osd.w, osd.h

    local pct = math.max(1, math.min(100, options.thumbnail_height_percent))
    bar_w = osd_w
    bar_h = math.max(1, math.floor(uosc_timeline_height() * pct / 100 + 0.5))
    bar_y = math.max(0, osd_h - bar_h)
    return true
end

-- Size each thumbnail is rendered at: the strip height, at the video's aspect
-- ratio, but never narrower than one tile. Both sides are kept even.
local function calc_thumb_size()
    local vp = mp.get_property_native("video-out-params")
    local aspect = (vp and vp.dw and vp.dh and vp.dh > 0) and vp.dw / vp.dh or 16 / 9
    local th = bar_h
    local tw = math.max(math.floor(aspect * th + 0.5), math.ceil(bar_w / options.thumbnail_count) + 2)
    return tw + tw % 2, th + th % 2
end

-- Destination x and width of tile i on the current canvas.
local function tile_dest(i)
    local n  = options.thumbnail_count
    local x0 = math.floor((i - 1) * canvas_w / n)
    return x0, math.floor(i * canvas_w / n) - x0
end

-- Which horizontal part of a thumbnail is used as the slice.
local function slice_src_x(thumb_w, tile_w)
    local align = options.slice_align:lower()
    if align == "left" then return 0 end
    if align == "right" then return math.max(0, thumb_w - tile_w) end
    return math.max(0, math.floor((thumb_w - tile_w) / 2))
end

-- ─────────────────────────────────────────────────────────────────────────────
-- Composite BGRA file
-- ─────────────────────────────────────────────────────────────────────────────

-- (Re)create a fully transparent composite matching the current geometry.
local function init_composite()
    canvas_w, canvas_h = bar_w, bar_h
    local f = io.open(composite_path, "wb")
    if not f then
        mp.msg.error("cannot create composite: " .. composite_path)
        return false
    end
    -- Seeking past the end and writing one byte zero-fills the gap.
    f:seek("set", canvas_w * canvas_h * 4 - 1)
    f:write("\0")
    f:close()
    return true
end

-- Copy one thumbnail's slice into its tile in the composite. Rows are scaled
-- nearest-neighbour if the strip height changed since the thumbnail was made.
local function blit(t)
    local src = io.open(t.file, "rb")
    if not src then return end
    local data = src:read("*a")
    src:close()

    local dest_x, tile_w = tile_dest(t.index)
    local src_x   = slice_src_x(t.w, tile_w)
    local copy_px = math.min(tile_w, t.w - src_x)
    if copy_px <= 0 then return end

    local dst = io.open(composite_path, "r+b")
    if not dst then return end
    local src_stride, dst_stride = t.w * 4, canvas_w * 4
    for row = 0, canvas_h - 1 do
        local src_row = (t.h == canvas_h) and row or math.min(math.floor(row * t.h / canvas_h), t.h - 1)
        local s = src_row * src_stride + src_x * 4 + 1
        local e = s + copy_px * 4 - 1
        if e > #data then break end
        dst:seek("set", row * dst_stride + dest_x * 4)
        dst:write(data:sub(s, e))
    end
    dst:close()
end

-- Work out the thumbnail's real dimensions from its file size. Normally exact;
-- allows a few pixels of encoder rounding on either side.
local function resolve_thumb_size(t)
    local info = utils.file_info(t.file)
    local pixels = info and math.floor(info.size / 4) or 0
    if pixels == 0 then return false end
    if pixels == t.req_w * t.req_h then
        t.w, t.h = t.req_w, t.req_h
        return true
    end
    for h = t.req_h, math.max(1, t.req_h - 5), -1 do
        local w = pixels / h
        if w == math.floor(w) and math.abs(w - t.req_w) < 5 then
            t.w, t.h = w, h
            return true
        end
    end
    mp.msg.warn(string.format("thumb %d has unexpected size (%d px, expected %dx%d)",
        t.index, pixels, t.req_w, t.req_h))
    return false
end

-- ─────────────────────────────────────────────────────────────────────────────
-- Visibility
-- ─────────────────────────────────────────────────────────────────────────────

local remap

-- uosc's timeline_persistency flags that apply to filmstrip.
local function persistent()
    local p = uosc_conf().persistency
    if p.always or p.video or (p.paused and paused) then return true end
    local fs = fullscreen_or_maximized()
    return (p.fullscreen and fs) or (p.windowed and not fs) or false
end

local function update_visibility()
    if not all_ready then return end
    -- A resize is still being debounced: apply it now rather than ignoring hovers.
    if resize_timer then
        resize_timer = kill(resize_timer)
        remap()
        return
    end

    if force_state == "hide" then
        idle_timer = kill(idle_timer)
        animate(false)
        return
    end

    local want = force_state == "show" or persistent()
        or (mouse and mouse.hover and mouse.y >= osd_h - bar_h - 4)

    if want then
        idle_timer = kill(idle_timer)
        animate(true)
    elseif target_visible and not idle_timer then
        idle_timer = mp.add_timeout(options.idle_timeout / 1000, function()
            idle_timer = nil
            animate(false)
        end)
    end
end

-- Rebuild the composite from already generated thumbnails for new geometry.
remap = function()
    if not composite_path or not resolve_geometry() then return end
    reset_overlay()
    if not init_composite() then return end
    for _, t in ipairs(thumbs) do
        if t.status == "done" then blit(t) end
    end
    update_visibility()
end

-- ─────────────────────────────────────────────────────────────────────────────
-- Generation
-- ─────────────────────────────────────────────────────────────────────────────

local function cleanup()
    generation = generation + 1
    idle_timer = kill(idle_timer)
    reset_overlay()
    for _, t in ipairs(thumbs) do
        os.remove(t.file_out)
        os.remove(t.file)
    end
    if composite_path then os.remove(composite_path) end
    thumbs, next_pending, active_procs = {}, 1, 0
    composite_path, current_path, all_ready = nil, nil, false
end

local function on_all_ready()
    all_ready = true
    mp.msg.verbose("all thumbnails ready")
    resize_timer = kill(resize_timer)
    -- The window may have changed size or mode during generation.
    local old_w, old_h = canvas_w, canvas_h
    if resolve_geometry() and (bar_w ~= old_w or bar_h ~= old_h) then
        remap()
    else
        update_visibility()
    end
end

local function on_thumb_done(t, success, result)
    if t.status == "done" then
        blit(t)
    elseif not success or result.status ~= 0 then
        mp.msg.warn(string.format("thumb %d failed (exit %s)", t.index, tostring(result and result.status)))
    end
end

local spawn_next
spawn_next = function()
    while active_procs < options.max_concurrent and next_pending <= #thumbs do
        local t   = thumbs[next_pending]
        local gen = generation
        next_pending = next_pending + 1
        active_procs = active_procs + 1

        local args = priority_wrap({
            options.mpv_path,
            "--no-config", "--msg-level=all=no", "--really-quiet", "--no-terminal",
            "--load-scripts=no", "--osc=no", "--ytdl=no", "--load-stats-overlay=no",
            "--load-osd-console=no", "--load-auto-profiles=no", "--no-sub", "--no-audio",
            string.format("--start=%.3f", t.time), "--hr-seek=no",
            "--demuxer-readahead-secs=0", "--demuxer-max-bytes=128KiB",
            "--vd-lavc-skiploopfilter=all", "--vd-lavc-software-fallback=1",
            "--vd-lavc-fast", "--vd-lavc-threads=2", "--hwdec=" .. hwdec_value(),
            string.format("--vf=scale=w=%d:h=%d:force_original_aspect_ratio=decrease,"
                .. "pad=w=%d:h=%d:x=-1:y=-1,format=bgra", t.req_w, t.req_h, t.req_w, t.req_h),
            "--sws-scaler=fast-bilinear", "--video-rotate=0",
            "--frames=1", "--ovc=rawvideo", "--of=image2", "--ofopts=update=1",
            "--o=" .. t.file_out, "--", current_path,
        })

        -- playback_only: mpv kills the process if the file changes mid-generation.
        mp.command_native_async({ name = "subprocess", playback_only = true, args = args },
            function(success, result)
                if gen ~= generation then  -- belongs to a previous file
                    os.remove(t.file_out)
                    return
                end
                active_procs = active_procs - 1
                t.status = "failed"
                if success and result.status == 0 then
                    os.remove(t.file)  -- Windows rename fails if the target exists
                    if os.rename(t.file_out, t.file) and resolve_thumb_size(t) then
                        t.status = "done"
                    end
                end
                on_thumb_done(t, success, result)
                if next_pending > #thumbs and active_procs == 0 then
                    on_all_ready()
                else
                    spawn_next()
                end
            end)
    end
end

local function has_real_video()
    local v = mp.get_property_native("current-tracks/video")
    return v and not v.image and not v.albumart
end

local function build()
    build_pending = false
    if not resolve_geometry() then build_pending = true return end

    local duration = mp.get_property_number("duration")
    if not duration or duration <= 0 then build_pending = true return end

    local path = mp.get_property("path")
    if not path or not has_real_video() then return end
    local open_fn = mp.get_property("stream-open-filename")
    if open_fn and mp.get_property_bool("demuxer-via-network") then path = open_fn end

    cleanup()
    current_path   = path
    composite_path = tmpfile(generation .. "_composite.bgra")
    if not init_composite() then return end

    local n = options.thumbnail_count
    local req_w, req_h = calc_thumb_size()
    for i = 1, n do
        thumbs[i] = {
            index    = i,
            time     = (i - 0.5) * duration / n,
            file_out = tmpfile(generation .. "_" .. i .. ".out"),
            file     = tmpfile(generation .. "_" .. i .. ".bgra"),
            req_w    = req_w,
            req_h    = req_h,
            status   = "pending",
        }
    end
    mp.msg.verbose(string.format("building %d thumbs @ %dx%d, strip %dx%d at y=%d",
        n, req_w, req_h, bar_w, bar_h, bar_y))
    spawn_next()
end

-- ─────────────────────────────────────────────────────────────────────────────
-- Events
-- ─────────────────────────────────────────────────────────────────────────────

mp.register_event("file-loaded", function()
    cleanup()
    kill(build_timer)
    build_timer = mp.add_timeout(0.5, build)
end)

mp.register_event("end-file", function()
    cleanup()
    build_timer = kill(build_timer)
    resize_timer = kill(resize_timer)
    build_pending, force_state, uosc_cache = false, nil, nil
end)

mp.register_event("shutdown", cleanup)

-- Fullscreen / maximize changes the uosc scale: re-place the strip right away.
local function on_window_mode()
    if not current_path then return end
    resize_timer = kill(resize_timer)
    idle_timer = kill(idle_timer)
    remap()
end
mp.observe_property("fullscreen", "bool", on_window_mode)
mp.observe_property("window-maximized", "bool", on_window_mode)

mp.observe_property("osd-dimensions", "native", function(_, val)
    if not val or (val.w == osd_w and val.h == osd_h) then return end
    if build_pending then build() return end
    if not current_path then return end
    kill(resize_timer)
    resize_timer = mp.add_timeout(0.5, function()
        resize_timer = nil
        remap()
    end)
end)

-- Retry a build that was waiting for video dimensions.
mp.observe_property("video-out-params", "native", function(_, val)
    if not val or not build_pending then return end
    kill(vp_timer)
    vp_timer = mp.add_timeout(0.2, function()
        vp_timer = nil
        if build_pending then build() end
    end)
end)

mp.observe_property("mouse-pos", "native", function(_, val)
    mouse = val
    update_visibility()
end)

mp.observe_property("pause", "bool", function(_, val)
    paused = val or false
    update_visibility()
end)

mp.register_script_message("filmstrip-show", function()
    force_state = "show"
    update_visibility()
end)

mp.register_script_message("filmstrip-hide", function()
    force_state = "hide"
    update_visibility()
end)

mp.register_script_message("filmstrip-rebuild", function()
    force_state, uosc_cache = nil, nil
    build()
end)
