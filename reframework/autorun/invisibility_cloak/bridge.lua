-- Every RE9-specific SDK lookup lives here. Type and method names come from the game's type
-- database (re9.exe, TDB v83). All calls are guarded: a missing method logs once and degrades.
local dlog = require("invisibility_cloak.log")

local M = {}

local char_mgr = nil
local gui_mgr = nil
local pause_mgr = nil
local game_clock = nil

M.debug = {
    pause_bits = 0,
    pause_why = "none",
    clock = "not found",
    is_demo = false,
    shooting = false,
    melee = false,
    shell_hook = "none",
    shell_calls = 0,
    shell_player = 0,
    last_shell_owner = "none",
}

local function invoke_call(obj, method, ...) return obj:call(method, ...) end
local function invoke_field(obj, field) return obj:get_field(field) end
local function invoke_address(obj) return obj:get_address() end
local function invoke_td(obj) return obj:get_type_definition() end
local function invoke_full_name(td) return td:get_full_name() end

local function safe_call(obj, method, ...)
    if obj == nil then return false, nil end
    return pcall(invoke_call, obj, method, ...)
end
M.safe_call = safe_call

local function safe_field(obj, field)
    if obj == nil then return false, nil end
    return pcall(invoke_field, obj, field)
end

function M.get_address(obj)
    if obj == nil then return nil end
    local ok, addr = pcall(invoke_address, obj)
    if ok and addr ~= nil then return addr end
    return nil
end

function M.get_type_name(obj)
    if obj == nil then return "" end
    local ok, td = pcall(invoke_td, obj)
    if not ok or td == nil then return "" end
    local ok2, name = pcall(invoke_full_name, td)
    return (ok2 and name) or ""
end

function M.get_name(go)
    local ok, name = safe_call(go, "get_Name")
    if ok and type(name) == "string" then return name end
    return "?"
end

-- Managed singletons can be rebuilt (title screen, loading a save), so look them up every frame.
function M.begin_frame()
    char_mgr = sdk.get_managed_singleton("app.CharacterManager")
    gui_mgr = sdk.get_managed_singleton("app.GuiManager")
    pause_mgr = sdk.get_managed_singleton("app.PauseManager")
    game_clock = sdk.get_managed_singleton("app.GameClock")
    M.player_go = nil
    M.player_go_addr = nil
    M.player_common = nil
    local pctx = M.get_player_context()
    if pctx ~= nil then
        local ok_g, go = safe_call(pctx, "get_GameObject")
        if ok_g and go ~= nil then
            M.player_go = go
            M.player_go_addr = M.get_address(go)
        end
        local ok_c, common = safe_call(pctx, "get_Common")
        if ok_c then M.player_common = common end
    end
end

function M.get_player_context()
    if char_mgr == nil then return nil end
    local ok, pctx = safe_call(char_mgr, "get_PlayerContextFast")
    if ok then return pctx end
    return nil
end

-- The pause menu and inventory don't set a PauseManager type bit, so the game clock is used too:
-- app.GameClock runs PauseSpending / SystemMenuSpending timers while those are open, and its
-- PlayableTime stops counting. Enum values are read from the game, never guessed; a value that
-- can't be read just switches that check off.
local clock_enums = nil
local function enum_value(type_name, field_name)
    local ok, v = pcall(function()
        local td = sdk.find_type_definition(type_name)
        local f = td and td:get_field(field_name)
        return f and f:get_data(nil)
    end)
    if ok and type(v) == "number" then return math.tointeger(v) end
    return nil
end

local function load_clock_enums()
    if clock_enums ~= nil then return clock_enums end
    clock_enums = {
        playable = enum_value("app.GameClock.TimeType", "PlayableTime"),
        pause = enum_value("app.GameClock.OperationTimerType", "PauseSpending"),
        menu = enum_value("app.GameClock.OperationTimerType", "SystemMenuSpending"),
    }
    dlog.info("game clock enums: PlayableTime %s, PauseSpending %s, SystemMenuSpending %s",
        tostring(clock_enums.playable), tostring(clock_enums.pause), tostring(clock_enums.menu))
    return clock_enums
end

-- PlayableTime stall: only trusted once the clock was seen ticking in steps finer than
-- STALL_TIME of real time (a coarse clock would look stalled during normal play).
local STALL_TIME = 0.1
local play_last_val, play_last_change, play_fine = nil, nil, false

local function clock_paused()
    if game_clock == nil then
        M.debug.clock = "not found"
        return nil
    end
    local e = load_clock_enums()
    if e.pause ~= nil then
        local ok, run = safe_call(game_clock, "isRunning", e.pause)
        if ok and run == true then return "pause timer" end
    end
    if e.menu ~= nil then
        local ok, run = safe_call(game_clock, "isRunning", e.menu)
        if ok and run == true then return "menu timer" end
    end
    if e.playable ~= nil then
        local ok, t = safe_call(game_clock, "getElapsedTime(app.GameClock.TimeType)", e.playable)
        local now = os.clock()
        if ok and type(t) == "number" then
            M.debug.clock = string.format("playable %s (%s)", tostring(t), play_fine and "fine" or "learning")
            if play_last_val == nil or play_last_change == nil or now < play_last_change then
                play_last_val, play_last_change = t, now
            elseif t ~= play_last_val then
                if now - play_last_change < STALL_TIME then play_fine = true end
                play_last_val, play_last_change = t, now
            elseif play_fine and now - play_last_change >= STALL_TIME then
                return "playable time stopped"
            end
        else
            M.debug.clock = "playable time unreadable"
        end
    end
    return nil
