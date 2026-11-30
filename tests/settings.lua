return function(test, equal)
    local modules = { "luasettings", "dump", "libs/libkoreader-lfs", "ffi/util", "readwisebooks_settings" }
    local saved = {}
    for _, name in ipairs(modules) do saved[name] = package.loaded[name] end
    local real_open, real_rename = io.open, os.rename
    local fault, mtime, staged = nil, os.time(), {}
    local function serialize(value)
        if type(value) == "string" then return string.format("%q", value) end
        if type(value) ~= "table" then return tostring(value) end
        local fields = {}
        for key, item in pairs(value) do fields[#fields + 1] = "[" .. serialize(key) .. "]=" .. serialize(item) end
        return "{" .. table.concat(fields, ",") .. "}"
    end
    local native = {}
    function native:open(path)
        local ok, data = pcall(dofile, path)
        if not ok then ok, data = pcall(dofile, path .. ".old") end
        return setmetatable({ file = path, data = ok and data or {} }, { __index = self })
    end
    function native:readSetting(key) return self.data[key] end
    function native:saveSetting(key, value) self.data[key] = value; return self end
    function native:backup() error("native backup must never run") end
    package.loaded.luasettings = native
    package.loaded.dump = function(data)
        if fault == "serialize" then error("fixture-token") end
        return serialize(data)
    end
    package.loaded["libs/libkoreader-lfs"] = { attributes = function(_, attribute)
        if attribute == "modification" then return mtime end
        return "file"
    end }
    package.loaded["ffi/util"] = {
        fsyncOpenedFile = function() return fault ~= "fsync", "fixture-token" end,
        fsyncDirectory = function() return fault ~= "directory", "fixture-token" end,
    }
    package.loaded.readwisebooks_settings = nil
    local Settings = require("readwisebooks_settings")
    local path = os.tmpname()
    local function write(file, bytes)
        local handle = assert(real_open(file, "wb")); assert(handle:write(bytes)); assert(handle:close())
    end
    local function read(file)
        local handle = real_open(file, "rb")
        if not handle then return nil end
        local bytes = handle:read("*a"); handle:close(); return bytes
    end
    local function reset(primary, backup)
        fault, mtime = nil, os.time()
        os.remove(path); os.remove(path .. ".old")
        for _, file in ipairs(staged) do os.remove(file) end
        staged = {}
        if primary then write(path, primary) end
        if backup then write(path .. ".old", backup) end
    end
    io.open = function(file, mode)
        if file == path or file == path .. ".old" then return real_open(file, mode) end
        if mode == "wb" then
            staged[#staged + 1] = file
            if fault == "open" then return nil, "fixture-token" end
        end
        local handle, err = real_open(file, mode)
        if not handle then return nil, err end
        return {
            write = function(_, bytes)
                if fault == "write" then handle:write(bytes:sub(1, 2)); return nil, "fixture-token" end
                if fault == "short" then handle:write(bytes:sub(1, 2)); return true end
                return handle:write(bytes)
            end,
            flush = function() if fault == "flush" then return nil, "fixture-token" end; return handle:flush() end,
            close = function() local ok = handle:close(); if fault == "close" then return nil, "fixture-token" end; return ok end,
            read = function(_, pattern)
                if fault == "readback" then return "truncated" end
                return handle:read(pattern)
            end,
        }
    end
    os.rename = function(from, to)
        if fault == "rename" or fault == "backup rename" and to == path .. ".old" then return nil, "fixture-token" end
        return real_rename(from, to)
    end
    local original = 'return {token="fixture-token",pages_before_update=4,sync={ack="saved",books={book="mapped"}}}'
    local function unchanged()
        equal(read(path), original)
        for _, file in ipairs(staged) do equal(read(file), nil) end
    end
    local ok, err = pcall(function()
        test("atomic settings saves preserve every setting and fluent API", function()
            reset(original)
            local settings = Settings:open(path)
            equal(settings:saveSetting("pages_before_update", 9):flush(), settings)
            local data = dofile(path)
            equal(data.token, "fixture-token"); equal(data.pages_before_update, 9)
            equal(data.sync.ack, "saved"); equal(data.sync.books.book, "mapped")
            equal(read(path .. ".old"), nil)
        end)
        test("aged primary becomes an exact backup without moving primary", function()
            reset(original, "return {previous=true}"); mtime = os.time() - 61
            Settings:open(path):saveSetting("pages_before_update", "9"):flush()
            equal(read(path .. ".old"), original)
            equal(dofile(path).pages_before_update, "9")
        end)
        test("recent primary preserves an existing backup", function()
            reset(original, "return {previous=true}")
            Settings:open(path):flush()
            equal(read(path .. ".old"), "return {previous=true}")
        end)
        for _, failure in ipairs({ "open", "write", "short", "flush", "fsync", "close", "readback", "rename", "serialize" }) do
            test("settings " .. failure .. " failure preserves primary and hides credentials", function()
                reset(original)
                local settings = Settings:open(path):saveSetting("token", "replacement-token")
                fault = failure
                local flushed, message = pcall(settings.flush, settings)
                equal(flushed, false); assert(not tostring(message):find("token"))
                unchanged()
            end)
        end
        test("backup publish failure leaves both existing files intact", function()
            reset(original, "return {previous=true}"); mtime = os.time() - 61; fault = "backup rename"
            equal(pcall(function() Settings:open(path):flush() end), false)
            unchanged(); equal(read(path .. ".old"), "return {previous=true}")
        end)
        test("missing primary recovers backup including token and sync maps", function()
            reset(nil, original)
            Settings:open(path):saveSetting("pages_before_update", "9"):flush()
            local data = dofile(path)
            equal(data.token, "fixture-token"); equal(data.sync.ack, "saved")
            equal(data.sync.books.book, "mapped"); equal(read(path .. ".old"), original)
        end)
        test("primary verification never accepts the backup", function()
            reset(nil, original)
            equal(pcall(Settings.readPrimary, Settings, path), false)
            write(path, "broken lua")
            equal(pcall(Settings.readPrimary, Settings, path), false)
            write(path, original)
            equal(Settings:readPrimary(path).sync.ack, "saved")
        end)
        test("invalid primary never replaces a valid backup", function()
            for _, invalid in ipairs({ "broken lua", "return false", "return 12" }) do
                reset(invalid, original); mtime = os.time() - 61
                -- Native fallback handles syntax errors; use the recovered state for scalar corruption too.
                local settings = Settings:open(path); settings.data = dofile(path .. ".old")
                settings:flush(); equal(read(path .. ".old"), original)
            end
        end)
        test("unsupported directory fsync keeps successful native-compatible saves", function()
            reset(original); fault = "directory"
            Settings:open(path):saveSetting("token", "new-token"):flush()
            equal(dofile(path).token, "new-token")
        end)
    end)
    io.open, os.rename = real_open, real_rename
    reset()
    for _, name in ipairs(modules) do package.loaded[name] = saved[name] end
    assert(ok, err)
end
