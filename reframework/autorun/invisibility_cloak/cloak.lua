-- Cloak state and energy. Pure logic: no game calls, so it can be tested offline.
--
-- Rules:
--   * The hotkey turns the cloak on (any energy above 0) or off.
--   * Energy drains only while the cloak is on, and refills slowly while it is off.
--   * When energy runs out the cloak turns off; it never comes back by itself.
--   * Attacking while cloaked turns it off (if break_on_attack); it never comes back by itself.
--   * Menus and pause freeze everything. Cutscenes, death and loading turn it off.
local M = {}

M.active = false
M.energy = 1.0
M.since_off = 1e9        -- seconds since the cloak last turned off
M.on_time = 0.0          -- seconds since the cloak last turned on
M.last_reason = "none"   -- why it last turned off
M.changed = false        -- true for the frame the state flipped
M.denied = false         -- true for the frame a toggle was refused (no energy)

-- An attack that is already running when the cloak turns on (holding the trigger, a melee swing
-- in progress) is ignored until it ends; anything after that counts.
local carry_attack = false

local EPS = 1e-6

function M.reset()
    M.active = false
    M.energy = 1.0
    M.since_off = 1e9
    M.on_time = 0.0
    M.last_reason = "none"
    M.changed = false
    M.denied = false
    carry_attack = false
end

local function turn_off(reason)
    if not M.active then return end
    M.active = false
    M.since_off = 0.0
    M.last_reason = reason
    M.changed = true
    carry_attack = false
end

local function turn_on(attacking_now)
    M.active = true
    M.on_time = 0.0
    M.changed = true
    carry_attack = attacking_now == true
end

function M.force_off(reason)
    turn_off(reason or "forced")
end

-- inp fields:
--   game: "ok" | "paused" | "cutscene" | "not_ready"
--   toggle: true on the frame the hotkey was pressed
--   attacking: player is shooting / swinging this frame (state flag)
--   attack_event: a one-shot attack happened this frame (thrown item, projectile)
-- cfg: config table (energy_duration, recharge_duration, recharge_delay, break_on_attack, enabled)
function M.update(dt, inp, cfg)
    M.changed = false
    M.denied = false
    if type(dt) ~= "number" or dt ~= dt or dt < 0 then dt = 0 end
    if dt > 0.25 then dt = 0.25 end -- hitches and alt-tab don't drain the bar in one go

    if not cfg.enabled then
        turn_off("disabled")
        return
    end

    local game = inp.game
    if game == "not_ready" or game == "cutscene" then
        turn_off(game)
        return
    end
    if game == "paused" then
        return
    end

    if type(M.energy) ~= "number" or M.energy ~= M.energy then M.energy = 0.0 end
    M.energy = math.max(0.0, math.min(1.0, M.energy))

    if inp.toggle then
        if M.active then
            turn_off("manual")
            return
        elseif M.energy > EPS then
            turn_on(inp.attacking)
            return
        else
            M.denied = true
        end
    end

    if M.active then
        M.on_time = M.on_time + dt
        if carry_attack and not inp.attacking then
            carry_attack = false
        end
        if cfg.break_on_attack then
            if inp.attack_event or (inp.attacking and not carry_attack) then
                turn_off("attack")
                return
            end
        end
        local dur = cfg.energy_duration
        if type(dur) == "number" and dur == dur and dur > 0 then
            M.energy = math.max(0.0, M.energy - dt / dur)
        end
        if M.energy <= EPS then
            M.energy = 0.0
            turn_off("empty")
        end
    else
        M.since_off = M.since_off + dt
        local delay = cfg.recharge_delay
        local rdur = cfg.recharge_duration
        if type(delay) ~= "number" or delay ~= delay or delay < 0 then delay = 0.0 end
        if M.since_off >= delay and M.energy < 1.0 and type(rdur) == "number" and rdur == rdur and rdur > 0 then
            M.energy = math.min(1.0, M.energy + dt / rdur)
        end
    end
end

return M
