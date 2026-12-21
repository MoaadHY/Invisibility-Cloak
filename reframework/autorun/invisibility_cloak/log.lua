-- Small logger for Invisibility Cloak.
-- Keeps the last lines in memory for the in-game Debug panel, and (when enabled) appends them to
-- reframework/data/invisibility_cloak.log once per second. Only game data goes in: enemy kinds, names of
-- game objects, states and numbers. Never paths, account or PC details.
local M = {}

local MAX_MEMORY_LINES = 200
local MAX_FILE_BYTES = 1024 * 1024
local FLUSH_INTERVAL = 1.0
local MAX_LINES_PER_SECOND = 60

-- REFramework sandboxes io to reframework/data; some builds resolve relative paths from the
-- game folder instead. Try both spellings and keep the first that opens.
local FILE_CANDIDATES = { "invisibility_cloak.log", "reframework/data/invisibility_cloak.log" }

M.lines = {}          -- ring of recent lines for the UI (oldest first)
M.file_enabled = true
M.verbose = false
M.file_path = nil     -- the candidate that worked, or nil
M.file_error = nil
M.counts = { info = 0, warn = 0, error = 0, debug = 0, suppressed = 0 }

local pending = {}
local file_bytes = 0
local file_started = false
local last_flush = -1e9
local window_start = -1e9
local window_count = 0
local suppressed_in_window = 0

local function clock()
    local ok, t = pcall(os.clock)
    if ok and type(t) == "number" then return t end
    return 0
end

local function remember(line)
    local lines = M.lines
    lines[#lines + 1] = line
    if #lines > MAX_MEMORY_LINES then
        table.remove(lines, 1)
    end
end

local function open_file(mode)
    local list = FILE_CANDIDATES
    if M.file_path ~= nil then list = { M.file_path } end
    for _, p in ipairs(list) do
        local ok, fh = pcall(io.open, p, mode)
        if ok and fh then
            M.file_path = p
            M.file_error = nil
            return fh
        end
    end
    M.file_error = "could not open invisibility_cloak.log"
    return nil
end

local function write_pending()
    if #pending == 0 then return end
    if not M.file_enabled or io == nil or io.open == nil then
        pending = {}
        return
    end
    local fh
    if not file_started then
        -- First write since the scripts loaded: keep what earlier sessions or script resets wrote
        -- (useful after a problem), unless the file is already too big.
        fh = open_file("a")
        if fh ~= nil then
            local ok, size = pcall(fh.seek, fh, "end")
            file_bytes = (ok and type(size) == "number") and size or 0
            if file_bytes > MAX_FILE_BYTES then
                pcall(fh.close, fh)
                fh = nil
            end
        end
        if fh ~= nil then
            table.insert(pending, 1, "---- Invisibility Cloak log (scripts loaded) ----")
        end
    elseif file_bytes > MAX_FILE_BYTES then
        file_bytes = 0
        fh = open_file("w")
    else
        fh = open_file("a")
    end
    if fh == nil and not file_started then
        file_bytes = 0
        fh = open_file("w")
    end
    if fh == nil then
        pending = {}
        return
    end
    file_started = true
    local chunk = table.concat(pending, "\n") .. "\n"
    pcall(fh.write, fh, chunk)
    pcall(fh.close, fh)
    file_bytes = file_bytes + #chunk
    pending = {}
end

-- Starts a new one-second rate-limit window when the old one is over, noting what was dropped.
local function roll_window(now)
    if now - window_start >= 1.0 or now < window_start then
        if suppressed_in_window > 0 then
            local note = string.format("[%9.3f] WARN  %d log lines suppressed (rate limit)", now, suppressed_in_window)
            remember(note)
            pending[#pending + 1] = note
        end
        window_start, window_count, suppressed_in_window = now, 0, 0
    end
end

local function emit(level, msg)
    local now = clock()
    roll_window(now)
    window_count = window_count + 1
    if window_count > MAX_LINES_PER_SECOND and level ~= "error" then
        suppressed_in_window = suppressed_in_window + 1
        M.counts.suppressed = M.counts.suppressed + 1
        return
    end
    M.counts[level] = (M.counts[level] or 0) + 1
    local line = string.format("[%9.3f] %-5s %s", now, string.upper(level), msg)
    remember(line)
    pending[#pending + 1] = line
    -- Problems also go to REFramework's own log so they show up without our file.
    if level == "error" and log and log.error then
        pcall(log.error, "[Invisibility Cloak] " .. msg)
    elseif level == "warn" and log and log.warn then
        pcall(log.warn, "[Invisibility Cloak] " .. msg)
    end
end

local function format(fmt, ...)
    if select("#", ...) == 0 then return tostring(fmt) end
    local ok, s = pcall(string.format, fmt, ...)
    if ok then return s end
    return tostring(fmt)
end

function M.info(fmt, ...) emit("info", format(fmt, ...)) end
function M.warn(fmt, ...) emit("warn", format(fmt, ...)) end
function M.error(fmt, ...) emit("error", format(fmt, ...)) end
function M.debug(fmt, ...)
    if M.verbose then emit("debug", format(fmt, ...)) end
end

-- Logs a message only the first time `key` is seen (per script load).
local once_keys = {}
function M.once(key, fmt, ...)
    if once_keys[key] then return end
    once_keys[key] = true
    emit("info", format(fmt, ...))
end

function M.configure(cfg)
    M.file_enabled = (cfg.log_to_file == true)
    M.verbose = (cfg.verbose_log == true)
end

-- Called once per frame; writes buffered lines at most once per FLUSH_INTERVAL.
function M.flush(force)
    local now = clock()
    roll_window(now)
    if force or now - last_flush >= FLUSH_INTERVAL or now < last_flush then
        last_flush = now
        write_pending()
    end
end

function M.clear()
    M.lines = {}
end

return M
