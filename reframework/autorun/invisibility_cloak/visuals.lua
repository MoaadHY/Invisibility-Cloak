-- Screen overlay (black-grey tint + vignette) and HUD energy bar. The player model is not
-- changed: RE9 body and clothing materials have no transparency, so only hair could fade.
local bridge = require("invisibility_cloak.bridge")

local M = {}

---------------------------------------------------------------- helpers

-- REFramework draw colors are 0xAABBGGRR.
local function rgba(r, g, b, a)
    a = math.max(0, math.min(255, math.floor(a + 0.5)))
    return (a << 24) | (b << 16) | (g << 8) | r
end

local function rect(x, y, w, h, col)
    if w <= 0 or h <= 0 then return end
    pcall(draw.filled_rect, x, y, w, h, col)
end

local function text(s, x, y, col)
    pcall(draw.text, s, x, y, col)
end

local function can_draw()
    return draw ~= nil and draw.filled_rect ~= nil
end

---------------------------------------------------------------- overlay

local fade_t = 0.0        -- 0 = no overlay, 1 = full overlay (eases in and out)
local flash_t = 0.0       -- short light flash when the cloak breaks
local deny_t = 0.0        -- bar flashes red when there is no energy to turn on
local FADE_SPEED = 4.0    -- 0.25 s ease
local VIGNETTE_BANDS = 14

function M.on_cloak_event(kind)
    if kind == "attack" or kind == "empty" then flash_t = 1.0 end
    if kind == "denied" then deny_t = 1.0 end
end

local function draw_vignette(w, h, max_a)
    local depth = math.min(w, h) * 0.24
    local step = depth / VIGNETTE_BANDS
    for i = 0, VIGNETTE_BANDS - 1 do
        local k = (VIGNETTE_BANDS - i) / VIGNETTE_BANDS
        local col = rgba(6, 7, 9, max_a * k * k)
        local inset = i * step
        local iw = w - 2 * inset
        local ih = h - 2 * inset
        rect(inset, inset, iw, step, col)                        -- top
        rect(inset, h - inset - step, iw, step, col)             -- bottom
        rect(inset, inset + step, step, ih - 2 * step, col)      -- left
        rect(w - inset - step, inset + step, step, ih - 2 * step, col) -- right
    end
end

local function draw_overlay(cfg, w, h, now, energy, active)
    local strength = cfg.overlay_strength
    if strength <= 0 then return end
    local t = fade_t
    -- Black-grey tint over the whole screen.
    rect(0, 0, w, h, rgba(18, 20, 24, 95 * strength * t))
    -- Low energy: the vignette pulses.
    local pulse = 1.0
    if active and energy < cfg.low_energy then
        pulse = 1.0 + 0.45 * (0.5 + 0.5 * math.sin(now * 7.0))
    end
    draw_vignette(w, h, math.min(255, 150 * strength * t * pulse))
end

---------------------------------------------------------------- HUD bar

local function draw_hud(cfg, w, h, energy, active, now)
    local s = cfg.hud_scale
    local bw, bh = 240 * s, 8 * s
    local x = cfg.hud_x * w - bw * 0.5
    local y = cfg.hud_y * h
    x = math.max(4, math.min(w - bw - 4, x))
    y = math.max(20, math.min(h - bh - 4, y))

    local label, col
    if active then
        label, col = "CLOAK ACTIVE", rgba(210, 214, 222, 255)
    elseif energy <= 0 then
        label, col = "CLOAK EMPTY", rgba(200, 80, 70, 255)
    elseif energy < 1.0 then
        label, col = "CLOAK RECHARGING", rgba(130, 150, 175, 255)
    else
        label, col = "CLOAK READY", rgba(170, 180, 195, 255)
    end
    if active and energy < cfg.low_energy and (math.floor(now * 4) % 2 == 0) then
        col = rgba(220, 120, 90, 255)
    end
    if deny_t > 0 then col = rgba(230, 70, 60, 255) end

    rect(x - 2, y - 2, bw + 4, bh + 4, rgba(0, 0, 0, 170))
    rect(x, y, bw, bh, rgba(40, 42, 48, 200))
    rect(x, y, bw * math.max(0, math.min(1, energy)), bh, col)
    text(string.format("%s  %d%%", label, math.floor(energy * 100 + 0.5)), x, y - 18 * math.max(1, s * 0.9), col)
end

---------------------------------------------------------------- state

-- Errors and script reset.
function M.restore_all()
    fade_t = 0.0
    flash_t = 0.0
    deny_t = 0.0
end

-- True while the overlay is still fading out.
function M.is_busy()
    return fade_t > 0
end

---------------------------------------------------------------- frame

-- game: game state string; drawn only during normal play.
function M.update(cfg, dt, now, cloak, game)
    local target = (cloak.active and cfg.enabled) and 1.0 or 0.0
    if fade_t < target then
        fade_t = math.min(target, fade_t + dt * FADE_SPEED)
    elseif fade_t > target then
        fade_t = math.max(target, fade_t - dt * FADE_SPEED)
    end
    flash_t = math.max(0, flash_t - dt * 5.0)
    deny_t = math.max(0, deny_t - dt * 2.5)

    if game == "not_ready" then
        -- Loading, death: no overlay.
        fade_t = 0.0
        flash_t = 0.0
        deny_t = 0.0
        return
    end

    if game ~= "ok" or not can_draw() then return end
    local w, h = bridge.get_screen_size()
    if cfg.overlay_enabled and fade_t > 0 then
        draw_overlay(cfg, w, h, now, cloak.energy, cloak.active)
    end
    if flash_t > 0 and cfg.overlay_enabled then
        rect(0, 0, w, h, rgba(200, 205, 215, 70 * flash_t))
    end
    if cfg.hud_enabled and (cfg.hud_always or cloak.active or cloak.energy < 1.0 or deny_t > 0) then
        draw_hud(cfg, w, h, cloak.energy, cloak.active, now)
    end
end

return M
