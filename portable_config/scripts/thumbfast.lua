-- thumbfast.lua
--
-- High-performance on-the-fly thumbnailer. A hidden mpv subprocess renders
-- thumbnails to a raw BGRA file on request; UIs (uosc) ask for one with
--   script-message-to thumbfast thumb <seconds> <x> <y> [<ui-script-name>]
--   script-message-to thumbfast clear
-- and learn about availability and size from the "thumbfast-info" message.
--
-- Options: script-opts/thumbfast.conf
--
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.

local utils = require "mp.utils"

local options = {
    enabled               = true,
    max_height            = 150,
    max_width             = 150,
    scale_factor          = 1,
    tone_mapping          = "no",     -- no | auto | none | clip | linear | gamma | reinhard | hable | mobius
    network               = false,
    audio                 = false,
    hwdec                 = true,
    spawn_first           = false,
    quit_after_inactivity = 3,
    direct_io             = true,     -- Windows only, needs LuaJIT
    overlay_id            = 42,
    socket                = "",
    thumbnail             = "",
    mpv_path              = "mpv",
}

require("mp.options").read_options(options, "thumbfast")
if not options.enabled then return end

options.scale_factor = math.max(1, math.floor(options.scale_factor))

local properties = {}
local support_media_control = mp.get_property_native("media-controls") ~= nil

local function subprocess(args, callback)
    if callback then
        return mp.command_native_async({name = "subprocess", playback_only = true, args = args}, callback)
    end
    return mp.command_native({name = "subprocess", playback_only = false, capture_stdout = true, args = args})
end

-- ─────────────────────────────────────────────────────────────────────────────
-- Paths and IPC
-- ─────────────────────────────────────────────────────────────────────────────

local is_windows = (mp.get_property("platform") or "") == "windows"
                   or package.config:sub(1, 1) == "\\"
local unique = utils.getpid()

if options.socket == "" then
    options.socket = is_windows and "thumbfast" or "/tmp/thumbfast"
end
if options.thumbnail == "" then
    options.thumbnail = (is_windows and (os.getenv("TEMP") or "C:\\Temp") .. "\\thumbfast.out"
                                     or "/tmp/thumbfast.out")
end
options.socket    = options.socket .. unique
options.thumbnail = options.thumbnail .. unique

-- The thumbnailer is an mpv child process: on Windows use the running
-- executable (so a portable install works with the default "mpv").
local mpv_path = options.mpv_path
if mpv_path == "mpv" and is_windows then
    mpv_path = mp.get_property_native("user-data/frontend/process-path") or mpv_path
end

-- Windows only: write to the named pipe through the WinAPI instead of Lua io,
-- which is noticeably faster. Falls back to io.open if FFI is unavailable.
local winapi
if options.direct_io and is_windows then
    local ok, ffi = pcall(require, "ffi")
    if ok then
        ffi.cdef[[
            void* __stdcall CreateFileW(const wchar_t *lpFileName, unsigned long dwDesiredAccess, unsigned long dwShareMode, void *lpSecurityAttributes, unsigned long dwCreationDisposition, unsigned long dwFlagsAndAttributes, void *hTemplateFile);
            bool __stdcall WriteFile(void *hFile, const void *lpBuffer, unsigned long nNumberOfBytesToWrite, unsigned long *lpNumberOfBytesWritten, void *lpOverlapped);
            bool __stdcall CloseHandle(void *hObject);
            bool __stdcall SetNamedPipeHandleState(void *hNamedPipe, unsigned long *lpMode, unsigned long *lpMaxCollectionCount, unsigned long *lpCollectDataTimeout);
            int __stdcall MultiByteToWideChar(unsigned int CodePage, unsigned long dwFlags, const char *lpMultiByteStr, int cbMultiByte, wchar_t *lpWideCharStr, int cchWideChar);
        ]]
        local C = ffi.C
        local name = "\\\\.\\pipe\\" .. options.socket
        local len = C.MultiByteToWideChar(65001, 0, name, -1, nil, 0)
        if len > 0 then
            local wide = ffi.new("wchar_t[?]", len)
            if C.MultiByteToWideChar(65001, 0, name, -1, wide, len) > 0 then
                winapi = {
                    ffi = ffi, C = C, pipe = wide,
                    flags = require("bit").bor(0x80000000, 0x20000000),  -- WRITE_THROUGH | NO_BUFFERING
                    nowait = ffi.new("unsigned long[1]", 1),
                    written = ffi.new("unsigned long[1]"),
                    invalid = ffi.cast("void*", -1),
                }
            end
        end
    end
