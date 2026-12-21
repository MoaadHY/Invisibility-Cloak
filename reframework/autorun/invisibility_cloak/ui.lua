-- REFramework menu: Script Generated UI -> Invisibility Cloak.
local config = require("invisibility_cloak.config")
local bridge = require("invisibility_cloak.bridge")
local cloak = require("invisibility_cloak.cloak")
local stealth = require("invisibility_cloak.stealth")
local dlog = require("invisibility_cloak.log")

local M = {}

M.binding_key = false     -- waiting for a key press to bind
local bind_armed = false  -- the key that opened the binding must be released first
local last_ui_error = nil

local function report_ui_error(err)
    err = tostring(err)
    if err ~= last_ui_error then
        last_ui_error = err
        dlog.error("UI: %s", err)
    end
end

-- Called every frame (outside the menu draw) so binding works while the menu is open.
function M.poll_binding(cfg, now)
    if not M.binding_key then return end
    local vk = bridge.first_key_down()
    if not bind_armed then
        if vk == nil then bind_armed = true end
        return
    end
    if vk ~= nil then
        cfg.toggle_key = vk
        M.binding_key = false
        bind_armed = false
        config.mark_dirty(now)
        dlog.info("toggle key set to %s", bridge.key_name(vk))
    end
end

local function slider_float(cfg, label, key, fmt)
    local r = config.LIMITS[key]
    local changed, v = imgui.slider_float(label, cfg[key], r[1], r[2], fmt or "%.2f")
    if changed then cfg[key] = v end
    return changed
end

local function checkbox(cfg, label, key)
    local changed, v = imgui.checkbox(label, cfg[key])
    if changed then cfg[key] = v end
    return changed
end

local function combo(cfg, label, key, items)
    local changed, v = imgui.combo(label, cfg[key], items)
    if changed then cfg[key] = v end
    return changed
end

local function draw_controls(cfg)
    local changed = false
    if M.binding_key then
        imgui.text("Press any key... (Esc can't be used)")
        if imgui.button("Cancel") then M.binding_key = false end
    else
        imgui.text("Keyboard toggle: " .. bridge.key_name(cfg.toggle_key))
        imgui.same_line()
        if imgui.button("Change key") then
            M.binding_key = true
            bind_armed = false
        end
    end
    changed = checkbox(cfg, "Controller toggle", "pad_enabled") or changed
    if cfg.pad_enabled then
        imgui.text("Controller combo (press these together):")
        for _, b in ipairs(config.PAD_BUTTONS) do
            local on = (cfg.pad_combo & b[2]) ~= 0
            local c, v = imgui.checkbox(b[1], on)
            if c then
                if v then cfg.pad_combo = cfg.pad_combo | b[2] else cfg.pad_combo = cfg.pad_combo & ~b[2] end
                changed = true
            end
        end
        if cfg.pad_combo == 0 then imgui.text("No buttons picked: controller toggle does nothing.") end
    end
    return changed
end

local function draw_energy(cfg)
    local changed = false
    changed = slider_float(cfg, "Cloak duration (s)", "energy_duration", "%.0f") or changed
    changed = slider_float(cfg, "Full recharge time (s)", "recharge_duration", "%.0f") or changed
    changed = slider_float(cfg, "Recharge delay (s)", "recharge_delay", "%.1f") or changed
    return changed
end

local function draw_rules(cfg)
    local changed = false
    changed = checkbox(cfg, "Attacking ends the cloak", "break_on_attack") or changed
    changed = combo(cfg, "Bosses", "boss_mode", config.BOSS_MODES) or changed
    imgui.text("  " .. (config.BOSS_MODE_HELP[cfg.boss_mode] or ""))
    changed = checkbox(cfg, "Also hide from enemies that never lose you (scripted chases)", "override_unlosable") or changed
    changed = checkbox(cfg, "Block enemy sensor checks while cloaked", "block_sensors") or changed
    return changed
