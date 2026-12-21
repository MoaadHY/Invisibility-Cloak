-- Invisibility Cloak for Resident Evil Requiem (REFramework).
if not string.find(package.path, "reframework/autorun/?.lua", 1, true) then
    package.path = package.path .. ";reframework/autorun/?.lua;reframework/autorun/?/init.lua"
end

local config = require("invisibility_cloak.config")
local dlog = require("invisibility_cloak.log")
local bridge = require("invisibility_cloak.bridge")
local cloak = require("invisibility_cloak.cloak")
local stealth = require("invisibility_cloak.stealth")
local visuals = require("invisibility_cloak.visuals")
local ui = require("invisibility_cloak.ui")

local cfg = config.load()
dlog.configure(cfg)
dlog.info("Invisibility Cloak %s loaded", config.VERSION)

bridge.install_hooks()
stealth.install_hooks(cfg)

local toggle_was_down = false
local seen_shells = bridge.shell_events
local last_now = nil
local last_game = nil

-- Edge-triggered hotkey: keyboard key or the full controller combo.
local function read_toggle()
    local key_down = false
    if not bridge.is_menu_open() and not ui.binding_key then
        key_down = bridge.is_key_down(cfg.toggle_key)
    end
    local pad_down = false
    if cfg.pad_enabled and cfg.pad_combo ~= 0 then
        local bits = bridge.get_pad_buttons()
        pad_down = (bits & cfg.pad_combo) == cfg.pad_combo
    end
    local down = key_down or pad_down
    local pressed = down and not toggle_was_down
    toggle_was_down = down
    return pressed
end

local function restore_everything(reason)
    pcall(stealth.release_all, reason)
    pcall(visuals.restore_all)
end

local last_error = nil
local function guarded(fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then
        err = tostring(err)
        if err ~= last_error then
            last_error = err
            dlog.error("%s", err)
        end
        cloak.force_off("error")
        restore_everything("error")
    end
    return ok
end

local function frame(now)
    local dt = (last_now ~= nil and now >= last_now) and (now - last_now) or 0
    last_now = now

    bridge.begin_frame()
    local game = bridge.get_game_state()
    if game ~= last_game then
        if game == "paused" then
            dlog.info("game state %s -> paused (%s)", tostring(last_game), bridge.debug.pause_why)
        else
            dlog.info("game state %s -> %s", tostring(last_game), game)
        end
        last_game = game
    end

    local toggle = read_toggle()
    local attacking = false
    local attack_event = false
    if game == "ok" then
        attacking = bridge.is_player_attacking()
        attack_event = bridge.shell_events ~= seen_shells
    end
    seen_shells = bridge.shell_events

    local was = cloak.active
    cloak.update(dt, { game = game, toggle = toggle, attacking = attacking, attack_event = attack_event }, cfg)
    if cloak.changed then
        if cloak.active then
            dlog.info("cloak ON (energy %d%%)", math.floor(cloak.energy * 100 + 0.5))
        else
            dlog.info("cloak OFF: %s (energy %d%%)", cloak.last_reason, math.floor(cloak.energy * 100 + 0.5))
            visuals.on_cloak_event(cloak.last_reason)
        end
    elseif cloak.denied then
        visuals.on_cloak_event("denied")
    end
    if was and not cloak.active then
        stealth.release_all("cloak " .. cloak.last_reason)
    end

    stealth.update(now, cfg, cloak.active and game ~= "not_ready")
    visuals.update(cfg, dt, now, cloak, game)
end

re.on_frame(function()
    local now = os.clock()
    config.flush(cfg, now)
    local was_binding = ui.binding_key
    ui.poll_binding(cfg, now)
    if was_binding and not ui.binding_key then toggle_was_down = true end
    if cfg.enabled or cloak.active or stealth.is_busy() or visuals.is_busy() then
        guarded(frame, now)
    else
        last_now = now
    end
    dlog.flush()
end)

re.on_draw_ui(function()
    ui.draw_menu(cfg)
end)

re.on_script_reset(function()
    cloak.force_off("script reset")
    restore_everything("script reset")
    config.flush(cfg, nil, true)
    dlog.info("scripts reset: everything restored")
    dlog.flush(true)
end)