end

-- "ok" | "paused" | "cutscene" | "not_ready"
function M.get_game_state()
    local state = M.get_game_state_raw()
    if state ~= "paused" then M.debug.pause_why = "none" end
    if state ~= "ok" and M.debug.pause_why ~= "playable time stopped" then
        play_last_change = nil
    end
    return state
end

function M.get_game_state_raw()
    if char_mgr == nil then return "not_ready" end
    local ok_sr, scene_ready = safe_call(char_mgr, "get_IsSceneReady")
    if ok_sr and scene_ready == false then return "not_ready" end

    local pctx = M.get_player_context()
    if pctx == nil or M.player_go == nil then return "not_ready" end
    local ok_pd, pdead = safe_call(pctx, "get_IsDead")
    if ok_pd and pdead == true then return "not_ready" end

    local ok_cs, cs_ready = safe_call(char_mgr, "get_IsReadyToEndOfCutScene")
    if ok_cs and cs_ready == false then return "cutscene" end

    if gui_mgr ~= nil then
        local _, is_demo = safe_call(gui_mgr, "get_IsDemoPlaying")
        M.debug.is_demo = (is_demo == true)
        if is_demo == true then return "cutscene" end
    end

    if pause_mgr ~= nil then
        local ok_pb, bits = safe_field(pause_mgr, "_CurrentPauseTypeBits")
        local pbits = (ok_pb and type(bits) == "number" and math.tointeger(bits)) or 0
        M.debug.pause_bits = pbits
        if (pbits & 1) ~= 0 then
            M.debug.pause_why = "pause bits"
            return "paused"
        end
    end
    local why = clock_paused()
    if why ~= nil then
        M.debug.pause_why = why
        return "paused"
    end
    return "ok"
end

-- Player is shooting or in a melee swing this frame (app.PlayerContextUnit_Common).
function M.is_player_attacking()
    local c = M.player_common
    if c == nil then
        M.debug.shooting, M.debug.melee = false, false
        return false
    end
    local _, shooting = safe_call(c, "get_IsShooting")
    local _, melee = safe_call(c, "get_IsMeleeAttack")
    M.debug.shooting = (shooting == true)
    M.debug.melee = (melee == true)
    return M.debug.shooting or M.debug.melee
end

function M.get_player_position()
    local pctx = M.get_player_context()
    if pctx == nil then return nil end
    local ok, pos = safe_call(pctx, "get_Position")
    if ok then return pos end
    return nil
end

---------------------------------------------------------------- enemies