end

local function draw_look(cfg)
    local changed = false
    changed = checkbox(cfg, "Screen overlay (tint + vignette)", "overlay_enabled") or changed
    if cfg.overlay_enabled then
        changed = slider_float(cfg, "Overlay strength", "overlay_strength") or changed
    end
    changed = checkbox(cfg, "Energy bar", "hud_enabled") or changed
    if cfg.hud_enabled then
        changed = checkbox(cfg, "Always show the bar", "hud_always") or changed
        changed = slider_float(cfg, "Bar position X", "hud_x") or changed
        changed = slider_float(cfg, "Bar position Y", "hud_y") or changed
        changed = slider_float(cfg, "Bar size", "hud_scale") or changed
    end
    changed = slider_float(cfg, "Low energy warning", "low_energy") or changed
    return changed
end

local function draw_debug(cfg)
    local changed = false
    changed = checkbox(cfg, "Write log file (reframework/data/invisibility_cloak.log)", "log_to_file") or changed
    changed = checkbox(cfg, "Verbose log", "verbose_log") or changed
    local d = bridge.debug
    local st = stealth.stats
    imgui.text(string.format("Cloak: %s | energy %.2f | last off: %s", cloak.active and "ON" or "off",
        cloak.energy, cloak.last_reason))
    imgui.text(string.format("Enemies: tracked %d (full %d, sight %d) | blocked events %d | lose requests %d",
        st.tracked, st.full, st.sight, st.blocked, st.lose_requests))
    imgui.text(string.format("Flags restored %d | waiting for respawn %d", st.restored, st.leftovers))
    imgui.text(string.format("Player: shooting %s | melee %s | pause bits %s | demo %s",
        tostring(d.shooting), tostring(d.melee), tostring(d.pause_bits), tostring(d.is_demo)))
    imgui.text(string.format("Paused because: %s | clock: %s", tostring(d.pause_why), tostring(d.clock)))
    imgui.text(string.format("Shell hook: %s | calls %d | player shells %d | last owner %s",
        d.shell_hook, d.shell_calls, d.shell_player, d.last_shell_owner))
    if imgui.tree_node("Hooks") then
        for k, s in pairs(stealth.hook_status) do imgui.text(k .. ": " .. s) end
        imgui.tree_pop()
    end
    if imgui.tree_node("Recent log") then
        local lines = dlog.lines
        for i = math.max(1, #lines - 40), #lines do imgui.text(lines[i]) end
        imgui.tree_pop()
    end
    return changed
end

local function section(title, fn, cfg)
    local changed = false
    if imgui.tree_node(title) then
        local ok, res = pcall(fn, cfg)
        imgui.tree_pop()
        if ok then changed = res else report_ui_error(res) end
    end
    return changed
end

function M.draw_menu(cfg)
    if imgui == nil then return end
    if not imgui.tree_node("Invisibility Cloak") then return end
    local ok, err = pcall(function()
        local changed = false
        local c, v = imgui.checkbox("Enable Invisibility Cloak", cfg.enabled)
        if c then cfg.enabled = v; changed = true end
        imgui.text(string.format("v%s | Toggle: %s%s", config.VERSION, bridge.key_name(cfg.toggle_key),
            cfg.pad_enabled and " / controller combo" or ""))
        changed = section("Controls", draw_controls, cfg) or changed
        changed = section("Energy", draw_energy, cfg) or changed
        changed = section("Rules", draw_rules, cfg) or changed
        changed = section("Look", draw_look, cfg) or changed
        changed = section("Debug", draw_debug, cfg) or changed
        if imgui.button("Reset to defaults") then
            config.reset(cfg)
            changed = true
        end
        if changed then
            config.sanitize(cfg)
            dlog.configure(cfg)
            config.mark_dirty(os.clock())
        end
    end)
    imgui.tree_pop()
    if not ok then report_ui_error(err) end
end

return M
