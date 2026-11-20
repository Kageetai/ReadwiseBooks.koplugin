local LuaSettings = require("luasettings")
local dump = require("dump")
local lfs = require("libs/libkoreader-lfs")
local ffiutil = require("ffi/util")

local Settings = {}
local failure = "Could not save Readwise Books settings."

local function read(path)
    local file = io.open(path, "rb")
    if not file then return end
    local ok, bytes = pcall(file.read, file, "*a")
    local closed, result = pcall(file.close, file)
    if ok and closed and result then return bytes end
end

local function parse(bytes)
    if not bytes then return end
    local chunk = loadstring(bytes)
    if not chunk then return end
    setfenv(chunk, {})
    local ok, data = pcall(chunk)
    if ok and type(data) == "table" then return data end
end

function Settings:readPrimary(path)
    local data = parse(read(path))
    assert(data, "Could not read Readwise Books settings.")
    return data
end

local function flush(self)
    if not self.file then return end
    local pending, file = {}, nil
    local function stage(path, bytes)
        -- Sibling staging keeps rename on the same filesystem.
        local temporary = path .. ".tmp." .. tostring({}):gsub("[^%w]", "")
        pending[#pending + 1] = temporary
        file = assert(io.open(temporary, "wb"))
        assert(file:write(bytes))
        assert(file:flush())
        assert(ffiutil.fsyncOpenedFile(file))
        assert(file:close())
        file = nil
        assert(read(temporary) == bytes)
        return temporary
    end
    local ok = pcall(function()
        local bytes = "return " .. dump(self.data, nil, true)
        local temporary = stage(self.file, bytes)
        local mtime = lfs.attributes(self.file, "modification")
        if mtime and mtime < os.time() - 60 then
            local previous = read(self.file)
            if parse(previous) then
                local backup = stage(self.file .. ".old", previous)
                assert(os.rename(backup, self.file .. ".old"))
                pcall(ffiutil.fsyncDirectory, self.file)
            end
        end
        assert(os.rename(temporary, self.file))
        -- KOReader tolerates filesystems without directory fsync support.
        pcall(ffiutil.fsyncDirectory, self.file)
    end)
    if file then pcall(file.close, file) end
    for _, temporary in ipairs(pending) do pcall(os.remove, temporary) end
    if not ok then error(failure, 0) end
    return self
end

function Settings:open(path)
    local settings = LuaSettings:open(path)
    settings.flush = flush
    return settings
end

return Settings