function M.get_enemy_contexts()
    local out = {}
    char_mgr = sdk.get_managed_singleton("app.CharacterManager")
    if char_mgr == nil then return out end
    local ok, list_obj = safe_call(char_mgr, "get_EnemyContextList")
    if not ok or list_obj == nil then return out end
    local ok_c, count = safe_call(list_obj, "get_Count")
    if ok_c and type(count) == "number" and count > 0 then
        for i = 0, count - 1 do
            local ok_i, item = safe_call(list_obj, "get_Item", i)
            if ok_i and item ~= nil then out[#out + 1] = item end
        end
    end
    return out
end

-- Spawned enemies only (the context list holds every slot in the stage, most without a GameObject).
-- Returns a list of { ctx, go, addr, boss, dead }.
function M.get_spawned_enemies()
    local out = {}
    local all = M.get_enemy_contexts()
    for i = 1, #all do
        local ctx = all[i]
        local ok_g, go = safe_call(ctx, "get_GameObject")
        if ok_g and go ~= nil then
            local _, is_dead = safe_call(ctx, "get_IsDead")
            out[#out + 1] = {
                ctx = ctx,
                go = go,
                addr = M.get_address(go),
                boss = M.is_boss_context(ctx),
                dead = (is_dead == true),
            }
        end
    end
    return out
end

-- Regular RE9 enemies are Cp_B*; bosses use Cp_C* contexts (or say "boss" in the type name).
function M.is_boss_context(ctx)
    local tname = M.get_type_name(ctx)
    if string.find(tname, "Cp_C", 1, true) ~= nil then return true end
    if string.find(string.lower(tname), "boss", 1, true) ~= nil then return true end
    return false
end

local type_cache = {}
local function typeof(name)
    local t = type_cache[name]
    if t == nil then
        local ok, res = pcall(sdk.typeof, name)
        t = (ok and res) or false
        type_cache[name] = t
    end
    return t or nil
end

function M.get_component(go, type_name)
    local t = typeof(type_name)
    if go == nil or t == nil then return nil end
    local ok, comp = safe_call(go, "getComponent(System.Type)", t)
    if ok then return comp end
    return nil
end

---------------------------------------------------------------- input

local VK_NAMES = {
    [0x08] = "Backspace", [0x09] = "Tab", [0x0D] = "Enter", [0x10] = "Shift", [0x11] = "Ctrl",
    [0x12] = "Alt", [0x14] = "Caps Lock", [0x20] = "Space", [0x21] = "Page Up", [0x22] = "Page Down",
    [0x23] = "End", [0x24] = "Home", [0x25] = "Left", [0x26] = "Up", [0x27] = "Right", [0x28] = "Down",
    [0x2D] = "Insert", [0x2E] = "Delete", [0x04] = "Middle Mouse", [0x05] = "Mouse 4", [0x06] = "Mouse 5",
    [0xC0] = "`", [0xBA] = ";", [0xBB] = "=", [0xBC] = ",", [0xBD] = "-", [0xBE] = ".", [0xBF] = "/",
    [0xDB] = "[", [0xDC] = "\\", [0xDD] = "]", [0xDE] = "'",
}

function M.key_name(vk)
    if vk == nil then return "none" end
    if VK_NAMES[vk] then return VK_NAMES[vk] end
    if (vk >= 0x30 and vk <= 0x39) or (vk >= 0x41 and vk <= 0x5A) then return string.char(vk) end
    if vk >= 0x60 and vk <= 0x69 then return "Num " .. tostring(vk - 0x60) end
    if vk >= 0x70 and vk <= 0x87 then return "F" .. tostring(vk - 0x6F) end
    return string.format("Key 0x%02X", vk)
end

function M.is_key_down(vk)
    if reframework == nil or reframework.is_key_down == nil then return false end
    local ok, down = pcall(reframework.is_key_down, reframework, vk)
    return ok and down == true
end

function M.is_menu_open()
    if reframework == nil or reframework.is_drawing_ui == nil then return false end
    local ok, open = pcall(reframework.is_drawing_ui, reframework)
    return ok and open == true
end

-- First key held right now (for "press a key to bind"). Skips mouse buttons 1-2 and Escape.
function M.first_key_down()
    for vk = 0x04, 0xFE do
        if vk ~= 0x1B and M.is_key_down(vk) then return vk end
    end
    return nil
end

-- via.hid.GamePad static getters: the merged device covers every connected controller.
local pad_get_device = nil
function M.get_pad_buttons()
    if pad_get_device == nil then
        local td = sdk.find_type_definition("via.hid.GamePad")
        pad_get_device = (td and (td:get_method("get_MergedDevice") or td:get_method("get_Device"))) or false
        if not pad_get_device then dlog.once("pad", "via.hid.GamePad device getter not found: controller hotkey off") end
    end
    if not pad_get_device then return 0 end
    local ok, dev = pcall(pad_get_device.call, pad_get_device, nil)
    if not ok or dev == nil then return 0 end
    local ok_b, bits = safe_call(dev, "get_Button")
    if ok_b and type(bits) == "number" then return math.tointeger(bits) or 0 end
    return 0
end

---------------------------------------------------------------- hooks

local function pass_through(retval) return retval end

local hooks_installed = false
M.shell_events = 0 -- counts projectile requests owned by the player (read by the frame loop)

-- app.ShellManager.requestShellInstance(ShellID, vec3, Quaternion, ShellRequestInfo):
-- thrown bottles, grenades and other projectiles. Owner or GenerateOwner is the player's GameObject.
local function install_shell_hook()
    local td = sdk.find_type_definition("app.ShellManager")
    local m = td and td:get_method("requestShellInstance")
    if m == nil then
        dlog.warn("app.ShellManager.requestShellInstance not found: throwables won't end the cloak")
        return
    end
    local ok = pcall(sdk.hook, m, function(args)
        M.debug.shell_calls = M.debug.shell_calls + 1
        local paddr = M.player_go_addr
        if paddr == nil or args == nil or args[6] == nil then return end
        local ok_i, info = pcall(sdk.to_managed_object, args[6])
        if not ok_i or info == nil then return end
        local ok_o, owner = safe_call(info, "get_Owner")
        if not ok_o then owner = nil end
        local ok_g, gen = safe_call(info, "get_GenerateOwner")
        if not ok_g then gen = nil end
        local oa, ga = M.get_address(owner), M.get_address(gen)
        if oa == paddr or ga == paddr then
            M.shell_events = M.shell_events + 1
            M.debug.shell_player = M.debug.shell_player + 1
        end
        if owner ~= nil then M.debug.last_shell_owner = M.get_name(owner) end
    end, pass_through)
    M.debug.shell_hook = ok and "app.ShellManager:requestShellInstance" or "hook failed"
end

function M.install_hooks()
    if hooks_installed then return end
    hooks_installed = true
    install_shell_hook()
end

---------------------------------------------------------------- screen

function M.get_screen_size()
    if imgui and imgui.get_display_size then
        local ok, sz = pcall(imgui.get_display_size)
        if ok and sz and sz.x and sz.y and sz.x > 0 and sz.y > 0 then
            return sz.x, sz.y
        end
    end
    return 1920, 1080
end

return M