end

-- Non-Windows: mpv's IPC server is reached through a tiny shell client script
-- loaded by the subprocess (mpv 0.33+).
local client_script = [=[
#!/usr/bin/env bash
MPV_IPC_FD=0; MPV_IPC_PATH="%s"
trap "kill 0" EXIT
while [[ $# -ne 0 ]]; do case $1 in --mpv-ipc-fd=*) MPV_IPC_FD=${1/--mpv-ipc-fd=/} ;; esac; shift; done
if echo "print-text thumbfast" >&"$MPV_IPC_FD"; then echo -n > "$MPV_IPC_PATH"; tail -f "$MPV_IPC_PATH" >&"$MPV_IPC_FD" & while read -r -u "$MPV_IPC_FD" 2>/dev/null; do :; done; fi
]=]
local script_written = false

-- ─────────────────────────────────────────────────────────────────────────────
-- State
-- ─────────────────────────────────────────────────────────────────────────────

local file, file_bytes = nil, 0     -- open pipe/socket handle and bytes written to it
local spawned, spawn_waiting = false, false
local disabled, force_disabled = false, false

local dirty = false                 -- a video property changed; re-evaluate on idle
local x, y                          -- requested overlay position
local last_x, last_y
local show_thumbnail = false
local script_name                   -- UI script to render with instead of overlay-add

local last_seek_time
local seek_period_counter = 0
local re_seek_needed = false        -- first thumbnail arrived; waiting for verification render
local allow_fast_seek = true        -- false for short videos (keyframe seeks look wrong)
local stall_timeout = 4             -- seconds without a thumbnail before respawning

-- Two alternating .bgra slots: only the inactive one is ever replaced, so the
-- file overlay-add is reading is never deleted (os.rename isn't atomic on Windows).
local thumb_slot = 0

local effective_w, effective_h = options.max_width, options.max_height  -- requested render size
local real_w, real_h                                                    -- size actually rendered
local last_real_w, last_real_h
local par = ""
local last_par = ""
local last_crop
local last_rotate = 0
local last_vf_reset, last_vf_runtime = "", ""
local last_tone_mapping
local has_vid, last_has_vid = 0, 0

local file_timer, seek_timer, activity_timer, stall_watchdog, info_timer
local request_seek, clear

local filters_reset   = {["lavfi-crop"] = true, ["crop"] = true}
local filters_runtime = {["hflip"] = true, ["vflip"] = true}
local filters_all     = {["hflip"] = true, ["vflip"] = true, ["lavfi-crop"] = true, ["crop"] = true}
local tone_mappings   = {none = true, clip = true, linear = true, gamma = true,
                         reinhard = true, hable = true, mobius = true}

-- ─────────────────────────────────────────────────────────────────────────────
-- Thumbnail geometry and filters
-- ─────────────────────────────────────────────────────────────────────────────

-- Work out the true (w, h) of the rendered buffer from the file size. It can
-- differ from the request with 90/270 rotation, crops and non-square pixels.
-- Returns nil if no plausible size matches (the frame is rejected).
local function real_res(req_w, req_h, filesize)
    local count = filesize / 4
    local diff = (req_w * req_h) - count
    local video_params = properties["video-params"]
    if ((video_params and video_params.rotate or 0) % 180) == 90 then
        req_w, req_h = req_h, req_w
    end
    if diff == 0 then return req_w, req_h end

    local threshold = 5
    local long_side, short_side = math.max(req_w, req_h), math.min(req_w, req_h)
    for a = short_side, short_side - threshold, -1 do
        if a > 0 and count % a == 0 then
            local b = count / a
            if long_side - b < threshold then
                if req_h < req_w then return b, a else return a, b end
            end
        end
    end
end

-- Tone mapping algorithm the main player is using (gpu-next only).
local function vo_tone_mapping()
    local passes = mp.get_property_native("vo-passes")
    for _, pass in pairs(passes and passes.fresh or {}) do
        if pass.desc then
            local tm = pass.desc:match("([0-9a-z.-]+) tone map")
            if tm then return tm end
        end
    end
end

-- Video filter chain for the thumbnailer. `filters` selects which of the main
-- player's filters to copy; `full` adds tone mapping and the final scale/pad.
local function vf_string(filters, full)
    local vf = ""
    local crop = properties["video-crop"] or ""
    local out_params = properties["video-out-params"]

    if crop ~= "" then
        vf = "lavfi-crop=" .. crop:gsub("(%d*)x?(%d*)%+(%d+)%+(%d+)", "w=%1:h=%2:x=%3:y=%4") .. ","
        if out_params and out_params.dw and out_params.dh then
            vf = vf:gsub("w=:h=:", "w=" .. out_params.dw .. ":h=" .. out_params.dh .. ":")
        end
    end

    local vf_table = properties["vf"]
    for i = #(vf_table or {}), 1, -1 do
        local f = vf_table[i]
        if filters[f.name] then
            local args = {}
            for key, value in pairs(f.params) do args[#args + 1] = key .. "=" .. value end
            vf = vf .. f.name .. "=" .. table.concat(args, ":") .. ","
        end
    end

    local tm_opt = options.tone_mapping
    local video_params = properties["video-params"]
    if (full and tm_opt ~= "no" or tm_opt == "auto")
       and video_params and video_params.primaries == "bt.2020" then
        local tm = tm_opt
        if tm == "auto" then
            tm = last_tone_mapping or properties["tone-mapping"]
            if tm == "auto" and properties["current-vo"] == "gpu-next" then
                tm = vo_tone_mapping()
            end
        end
        if not tone_mappings[tm] then tm = "hable" end
        last_tone_mapping = tm
        vf = vf .. "zscale=transfer=linear,format=gbrpf32le,tonemap=" .. tm .. ",zscale=transfer=bt709,"
    end

    if full then
        vf = string.format("%sscale=w=%d:h=%d%s,pad=w=%d:h=%d:x=-1:y=-1,",
            vf, effective_w, effective_h, par, effective_w, effective_h)
    end
    return vf .. "format=bgra"
end

local function calc_dimensions()
    local out_params = properties["video-out-params"]
    local width, height = out_params and out_params.dw, out_params and out_params.dh
    if not width or not height then return end

    local scale = properties["display-hidpi-scale"] or 1
    if width / height > options.max_width / options.max_height then
        effective_w = math.floor(options.max_width * scale + 0.5)
        effective_h = math.floor(height / width * effective_w + 0.5)
    else
        effective_h = math.floor(options.max_height * scale + 0.5)
        effective_w = math.floor(width / height * effective_h + 0.5)
    end
    par = (out_params.par or 1) == 1 and ":force_original_aspect_ratio=decrease" or ""
end

-- ─────────────────────────────────────────────────────────────────────────────
-- Availability info for UIs
-- ─────────────────────────────────────────────────────────────────────────────

local function info(w, h)
    local rotate = properties["video-params"] and properties["video-params"].rotate
    local track = properties["current-tracks/video"]
    local image = track and track.image
    local albumart = image and track.albumart

    disabled = (w or 0) == 0 or (h or 0) == 0 or has_vid == 0
        or (properties["demuxer-via-network"] and not options.network)
        or (albumart and not options.audio)
        or (image and not albumart)
        or force_disabled

    -- video info may arrive late: re-check shortly if still incomplete
    if info_timer then
        info_timer:kill()
        info_timer = nil
    elseif has_vid == 0 or (rotate == nil and not disabled) then
        info_timer = mp.add_timeout(0.05, function() info(w, h) end)
    end

    local json = utils.format_json({
        width = w * options.scale_factor, height = h * options.scale_factor,
        scale_factor = options.scale_factor, disabled = disabled, available = true,
        socket = options.socket, thumbnail = options.thumbnail, overlay_id = options.overlay_id,
    })
    mp.command_native_async({"script-message", "thumbfast-info", json}, function() end)
end

-- ─────────────────────────────────────────────────────────────────────────────
-- Files
-- ─────────────────────────────────────────────────────────────────────────────

local function bgra_path(slot)
    return options.thumbnail .. ".bgra" .. (slot or thumb_slot)
end

local function remove_thumbnail_files()
    if file then
        file:close()
        file, file_bytes = nil, 0
    end
    os.remove(options.thumbnail)
    os.remove(bgra_path(0))
    os.remove(bgra_path(1))
end

-- Move a fresh render into the inactive slot and make it the displayed one.
local function move_file(from)
    local next_slot = 1 - thumb_slot
    local to = bgra_path(next_slot)
    if is_windows then os.remove(to) end
    os.rename(from, to)
    thumb_slot = next_slot
end

-- ─────────────────────────────────────────────────────────────────────────────
-- Thumbnailer process
-- ─────────────────────────────────────────────────────────────────────────────

local function restart_activity_timer()
    if options.quit_after_inactivity > 0 then
        activity_timer:kill()
        activity_timer:resume()
    end
end

local function spawn(time)
    if disabled then return end
    local path = properties["path"]
    if path == nil then return end

    restart_activity_timer()

    local open_filename = properties["stream-open-filename"]
    if open_filename and properties["demuxer-via-network"] and path ~= open_filename then
        path = open_filename
    end

    remove_thumbnail_files()
    has_vid = properties["vid"] or 0

    local args = {
        mpv_path, "--no-config", "--msg-level=all=no", "--idle", "--pause", "--keep-open=always",
        "--really-quiet", "--no-terminal",
        "--load-scripts=no", "--osc=no", "--ytdl=no", "--load-stats-overlay=no",
        "--load-osd-console=no", "--load-auto-profiles=no",
        "--edition=" .. (properties["edition"] or "auto"), "--vid=auto",
        "--no-sub", "--no-audio",
        "--start=" .. time, allow_fast_seek and "--hr-seek=no" or "--hr-seek=yes",
        "--ytdl-format=worst",
        "--demuxer-readahead-secs=0", "--demuxer-max-bytes=256KiB",
        "--vd-lavc-skiploopfilter=all", "--vd-lavc-software-fallback=1", "--vd-lavc-fast",
        "--vd-lavc-threads=2", "--hwdec=" .. (options.hwdec and "auto" or "no"),
        "--vf=" .. vf_string(filters_all, true),
        "--sws-scaler=fast-bilinear", "--sws-allow-zimg=no",
        "--video-rotate=" .. last_rotate,
        "--ovc=rawvideo", "--of=image2", "--ofopts=update=1", "--o=" .. options.thumbnail,
    }
    if support_media_control then
        args[#args + 1] = "--media-controls=no"
    end

    if is_windows then
        args[#args + 1] = "--input-ipc-server=" .. options.socket
    else
        local client_script_path = options.socket .. ".run"
        if not script_written then
            local f = io.open(client_script_path, "w+")
            if not f then
                mp.msg.error("client script write failed")
                return
            end
            f:write(string.format(client_script, options.socket))
            f:close()
            script_written = true
            subprocess({"chmod", "+x", client_script_path}, function() end)
        end
        args[#args + 1] = "--scripts=" .. client_script_path
    end

    args[#args + 1] = "--"
    args[#args + 1] = path

    spawned, spawn_waiting = true, true

    subprocess(args, function(success, result)
        local ok = success and (result.status == 0 or result.status == -2)
        if spawn_waiting and not ok then
            spawned, spawn_waiting = false, false
            options.tone_mapping = "no"
            mp.msg.error("mpv subprocess create failed")
            mp.commandv("show-text", "thumbfast: ERROR! cannot create mpv subprocess (check mpv_path)", 5000)
        elseif ok then
            spawn_waiting = false
        end
    end)
end

-- Send one command line to the thumbnailer's IPC pipe/socket.
local function run(command)
    if not spawned then return end

    if winapi then
        local pipe = winapi.C.CreateFileW(winapi.pipe, 0x40000000, 0, nil, 3, winapi.flags, nil)
        if pipe ~= winapi.invalid then
            local buf = command .. "\n"
            winapi.C.SetNamedPipeHandleState(pipe, winapi.nowait, nil, nil)
            winapi.C.WriteFile(pipe, buf, #buf + 1, winapi.written, nil)
            winapi.C.CloseHandle(pipe)
        end
        return
    end

    local line = command .. "\n"
    if is_windows then
        -- the pipe breaks after ~4 KiB of writes: reopen it before that
        if file and file_bytes + #line >= 4096 then
            file:close()
            file, file_bytes = nil, 0
        end
        file = file or io.open("\\\\.\\pipe\\" .. options.socket, "r+b")
    else
        file = file or io.open(options.socket, "r+")
    end
    if file then
        file:write(line)
        file:flush()
        file_bytes = file_bytes + #line
    end
end

-- ─────────────────────────────────────────────────────────────────────────────
-- Display
-- ─────────────────────────────────────────────────────────────────────────────

local function draw(w, h, script)
    if not w or not show_thumbnail then return end
    if x ~= nil then
        local sf = options.scale_factor
        local scale_w, scale_h
        if sf ~= 1 then scale_w, scale_h = w * sf, h * sf end
        mp.command_native_async({"overlay-add", options.overlay_id, x, y, bgra_path(), 0, "bgra",
                                 w, h, 4 * w, scale_w, scale_h}, function(success)
            -- overlay-add can fail if the file briefly vanished: re-render so we self-heal
            if not success and show_thumbnail and spawned and last_seek_time then
                mp.msg.warn("overlay-add failed, re-seeking")
                remove_thumbnail_files()
                if not file_timer:is_enabled() then file_timer:resume() end
                request_seek()
            end
        end)
    elseif script then
        mp.commandv("script-message-to", script, "thumbfast-render", utils.format_json({
            width = w, height = h, scale_factor = options.scale_factor, x = x, y = y,
            socket = options.socket, thumbnail = options.thumbnail, overlay_id = options.overlay_id,
        }))
    end
end

-- ─────────────────────────────────────────────────────────────────────────────
-- Seeking
-- ─────────────────────────────────────────────────────────────────────────────

local function seek(fast)
    if last_seek_time then
        run("async seek " .. last_seek_time .. (fast and " absolute+keyframes" or " absolute+exact"))
    end
end

-- Seek immediately, then keep sending precise seeks until a thumbnail arrives
-- so a stale or slow render can't leave the subprocess idle.
seek_timer = mp.add_periodic_timer(3 / 60, function()
    if seek_period_counter == 0 then
        seek(allow_fast_seek)
        seek_period_counter = 1
    elseif seek_period_counter < 3 then
        seek_period_counter = seek_period_counter + 1
    else
        seek(false)
    end
end)
seek_timer:kill()

local function kill_watchdog()
    if stall_watchdog then
        stall_watchdog:kill()
        stall_watchdog = nil
    end
end

local function start_stall_watchdog()
    kill_watchdog()
    stall_watchdog = mp.add_timeout(stall_timeout, function()
        stall_watchdog = nil
        if not spawned or not show_thumbnail then return end
        mp.msg.warn("stall detected, respawning thumbnailer")
        local seek_time = last_seek_time
        run("quit")
        clear()
        spawned = false
        if seek_time then
            spawn(seek_time)
            file_timer:resume()
        end
    end)
end

request_seek = function()
    re_seek_needed = false
    start_stall_watchdog()
    if seek_timer:is_enabled() then
        seek_period_counter = 0
    else
        seek_timer:resume()
        seek(allow_fast_seek)
        seek_period_counter = 1
    end
end

-- ─────────────────────────────────────────────────────────────────────────────
-- Thumbnail arrival
-- ─────────────────────────────────────────────────────────────────────────────

-- True if the middle 64 bytes are all zero (a black intra frame emitted by
-- hwdec before motion compensation finished).
local function looks_black(size)
    local f = io.open(options.thumbnail, "rb")
    if not f then return false end
    f:seek("set", math.floor(size / 2))
    local sample = f:read(64)
    f:close()
    return sample ~= nil and sample == string.rep("\0", #sample)
end

-- Returns true if a valid new thumbnail was accepted.
local function check_new_thumb()
    local finfo = utils.file_info(options.thumbnail)
    if not finfo then return false end
    spawn_waiting = false
    if not finfo.size or finfo.size <= 0 then return false end

    local w, h = real_res(effective_w, effective_h, finfo.size)
    if not w then return false end

    if looks_black(finfo.size) then
        mp.msg.debug("rejected all-black frame, retrying")
        os.remove(options.thumbnail)
        return false
    end

    move_file(options.thumbnail)
    real_w, real_h = w, h
    if w ~= last_real_w or h ~= last_real_h then
        last_real_w, last_real_h = w, h
        info(w, h)
    end
    if not show_thumbnail then file_timer:kill() end
    return true
end

file_timer = mp.add_periodic_timer(1 / 120, function()
    if not check_new_thumb() then return end
    seek_timer:kill()  -- got a frame: stop re-sending seeks
    draw(real_w, real_h, script_name)

    if show_thumbnail and spawned and last_seek_time then
        if re_seek_needed then
            -- verification render arrived: position confirmed
            re_seek_needed = false
            kill_watchdog()
        else
            -- the first frame may be stale: do one precise verification seek
            re_seek_needed = true
            start_stall_watchdog()
            run("async seek " .. last_seek_time .. " absolute+exact")
        end
    end
end)
file_timer:kill()

-- ─────────────────────────────────────────────────────────────────────────────
-- Public commands
-- ─────────────────────────────────────────────────────────────────────────────

clear = function()
    file_timer:kill()
    seek_timer:kill()
    restart_activity_timer()
    last_seek_time = nil
    re_seek_needed = false
    kill_watchdog()
    show_thumbnail = false
    last_x, last_y = nil, nil
    if not script_name then
        mp.command_native_async({"overlay-remove", options.overlay_id}, function() end)
    end
end

local function quit()
    activity_timer:kill()
    if show_thumbnail then
        activity_timer:resume()
        return
    end
    run("quit")
    spawned = false
    real_w, real_h = nil, nil
    clear()
end

activity_timer = mp.add_timeout(options.quit_after_inactivity, quit)
activity_timer:kill()

local function thumb(time, r_x, r_y, script)
    if disabled then return end
    time = tonumber(time)
    if time == nil then return end

    if r_x == "" or r_y == "" then
        x, y = nil, nil
    else
        x, y = math.floor(r_x + 0.5), math.floor(r_y + 0.5)
    end

    script_name = script
    if last_x ~= x or last_y ~= y or not show_thumbnail then
        show_thumbnail = true
        last_x, last_y = x, y
        draw(real_w, real_h, script)
    end

    restart_activity_timer()

    if time == last_seek_time then return end
    last_seek_time = time
    if not spawned then spawn(time) end
    if not file_timer:is_enabled() then file_timer:resume() end
    request_seek()
end

-- ─────────────────────────────────────────────────────────────────────────────
-- Tracking the main player
-- ─────────────────────────────────────────────────────────────────────────────

-- Runs when idle after property changes: re-sizes, re-spawns or pushes
-- changed filters to the thumbnailer.
local function watch_changes()
    if not dirty or not properties["video-out-params"] then return end
    dirty = false

    local old_w, old_h = effective_w, effective_h
    calc_dimensions()

    local vf_reset = vf_string(filters_reset)
    local rotate = properties["video-rotate"] or 0
    local crop = properties["video-crop"]

    local resized = old_w ~= effective_w or old_h ~= effective_h
        or last_vf_reset ~= vf_reset
        or (last_rotate % 180) ~= (rotate % 180)
        or par ~= last_par or last_crop ~= crop

    if resized then
        last_rotate = rotate
        info(effective_w, effective_h)
    elseif last_has_vid ~= has_vid and has_vid ~= 0 then
        info(effective_w, effective_h)
    end

    if spawned then
        if resized then
            -- the subprocess output size can't change: restart it
            local seek_time = last_seek_time
            run("quit")
            clear()
            spawned = false
            spawn(seek_time or mp.get_property_number("time-pos", 0))
            file_timer:resume()
        else
            if rotate ~= last_rotate then run("set video-rotate " .. rotate) end
            local vf_runtime = vf_string(filters_runtime)
            if vf_runtime ~= last_vf_runtime then
                run("vf set " .. vf_string(filters_all, true))
                last_vf_runtime = vf_runtime
            end
        end
    else
        last_vf_runtime = vf_string(filters_runtime)
    end

    last_vf_reset, last_rotate, last_par, last_crop = vf_reset, rotate, par, crop
    last_has_vid = has_vid

    if not spawned and not disabled and options.spawn_first and resized then
        spawn(mp.get_property_number("time-pos", 0))
        file_timer:resume()
    end
end

local function update_property(name, value)
    properties[name] = value
end

local function update_property_dirty(name, value)
    properties[name] = value
    dirty = true
    if name == "tone-mapping" then last_tone_mapping = nil end
end

-- Forward a property change to the thumbnailer (vid / edition).
local function sync_changes(prop, val)
    properties[prop] = val
    if val == nil then return end

    if type(val) == "boolean" then  -- vid=no is reported as false
        if prop == "vid" then
            has_vid, last_has_vid = 0, 0
            info(effective_w, effective_h)
            clear()
            return
        end
        val = val and "yes" or "no"
    end
    if prop == "vid" then has_vid = 1 end
    if not spawned then return end

    run("set " .. prop .. " " .. val)
    dirty = true
end

local function file_load()
    clear()
    spawned = false
    real_w, real_h, last_real_w, last_real_h = nil, nil, nil, nil
    last_tone_mapping, last_seek_time = nil, nil
    thumb_slot = 0
    if info_timer then
        info_timer:kill()
        info_timer = nil
    end
    calc_dimensions()
    info(effective_w, effective_h)
end

local function shutdown()
    run("quit")
    remove_thumbnail_files()
    if not is_windows then
        os.remove(options.socket)
        os.remove(options.socket .. ".run")
    end
end

for _, prop in ipairs({"display-hidpi-scale", "video-out-params", "video-params", "vf", "tone-mapping"}) do
    mp.observe_property(prop, "native", update_property_dirty)
end
for _, prop in ipairs({"demuxer-via-network", "stream-open-filename", "current-vo", "video-rotate",
                       "video-crop", "path", "current-tracks/video"}) do
    mp.observe_property(prop, "native", update_property)
end
mp.observe_property("vid", "native", sync_changes)
mp.observe_property("edition", "native", sync_changes)
mp.observe_property("duration", "native", function(_, val)
    allow_fast_seek = (val or 30) >= 30
end)

mp.register_script_message("thumb", thumb)
mp.register_script_message("clear", clear)
mp.register_event("file-loaded", file_load)
mp.register_event("shutdown", shutdown)
mp.register_idle(watch_changes)
