return function(test, equal)
    local shown, scheduled, values, network_calls = {}, {}, { token = "old-token", enabled = false, acknowledgments = { row = 42 } }, 0
    local saved, probe_token, probe_error = {}, nil, false
    local online, api_calls = true, 0
    local function widget()
        return { new = function(_, value)
            value.onShowKeyboard = function() end
            return value
        end }
    end
    local settings = {
        readSetting = function(_, key) return values[key] end,
        saveSetting = function(_, key, value) values[key] = value end,
        flush = function() end,
    }
    local stubs = {
        datastorage = { getSettingsDir = function() return "settings" end },
        luasettings = { open = function(_, filename) equal(filename, "settings/readwisebook.lua"); return settings end },
        ["ui/widget/infomessage"] = widget(),
        ["ui/widget/inputdialog"] = widget(),
        ["ui/widget/container/widgetcontainer"] = { extend = function(_, value) return value end },
        ["ui/uimanager"] = {
            show = function(_, value) shown[#shown + 1] = value end,
            close = function() end,
            nextTick = function(_, fn) scheduled[#scheduled + 1] = fn end,
            scheduleIn = function(_, delay,fn) scheduled[#scheduled+1]=fn end,
            unschedule = function() end,
        },
        ["ui/network/manager"] = {
            runWhenOnline = function(_, fn) network_calls = network_calls + 1; fn() end,
            isOnline = function() return online end,
        },
        ["ui/widget/booklist"] = { setBookInfoCacheProperty = function() end },
        device = {screen={getWidth=function() return 720 end,getHeight=function() return 1280 end}},
        readwisebook_source = { new = function()
            return { scan=function() return {},nil,nil,true end,load=function() return {} end }
        end },
        version = { getShortVersion = function() return "v2026.07.1" end },
        gettext = function(value) return value end,
        readwisebook_http = { request=function() api_calls=api_calls+1; return {results={},next=require("json").util.null} end,probe = function(token)
            probe_token = token
            if probe_error then error("old-token") end
            return true
        end },
    }
    for name, value in pairs(stubs) do saved[name] = package.loaded[name]; package.loaded[name] = value end
    local plugin = dofile("main.lua")
    plugin.ui = { menu = { registerToMainMenu = function(_, registered) equal(registered, plugin) end } }
    test("startup registers menu without network traffic", function()
        plugin:init()
        equal(network_calls, 0)
        local menu = {}
        plugin:addToMainMenu(menu)
        assert(menu.readwisebook)
    end)
    test("token replacement preserves unrelated sync state", function()
        plugin:editToken()
        local dialog = shown[#shown]
        equal(dialog.text_type, "password")
        dialog.getInputText = function() return "  replacement-token  " end
        dialog.buttons[1][2].callback()
        equal(values.token, "replacement-token")
        equal(values.acknowledgments.row, 42)
        equal(values.enabled, false)
    end)
    test("connection probe is deferred until after progress is painted", function()
        plugin:testConnection()
        equal(probe_token, nil)
        scheduled[#scheduled]()
        equal(probe_token, "replacement-token")
        assert(shown[#shown].text:find("successful"))
        assert(not shown[#shown].text:find("MCP"))
        assert(shown[#shown].text:find("0.2.2", 1, true))
        assert(shown[#shown].text:find("v2026.07.1", 1, true))
    end)
    test("unexpected probe exceptions do not expose credentials", function()
        probe_error = true
        plugin:testConnection()
        scheduled[#scheduled]()
        assert(not shown[#shown].text:find("old-token"))
        assert(shown[#shown].text:find("failed"))
    end)
    test("empty token prevents connectivity requests", function()
        values.token = ""
        local before = network_calls
        plugin:testConnection()
        equal(network_calls, before)
    end)
    local old_reader=G_reader_settings
    G_reader_settings={readSetting=function(_,_,default) return default end}
    test("manual uploads respect global pause", function()
        values.token="replacement-token"
        plugin:startSync(true)
        equal(api_calls,0)
    end)
    test("enable schedules background draining; pause retains completion work", function()
        plugin:toggleSync()
        assert(plugin.state.enabled)
        plugin:ensureEngine():complete("a",1000)
        plugin:toggleSync()
        equal(plugin.state.enabled,false)
        equal(#plugin.state.completions,1)
        scheduled[#scheduled]()
        equal(api_calls,0)
    end)
    test("network reconnect schedules work only while enabled", function()
        local before=#scheduled
        plugin:onNetworkConnected()
        equal(#scheduled,before)
        plugin.state.enabled=true
        plugin:onNetworkConnected()
        assert(#scheduled>before)
    end)
    test("native completion capture is immediate, explicit, and duplicate-safe",function()
        plugin.ui.document={file="fixture.epub"}
        plugin.ui.statistics={doc_md5="digest",data={title="Title",authors="Author"},settings={is_enabled=true},page_stat={}}
        plugin.ui.doc_settings={readSetting=function() return {status="reading"} end}
        plugin:attachBook()
        local before=#plugin.state.completions
        stubs["ui/widget/booklist"].setBookInfoCacheProperty("fixture.epub","status","complete")
        equal(#plugin.state.completions,before+1)
        stubs["ui/widget/booklist"].setBookInfoCacheProperty("fixture.epub","status","complete")
        equal(#plugin.state.completions,before+1)
    end)
    test("page triggers count changed pages and debounce repeated changes",function()
        values.pages_before_update=2
        plugin.last_page=nil
        local before=#scheduled
        plugin:onPageUpdate(1);plugin:onPageUpdate(1)
        equal(#scheduled,before)
        plugin:onPageUpdate(2)
        equal(#scheduled,before)
        plugin:onPageUpdate(3)
        equal(#scheduled,before+1)
        plugin:onPageUpdate(4)
        equal(#scheduled,before+2)
    end)
    test("single-page close records only reading finalized by native statistics",function()
        local tuple={1000,0}
        plugin.closed=nil
        plugin.ui.statistics={doc_md5="single-page",data={title="Single page",authors="Author"},
            curr_page=1,settings={is_enabled=true},page_stat={[1]={tuple}},
            onPageUpdate=function() error("plugin must not manufacture a native page turn") end}
        plugin:attachBook()
        local key=plugin.book_key
        assert(not plugin.state.readthroughs[key])
        plugin:onCloseDocument()
        local after_native_close=scheduled[#scheduled]
        assert(not plugin.state.readthroughs[key])
        tuple[2]=20 -- Native close finalizes this tuple, then clears its volatile table.
        plugin.ui.statistics.page_stat={}
        after_native_close()
        equal(plugin.state.readthroughs[key][1].start,1000)
    end)
    test("native short visits and paused closes do not invent new reading",function()
        for _,enabled in ipairs{true,false} do
            plugin.state.enabled=enabled
            plugin.closed=nil
            plugin.ui.statistics={doc_md5=enabled and "short-page" or "paused-page",data={title="Title",authors="Author"},
                curr_page=1,settings={is_enabled=true},page_stat={[1]={{1000,enabled and 0 or 20}}}}
            plugin:attachBook()
            local key=plugin.book_key
            plugin:onCloseDocument()
            scheduled[#scheduled]()
            assert(not plugin.state.readthroughs[key])
        end
        plugin.state.enabled=true
    end)
    test("queue popup replaces technical counters with a clear status and held-book list",function()
        local engine=plugin:ensureEngine()
        engine:begin()
        engine.state.enabled=true
        engine.state.completions,engine.state.manifests,engine.state.creates={},{},{}
        for n=1,15 do
            local key="held"..n
            engine.state.meta[key]={title=string.format("Held book %02d",n)}
            engine.state.errors[key]="Backwards navigation needs API validation; source retained."
        end
        local before=api_calls
        plugin:showQueue()
        local dialog=shown[#shown]
        assert(dialog.text:find("On hold: 15 books",1,true))
        assert(dialog.text:find("Held book 15",1,true))
        assert(not dialog.text:find("Acknowledged native rows",1,true))
        assert(not dialog.text:find("API validation",1,true))
        assert(dialog.height and dialog.height<=1280)
        equal(api_calls,before)
    end)
    test("a single long held-book entry scrolls instead of shrinking its text",function()
        local engine=plugin:ensureEngine()
        engine.state.errors={a="Backwards navigation needs API validation; source retained."}
        engine.state.meta.a={title=string.rep("Long book title ",30)}
        plugin:showQueue()
        assert(shown[#shown].height,"held items must remain readable even for one long entry")
    end)
    test("reenabling sync cannot reuse a caught-up check from before the pause",function()
        local engine=plugin:ensureEngine()
        engine:begin()
        for _=1,10 do if not engine:step() then break end end
        equal(engine:status({}).heading,"Caught up")
        plugin:toggleSync()
        equal(plugin.state.enabled,false)
        plugin:toggleSync()
        plugin:showQueue()
        assert(not shown[#shown].text:find("^Caught up"),"reading accumulated during pause needs a fresh check")
    end)
    G_reader_settings=old_reader
    for name in pairs(stubs) do package.loaded[name] = saved[name] end
end
