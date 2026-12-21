-- Makes enemies unable to detect the player while the cloak is on.
--
-- RE9 enemies carry two components on their root GameObject:
--   app.TargetSensor        sight / peripheral sight / hearing / touch / flashlight checks
--   app.FindStateController turns sensor events into Find / Vigilance / Unfind, with an attention gauge
--
-- While cloaked, each affected enemy gets a level:
--   "full"  every stimulus is ignored, find requests are refused, and enemies that already found
--           the player are told to lose them (IsTargetUnFind set, IsTargetUnlosable cleared).
--   "sight" (bosses in Partial mode) only sight-based detection is blocked.
-- Hooks only look up the component's address in a table, so they cost almost nothing.
-- Flags this module sets are recorded and put back when the cloak ends.
local bridge = require("invisibility_cloak.bridge")
local dlog = require("invisibility_cloak.log")

local M = {}

local FIND_STATE_UNFIND = 0
local SOURCE_SIGHT = 2
local REFRESH_INTERVAL = 0.25
local LOSE_INTERVAL = 0.5
local MAX_LEFTOVERS = 256

-- fsc / sensor address -> level ("full" | "sight"); read by hooks. Never reassigned.
local fsc_level = {}
local sensor_level = {}
-- enemy GameObject address -> entry (enemies seen in the latest scan)
local entries = {}
-- enemy GameObject address -> { fsc_addr, owned, name }: flags we set on an enemy that despawned
-- before we could put them back. Its objects may be gone, so nothing is called on them; if the
-- pooled GameObject spawns again, the flags are restored through its fresh components.
local leftovers = {}
local leftover_count = 0
local active = false
local last_refresh = -100.0

M.stats = { tracked = 0, full = 0, sight = 0, leftovers = 0, blocked = 0, lose_requests = 0, restored = 0 }
M.hook_status = {}

local function addr_of_arg(p)
    if p == nil then return nil end
    local ok, v = pcall(sdk.to_int64, p)
    if ok and type(v) == "number" then return math.tointeger(v) end
    return nil
end

local function level_for(enemy, cfg)
    if not enemy.boss then return "full" end
    local mode = cfg.boss_mode
    if mode == 3 then return "full" end
    if mode == 2 then return "sight" end
    return nil
end

---------------------------------------------------------------- flag ownership

-- Sets a bool property on the controller and records the old value, unless the game already
-- has it at the wanted value (then the game owns it and we leave it alone).
local function take_flag(fsc, owned, name, prop, want)
    if owned[prop] ~= nil then return end
    local ok, cur = bridge.safe_call(fsc, "get_" .. prop)
    if not ok or type(cur) ~= "boolean" then return end
    if cur == want then return end
    local ok_s = bridge.safe_call(fsc, "set_" .. prop, want)
    if ok_s then
        owned[prop] = want
        dlog.debug("%s: %s %s -> %s", name, prop, tostring(cur), tostring(want))
    end
end

-- Puts back one flag we set; skips it if the game changed it in the meantime.
local function release_flag(fsc, owned, prop)
    local want = owned[prop]
    if want == nil then return end
    local ok, cur = bridge.safe_call(fsc, "get_" .. prop)
    if ok and cur == want then
        if bridge.safe_call(fsc, "set_" .. prop, not want) then
            M.stats.restored = M.stats.restored + 1
            owned[prop] = nil
        end
    elseif ok then
        owned[prop] = nil -- the game changed it since: it owns the flag now
    end
end

-- Puts back flags we set; skips any the game changed in the meantime. A flag whose read or
-- write failed stays in owned so it is tried again. Returns true when nothing is left.
-- Only ever called with a component taken from the current scan.
local function release_flags(fsc, owned)
    for prop in pairs(owned) do
        release_flag(fsc, owned, prop)
    end
    return next(owned) == nil
end

local function request_lose(e, state)
    bridge.safe_call(e.fsc, "requestLose")
    bridge.safe_call(e.fsc, "set_AttentionGauge", 0.0)
    M.stats.lose_requests = M.stats.lose_requests + 1
    if not e.logged_lose then
        e.logged_lose = true
        dlog.info("%s was tracking you (state %d): lose requested", e.name, state)
    end
