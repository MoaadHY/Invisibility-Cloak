local M = {}

M.VERSION = "0.1.0"

local CONFIG_FILE = "invisibility_cloak.json"
-- Slider drags change values every frame; write the file once things settle instead.
local SAVE_DELAY = 0.5
local dirty_since = nil

M.BOSS_MODES = { "Off", "Partial", "Full" }
M.BOSS_MODE_HELP = {
    "Bosses ignore the cloak and see you normally.",
    "Bosses can't see you, but they still hear you, feel you and react to damage.",
    "Bosses can't detect you at all, the same as regular enemies.",
}

-- Controller buttons (via.hid.GamePadButton bits).
M.PAD_BUTTONS = {
    { "L3 (left stick click)", 4096 },
    { "R3 (right stick click)", 8192 },
    { "LB / L1", 256 },
    { "RB / R1", 1024 },
    { "LT / L2", 512 },
    { "RT / R2", 2048 },
    { "D-pad Up", 1 },
    { "D-pad Down", 2 },
    { "D-pad Left", 4 },
    { "D-pad Right", 8 },
    { "Y / Triangle", 16 },
    { "A / Cross", 32 },
    { "X / Square", 64 },
    { "B / Circle", 128 },
    { "View / Share", 16384 },
}

M.DEFAULTS = {
    enabled = true,

    -- Controls
    toggle_key = 0x4B,          -- K (Windows virtual-key code; V opens the map)
    pad_enabled = true,
    pad_combo = 4096 + 8192,    -- L3 + R3 pressed together

    -- Energy
    energy_duration = 20.0,     -- seconds a full bar lasts while cloaked
    recharge_duration = 60.0,   -- seconds from empty to full while uncloaked
    recharge_delay = 0.0,       -- seconds after the cloak ends before refilling starts

    -- Rules
    break_on_attack = true,     -- shooting, melee or throwing ends the cloak
    boss_mode = 1,              -- index into BOSS_MODES (Off: bosses see you)
    override_unlosable = false, -- also hide from enemies scripted to never lose you
    block_sensors = true,       -- skip enemy sight/hearing checks while cloaked

    -- Look
    overlay_enabled = true,
    overlay_strength = 0.6,
    hud_enabled = true,
    hud_always = false,         -- show the bar even when full and uncloaked
    hud_x = 0.5,
    hud_y = 0.9,
    hud_scale = 1.0,
    low_energy = 0.2,

    -- Diagnostics
    log_to_file = true,
    verbose_log = false,
    debug_panel = false,
}

-- Valid ranges for numeric settings; hand-edited or corrupted JSON gets clamped into these.
local LIMITS = {
    toggle_key = { 0x01, 0xFE },
    pad_combo = { 0, 65535 },
    energy_duration = { 3.0, 300.0 },
    recharge_duration = { 3.0, 600.0 },
    recharge_delay = { 0.0, 30.0 },
    boss_mode = { 1, #M.BOSS_MODES },
    overlay_strength = { 0.0, 1.0 },
    hud_x = { 0.0, 1.0 },
    hud_y = { 0.0, 1.0 },
    hud_scale = { 0.5, 3.0 },
    low_energy = { 0.0, 0.9 },
}
M.LIMITS = LIMITS

local INTEGER_KEYS = { toggle_key = true, pad_combo = true, boss_mode = true }

local function sanitize(cfg)
    for k, range in pairs(LIMITS) do
        local v = cfg[k]
        -- v ~= v catches NaN
        if type(v) ~= "number" or v ~= v then
            v = M.DEFAULTS[k]
        end
        v = math.max(range[1], math.min(range[2], v))
        if INTEGER_KEYS[k] then v = math.floor(v + 0.5) end
        cfg[k] = v
    end
    return cfg
end
M.sanitize = sanitize

local function copy_defaults()
    local cfg = {}
    for k, v in pairs(M.DEFAULTS) do
        cfg[k] = v
    end
    return cfg
end

function M.load()
    local cfg = copy_defaults()
    if json and json.load_file then
        local ok, loaded = pcall(json.load_file, CONFIG_FILE)
        if ok and type(loaded) == "table" then
            for k, default_val in pairs(M.DEFAULTS) do
                if type(loaded[k]) == type(default_val) then
                    cfg[k] = loaded[k]
                end
            end
        end
    end
    return sanitize(cfg)
end

function M.save(cfg)
    dirty_since = nil
    if json and json.dump_file then
        pcall(json.dump_file, CONFIG_FILE, cfg)
    end
end

function M.mark_dirty(now)
    dirty_since = now
end

-- Saves pending changes once SAVE_DELAY has passed since the last one (or right away if forced).
function M.flush(cfg, now, force)
    if dirty_since == nil then return end
    if force or now == nil or now < dirty_since or (now - dirty_since) >= SAVE_DELAY then
        M.save(cfg)
    end
end

function M.reset(cfg)
    for k, v in pairs(M.DEFAULTS) do
        cfg[k] = v
    end
    M.save(cfg)
end

return M
