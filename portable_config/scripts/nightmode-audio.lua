-- nightmode-audio.lua
-- Evens out loud and quiet parts of the sound (mpv's "dynaudnorm" filter) so dialogue stays audible
-- without explosions or music filling the room. One key toggles it; the filter's values and
-- whether it starts switched on come from script-opts/nightmode-audio.conf.

local mp = require 'mp'
local options = require 'mp.options'

-- Defaults (the same values as the commented-out lines in the conf file)
local opts = {
    enabled = true,
    on_by_default = false,
    show_message = true,
    frame_length = 250, -- f: analysis window, ms
    smoothing = 15,     -- g: Gaussian smoothing, frames (odd)
    peak = 0.9,         -- p: target peak, 0..1
    max_gain = 10,      -- m: maximum boost, x
}
options.read_options(opts, "nightmode-audio")

if not opts.enabled then
    mp.msg.info("Night mode audio is disabled in nightmode-audio.conf")
    return
end

local LABEL = "nightmode" -- the filter's name in mpv's audio filter list, so no other filter is touched

-- Keep each value inside what the filter accepts, falling back to the default (and saying so)
-- instead of letting mpv reject the whole filter.
local function clamp(name, lo, hi, default, integer)
    local v = tonumber(opts[name])
    if not v then
        mp.msg.warn(string.format("%s: '%s' is not a number, using %s", name, tostring(opts[name]), default))
        return default
    end
    if integer then v = math.floor(v + 0.5) end
    if v < lo or v > hi then
        mp.msg.warn(string.format("%s: %s is outside %s..%s, using %s", name, v, lo, hi, default))
        return default
    end
    return v
end

local f = clamp("frame_length", 10, 8000, 250, true)
local g = clamp("smoothing", 3, 301, 15, true)
if g % 2 == 0 then
    mp.msg.warn(string.format("smoothing: %d must be odd, using %d", g, g + 1))
    g = g + 1
end
local p = clamp("peak", 0, 1, 0.9)
local m = clamp("max_gain", 1, 100, 10)

local filter_spec = string.format("@%s:lavfi=[dynaudnorm=f=%d:g=%d:p=%g:m=%g]", LABEL, f, g, p, m)

-- Whether the user wants night mode on right now. Starts from the on_by_default setting and is
-- changed only by the toggle key.
local want = opts.on_by_default

local function present()
    for _, filter in ipairs(mp.get_property_native("af", {})) do
        if filter.label == LABEL then return true end
    end
    return false
end

-- Tell the right-click menu whether night mode is currently active, so it can show a tick: the menu
-- entry in input.conf reads this property (#@state=(p["user-data/nightmode-audio"] and 'checked')).
local function publish()
    mp.set_property_native("user-data/nightmode-audio", present())
end

-- Make the audio filter list match what the user wants. Something else replacing the whole list
-- (for example a profile in mpv.conf that sets af=...) removes our filter; this puts it back.
local function ensure()
    if want and not present() then
        mp.commandv("af", "add", filter_spec)
    elseif not want and present() then
        mp.commandv("af", "remove", "@" .. LABEL)
    end
    publish()
end

local function toggle()
    want = not want
    ensure()
    if opts.show_message then
        mp.osd_message("Night mode: " .. (want and "on" or "off"), 1.2)
    end
end

mp.add_key_binding(nil, "toggle", toggle)

mp.observe_property("af", "native", function() ensure() end)
mp.register_event("file-loaded", ensure)
ensure()