end

local function apply(e, now, cfg)
    if e.fsc == nil then return end
    if e.level == "full" then
        take_flag(e.fsc, e.owned, e.name, "IsTargetUnFind", true)
        if cfg.override_unlosable then
            take_flag(e.fsc, e.owned, e.name, "IsTargetUnlosable", false)
        elseif e.owned.IsTargetUnlosable ~= nil then
            release_flag(e.fsc, e.owned, "IsTargetUnlosable")
        end
        if now - (e.last_lose or -100.0) >= LOSE_INTERVAL or now < (e.last_lose or 0) then
            e.last_lose = now
            local ok, state = bridge.safe_call(e.fsc, "get_State")
            if ok and type(state) == "number" and state ~= FIND_STATE_UNFIND then
                request_lose(e, state)
            end
        end
    elseif not e.sight_lost then
        -- Partial (bosses): lose you once when the cloak starts; noise or touch can find you again.
        e.sight_lost = true
        local ok, state = bridge.safe_call(e.fsc, "get_State")
        if ok and type(state) == "number" and state ~= FIND_STATE_UNFIND then
            request_lose(e, state)
        end
    end
end

---------------------------------------------------------------- tracking

local function unlevel(e)
    if e.fsc_addr then fsc_level[e.fsc_addr] = nil end
    if e.sensor_addr then sensor_level[e.sensor_addr] = nil end
end

-- Keeps flags we still owe an enemy without touching its objects. They are put back the next
-- time a scan lists that GameObject with the same FindStateController.
local function keep_leftover(addr, e)
    if next(e.owned) == nil or e.fsc_addr == nil then return end
    local lo = leftovers[addr]
    if lo == nil then
        if leftover_count >= MAX_LEFTOVERS then
            dlog.warn("too many enemies to restore later: %s dropped", e.name or "?")
            return
        end
        leftover_count = leftover_count + 1
        leftovers[addr] = { fsc_addr = e.fsc_addr, owned = e.owned, name = e.name }
    elseif lo.fsc_addr == e.fsc_addr then
        for prop, want in pairs(e.owned) do lo.owned[prop] = want end
    else
        leftovers[addr] = { fsc_addr = e.fsc_addr, owned = e.owned, name = e.name }
    end
end

-- The enemy vanished from the scan: keep what we owe it without touching its objects.
local function park(addr, e)
    unlevel(e)
    entries[addr] = nil
    if next(e.owned) ~= nil then
        keep_leftover(addr, e)
        dlog.info("%s despawned while cloaked: flags kept for restore", e.name or "?")
    end
end

-- Enemy is in the current scan: put its flags back and stop tracking it.
local function release_live(addr, e)
    unlevel(e)
    entries[addr] = nil
    if e.fsc ~= nil and not release_flags(e.fsc, e.owned) then
        keep_leftover(addr, e) -- a call failed: retry on the next scan
    end
end

local function new_entry(enemy)
    local fsc = bridge.get_component(enemy.go, "app.FindStateController")
    local sensor = bridge.get_component(enemy.go, "app.TargetSensor")
    local e = {
        go = enemy.go,
        ctx_addr = bridge.get_address(enemy.ctx),
        name = bridge.get_name(enemy.go),
        boss = enemy.boss,
        fsc = fsc,
        fsc_addr = bridge.get_address(fsc),
        sensor = sensor,
        sensor_addr = bridge.get_address(sensor),
        owned = {},
    }
    if fsc == nil then
        dlog.once("nofsc:" .. e.name, "%s has no FindStateController (skipped)", e.name)
    end
    dlog.debug("tracking %s%s", e.name, e.boss and " (boss)" or "")
    return e
end

-- A parked enemy is listed again (pooled respawn, or a restore that failed last time):
-- restore through its fresh FindStateController.
local function sweep_leftover(enemy)
    local lo = leftovers[enemy.addr]
    if lo == nil then return end
    local fsc = bridge.get_component(enemy.go, "app.FindStateController")
    if fsc == nil or bridge.get_address(fsc) ~= lo.fsc_addr then
        -- Same GameObject, different controller: the old one is gone, nothing to put back.
        if fsc ~= nil then
            leftovers[enemy.addr] = nil
            leftover_count = leftover_count - 1
        end
        return
    end
    if release_flags(fsc, lo.owned) then
        leftovers[enemy.addr] = nil
        leftover_count = leftover_count - 1
        dlog.info("%s: leftover flags restored", lo.name or "?")
    end
end

-- One scan of the spawned enemies. Everything that calls into enemy objects happens here,
-- right after the list was read, so no call goes to an enemy that has despawned.
local function scan(now, cfg, cloaked)
    last_refresh = now
    for _, e in pairs(entries) do e.seen = false end
    local list = bridge.get_spawned_enemies()
    for i = 1, #list do
        local enemy = list[i]
        if enemy.addr ~= nil then
            if leftover_count > 0 then sweep_leftover(enemy) end
            local e = entries[enemy.addr]
            -- Verify the cached FindStateController still belongs to this live GameObject before
            -- touching it; a pooled GameObject can come back with a different controller or enemy.
            if e ~= nil then
                local live_fsc = bridge.get_component(enemy.go, "app.FindStateController")
                if bridge.get_address(live_fsc) ~= e.fsc_addr then
                    unlevel(e)
                    entries[enemy.addr] = nil
                    if live_fsc == nil and next(e.owned) ~= nil then keep_leftover(enemy.addr, e) end
                    e = nil
                else
                    e.fsc = live_fsc
                    if e.ctx_addr ~= bridge.get_address(enemy.ctx) then
                        release_live(enemy.addr, e)
                        e = nil
                    end
                end
            end
            local level = nil
            if cloaked and not enemy.dead then level = level_for(enemy, cfg) end
            if level == nil then
                if e ~= nil then release_live(enemy.addr, e) end
            else
                if e == nil then
                    e = new_entry(enemy)
                    entries[enemy.addr] = e
                end
                if level ~= "full" and e.fsc ~= nil and next(e.owned) ~= nil then release_flags(e.fsc, e.owned) end
                e.level = level
                e.seen = true
                if e.fsc_addr then fsc_level[e.fsc_addr] = level end
                if e.sensor_addr then sensor_level[e.sensor_addr] = level end
                apply(e, now, cfg)
            end
        end
    end
    for addr, e in pairs(entries) do
        if not e.seen then park(addr, e) end
    end
    local st = M.stats
    st.tracked, st.full, st.sight = 0, 0, 0
    for _, e in pairs(entries) do
        st.tracked = st.tracked + 1
        if e.level == "full" then st.full = st.full + 1 else st.sight = st.sight + 1 end
    end
    st.leftovers = leftover_count
end

---------------------------------------------------------------- public

function M.update(now, cfg, cloaked)
    if not cloaked then
        if active then M.release_all("cloak off") end
        if leftover_count > 0 and (now - last_refresh >= REFRESH_INTERVAL or now < last_refresh) then
            scan(now, cfg, false)
        end
        return
    end
    if not active then
        if cfg.block_sensors and M.install_sensor_hooks then M.install_sensor_hooks(cfg) end
        active = true
        last_refresh = -100.0
        for _, e in pairs(entries) do e.sight_lost = nil end
    end
    if now - last_refresh >= REFRESH_INTERVAL or now < last_refresh then
        scan(now, cfg, true)
    end
end

-- Called when the cloak ends, on errors and on script reset: every flag goes back.
-- A fresh scan decides which enemies are still there; the rest are parked as leftovers.
function M.release_all(reason)
    local n = 0
    for _ in pairs(entries) do n = n + 1 end
    active = false
    -- Hooks stop acting at once.
    for k in pairs(fsc_level) do fsc_level[k] = nil end
    for k in pairs(sensor_level) do sensor_level[k] = nil end
    if n == 0 and leftover_count == 0 then return end
    local ok, err = pcall(scan, os.clock(), { boss_mode = 1 }, false)
    if not ok then dlog.error("release scan failed: %s", tostring(err)) end
    -- Anything still listed (scan failed) is parked without calls.
    for addr, e in pairs(entries) do park(addr, e) end
    if n > 0 then dlog.info("released %d enemies (%s)", n, tostring(reason)) end
end

function M.is_active() return active end
-- True while hooks act or flags are still owed to a despawned enemy (the frame loop must keep running).
function M.is_busy() return active or leftover_count > 0 end

---------------------------------------------------------------- hooks

local SKIP = nil

local function skip_if(level_tbl, need_full)
    return function(args)
        if not active or args == nil then return end
        local lvl = level_tbl[addr_of_arg(args[2])]
        if lvl == nil then return end
        if need_full and lvl ~= "full" then return end
        M.stats.blocked = M.stats.blocked + 1
        return SKIP
    end
end

local function pass_through(retval) return retval end

local function hook(type_name, method_name, pre)
    local key = type_name .. ":" .. method_name
    local td = sdk.find_type_definition(type_name)
    local m = td and td:get_method(method_name)
    if m == nil then
        M.hook_status[key] = "missing"
        dlog.warn("hook target %s not found", key)
        return
    end
    local ok, err = pcall(sdk.hook, m, pre, pass_through)
    M.hook_status[key] = ok and "ok" or ("failed: " .. tostring(err))
    if not ok then dlog.warn("hook %s failed: %s", key, tostring(err)) end
end

local function log_hook_summary(what)
    local ok_n, bad = 0, 0
    for _, st in pairs(M.hook_status) do
        if st == "ok" then ok_n = ok_n + 1 else bad = bad + 1 end
    end
    dlog.info("%s: %d ok, %d missing/failed", what, ok_n, bad)
end

local hooks_installed = false
function M.install_hooks(cfg_ref)
    if hooks_installed then return end
    hooks_installed = true
    SKIP = sdk.PreHookResult.SKIP_ORIGINAL

    local FSC = "app.FindStateController"
    -- Sensor events delivered to the find controller.
    hook(FSC, "onSightTarget", skip_if(fsc_level, false))
    hook(FSC, "onAroundSightTarget", skip_if(fsc_level, false))
    hook(FSC, "onFlashLightSensed", skip_if(fsc_level, false))
    hook(FSC, "OnHearSound", skip_if(fsc_level, true))
    hook(FSC, "OnTouchTarget", skip_if(fsc_level, true))
    hook(FSC, "forceFindOnSpawn", skip_if(fsc_level, true))

    -- Direct find requests (damage, other enemies calling out, scripts). Sight-level enemies
    -- only refuse sight-based ones.
    local function find_gate(args)
        if not active or args == nil then return end
        local lvl = fsc_level[addr_of_arg(args[2])]
        if lvl == nil then return end
        if lvl == "sight" then
            local src = addr_of_arg(args[3])
            if src == nil or (src & 0xFFFFFFFF) ~= SOURCE_SIGHT then return end
        end
        M.stats.blocked = M.stats.blocked + 1
        return SKIP
    end
    hook(FSC, "find", find_gate)
    hook(FSC, "requestFind", find_gate)

    log_hook_summary("stealth hooks")
end

-- The sensor checks run per enemy all the time, so their hooks are only added the first time
-- the cloak turns on with "Block enemy sensor checks" set (hooks can't be removed again).
local sensor_hooks_installed = false
local function install_sensor_hooks(cfg_ref)
    if sensor_hooks_installed or not hooks_installed then return end
    sensor_hooks_installed = true
    local function sensor_gate(need_full)
        return function(args)
            if not active or not cfg_ref.block_sensors or args == nil then return end
            local lvl = sensor_level[addr_of_arg(args[2])]
            if lvl == nil then return end
            if need_full and lvl ~= "full" then return end
            return SKIP
        end
    end
    local TS = "app.TargetSensor"
    hook(TS, "checkSightSensor", sensor_gate(false))
    hook(TS, "checkPeripherelSightSensor", sensor_gate(false))
    hook(TS, "checkFlashLightSensor", sensor_gate(false))
    hook(TS, "checkHearingSensor", sensor_gate(true))
    hook(TS, "checkTouchSensor", sensor_gate(true))
    log_hook_summary("sensor hooks added")
end
M.install_sensor_hooks = install_sensor_hooks

return M
