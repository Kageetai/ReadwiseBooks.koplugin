local DataStorage = require("datastorage")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local LuaSettings = require("luasettings")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local Version = require("version")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local _ = require("gettext")
local shared = {}
local SETTINGS_FILE = DataStorage:getSettingsDir() .. "/readwisebook.lua"

local ReadwiseBooks = WidgetContainer:extend{ name = "readwisebook", is_doc_only = false }

function ReadwiseBooks:init()
    local fresh=not shared.settings
    shared.settings = shared.settings or LuaSettings:open(SETTINGS_FILE)
    shared.state = shared.state or shared.settings:readSetting("sync") or { enabled=false }
    self.settings,self.state,shared.owner=shared.settings,shared.state,self
    if fresh then
        -- A crashed process cannot flush its old active page; native persistence defines recovery.
        for _,event in ipairs(self.state.completions or {}) do event.wait_for_close=nil end
    end
    if not shared.tick then shared.tick=function()
        shared.scheduled=false
        if shared.owner then shared.owner:drainStep() end
    end end
    if not shared.page_task then shared.page_task=function() if shared.owner then shared.owner:startSync(false) end end end
    if not shared.status_hook then
        local BookList=require("ui/widget/booklist")
        local original=BookList.setBookInfoCacheProperty
        -- Stable KOReader has no status-change event; all native status controls use this cache setter.
        BookList.setBookInfoCacheProperty=function(file,property,value)
            original(file,property,value)
            if property=="status" and shared.owner then
                local ok=pcall(shared.owner.captureStatus,shared.owner,file,value)
                if not ok then shared.owner.sync_error="Could not persist book status. Check writable settings storage." end
            end
        end
        shared.status_hook=true
    end
    self.ui.menu:registerToMainMenu(self)
    if self.state.enabled then self:scheduleSync(.5) end
end

function ReadwiseBooks:addToMainMenu(menu)
    menu.readwisebook = {
        text = _("Readwise Books"),
        sub_item_table = {
            { text=_("Enable Readwise sync"),checked_func=function() return self.state.enabled end,
                callback=function() self:toggleSync() end },
            { text=_("Sync now"),callback=function() self:startSync(true) end },
            { text=_("Queue status"),callback=function() self:showQueue() end },
            { text=_("Retry failed items"),callback=function()
                if self.state.auth_error then self:message("Replace your Readwise token before retrying authentication.")
                else shared.running=false;self:startSync(true) end
            end },
            { text=_("Resolve books"),sub_item_table_func=function() return self:bookChoices() end },
            { text=_("Start reread"),enabled_func=function() return self.state.enabled and self.book_key~=nil end,
                callback=function()
                    self:ensureEngine():reread(self.book_key,os.time());self:message("Reread boundary saved. The shelf changes after new recorded reading.")
                end },
            { text=_("Upload after page changes"),callback=function() self:editPageThreshold() end },
            { text = _("Access token"), callback = function() self:editToken() end },
            { text = _("Test connection (read only)"), callback = function() self:testConnection() end },
            { text = _("Connection status"), callback = function()
                UIManager:show(InfoMessage:new{ text = self.last_report or _("Connection has not been tested in this KOReader session.") })
            end },
            { text = _("About this build"), callback = function()
                UIManager:show(InfoMessage:new{ text = _("Readwise Books 0.2.2\n\nOne-way sync of native reading statistics and explicit completion. Enabling includes existing history across all books. Pausing keeps pending work. Reconstructed fractions are estimates.\n\nHistory source: Palma 2, Europe/Berlin (confirmed). Keep the device timezone consistent. No public feed posts.") })
            end },
        },
    }
end

function ReadwiseBooks:editToken()
    local dialog
    dialog = InputDialog:new{
        title = _("Readwise access token"),
        input = self.settings:readSetting("token") or "",
        text_type = "password",
        description = _("Use your personal token from readwise.io/access_token. Stored in settings/readwisebook.lua.\n\nReplacing the token assumes the same account. Account switching is unsupported; future pending uploads would use the new credentials. Leave empty to remove the token."),
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
            { text = _("Save"), is_enter_default = true, callback = function()
                local token = dialog:getInputText():match("^%s*(.-)%s*$")
                if token:find("[%s%c]") then
                    UIManager:show(InfoMessage:new{ text = _("Token cannot contain spaces or control characters.") })
                    return
                end
                self.settings:saveSetting("token", token)
                self.settings:flush()
                if self.state.auth_error then self.state.auth_error=nil;self:persistSync() end
                if self.state.enabled then self:scheduleSync(.5) end
                self.last_report = nil
                UIManager:close(dialog)
            end },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function ReadwiseBooks:testConnection()
    local token = self.settings:readSetting("token")
    if not token or token == "" then
        UIManager:show(InfoMessage:new{ text = _("Enter your Readwise access token first.") })
        return
    end
    if self.testing then return end
    NetworkMgr:runWhenOnline(function()
        if self.testing then return end
        self.testing = true
        local progress = InfoMessage:new{ text = _("Testing Readwise Books connection…\n\nThis reads library metadata only. Network requests can briefly pause the interface.") }
        UIManager:show(progress)
        UIManager:nextTick(function()
            local ok, result, err = pcall(function()
                return require("readwisebook_http").probe(token)
            end)
            self.testing = false
            UIManager:close(progress)
            local report
            if not ok then
                report = _("Connection test failed unexpectedly. Check this plugin's compatibility with your KOReader version.")
            elseif not result then
                report = _("Connection test failed: ") .. err
            else
                report = _("Connection test successful.\nAuthentication and Readwise Books library access passed.")
            end
            self.last_report = report .. "\nKOReader: " .. Version:getShortVersion()
                .. _("\nPlugin: 0.2.2")
            UIManager:show(InfoMessage:new{ text = self.last_report })
        end)
    end)
end

function ReadwiseBooks:message(text)
    UIManager:show(InfoMessage:new{text=text})
end

function ReadwiseBooks:persistSync()
    self.state.revision=(self.state.revision or 0)+1
    self.settings:saveSetting("sync",self.state)
    self.settings:flush()
    -- LuaSettings:flush ignores write errors; verify before allowing a remote mutation.
    local check=LuaSettings:open(SETTINGS_FILE):readSetting("sync",{})
    assert(check.revision==self.state.revision,"Readwise sync bookkeeping could not be saved")
end

function ReadwiseBooks:ensureEngine()
    if not shared.engine then
        local Source=require("readwisebook_source")
        shared.engine=require("readwisebook_sync").new(self.state,
            Source.new(DataStorage:getSettingsDir() .. "/statistics.sqlite3"),
            function(method,path,body)
                return require("readwisebook_http").request(shared.settings:readSetting("token"),method,path,body)
            end,
            function() shared.owner:persistSync() end)
    end
    local stats=self.ui.statistics
    local options=stats and stats.settings or (G_reader_settings and G_reader_settings:readSetting("statistics",{})) or {}
    shared.engine.gap=math.max(30,options.min_sec or 0)
    return shared.engine
end

function ReadwiseBooks:statisticsEnabled()
    local disabled=G_reader_settings and G_reader_settings:readSetting("plugins_disabled",{}) or {}
    local options=self.ui.statistics and self.ui.statistics.settings
        or (G_reader_settings and G_reader_settings:readSetting("statistics",{})) or {}
    return not disabled.statistics and options.is_enabled~=false
end

function ReadwiseBooks:flushStatistics()
    local stats=not self.closed and self.ui.statistics
    if stats and stats.settings.is_enabled then stats:insertDB() end
end

function ReadwiseBooks:toggleSync()
    local token=self.settings:readSetting("token")
    if not self.state.enabled and (not token or token=="") then self:message("Enter a Readwise token first.");return end
    self:ensureEngine()
    self.state.enabled=not self.state.enabled
    if self.state.enabled then shared.engine:rescan() end
    self:persistSync()
    if self.state.enabled then self:scheduleSync(.5)
    else
        UIManager:unschedule(shared.tick);UIManager:unschedule(shared.page_task)
        shared.running,shared.scheduled=false,false
    end
end

function ReadwiseBooks:scheduleSync(delay)
    if not self.state.enabled then return end
    UIManager:unschedule(shared.tick)
    shared.scheduled=true
    UIManager:scheduleIn(delay or .5,shared.tick)
end

function ReadwiseBooks:startSync(interactive)
    if not self.state.enabled then if interactive then self:message("Enable Readwise sync first. Pending work is preserved while paused.") end;return end
    if not self:statisticsEnabled() then self.sync_error="Enable KOReader's Reading statistics plugin and recording before syncing.";if interactive then self:message(self.sync_error) end;return end
    if not NetworkMgr:isOnline() then
        if interactive then NetworkMgr:runWhenOnline(function() if shared.owner then shared.owner:startSync(true) end end) end
        return
    end
    if not interactive and shared.last_attempt and os.time()-shared.last_attempt<25 and not shared.running then
        self:scheduleSync(25-(os.time()-shared.last_attempt));return
    end
    if not shared.running then
        self:flushStatistics()
        self:ensureEngine():begin()
        self.sync_error=nil
        shared.running=true;shared.last_attempt=os.time()
    end
    self:scheduleSync(.1)
end

function ReadwiseBooks:drainStep()
    if self.suspending or not self.state.enabled or not NetworkMgr:isOnline() then shared.running=false;return end
    if not shared.running then self:startSync(false);return end
    if not self:statisticsEnabled() then shared.running=false;self.sync_error="Reading statistics are disabled; sync paused.";return end
    if shared.next_request and os.time()<shared.next_request then self:scheduleSync(shared.next_request-os.time());return end
    local engine=self:ensureEngine()
    local ok,more=pcall(engine.step,engine)
    if not ok then
        shared.running=false
        self.sync_error="Sync stopped to preserve pending work. Check settings storage and plugin compatibility."
        self:message(self.sync_error)
        return
    end
    self.sync_error=engine.last_error
    if engine.did_request then shared.next_request=os.time()+engine.delay end
    if more then self:scheduleSync(engine.delay)
    else
        shared.running=false
        if not engine.last_error then
            self.changed_pages,self.page_scheduled=0,false
            UIManager:unschedule(shared.page_task)
        end
        if engine.last_error and not self.state.auth_error then self:scheduleSync(30) end
    end
end

function ReadwiseBooks:currentBook()
    local stats=self.ui.statistics
    if not stats or not stats.doc_md5 or not stats.data then return end
    local meta={md5=stats.doc_md5,title=stats.data.title,authors=stats.data.authors}
    local props=self.ui.doc_props or {}
    meta.isbn=props.isbn or (type(props.identifiers)=="string" and props.identifiers:match("[Ii][Ss][Bb][Nn]:?%s*([%dXx%-]+)"))
    local history=require("readwisebook_history")
    return history.bookkey(meta,history.bookKeys(self.state)),meta
end

function ReadwiseBooks:attachBook()
    self.book_key,self.book_meta=self:currentBook()
    if self.book_key then
        self:ensureEngine().state.meta[self.book_key]=self.book_meta
        self.observed_status=self.ui.doc_settings:readSetting("summary",{}).status
    end
end

function ReadwiseBooks:captureStatus(file,status)
    if not self.state.enabled then return end
    local key,meta
    if self.ui.document and file==self.ui.document.file then
        key,meta=self:currentBook()
        if status==self.observed_status then return end
        self.observed_status=status
    else
        local settings=require("docsettings"):open(file)
        local stats=settings:readSetting("stats",{})
        meta={md5=settings:readSetting("partial_md5_checksum"),title=stats.title,authors=stats.authors}
        if not meta.md5 then return end
        local history=require("readwisebook_history")
        key=history.bookkey(meta,history.bookKeys(self.state))
    end
    if key and status=="complete" then
        local engine=self:ensureEngine()
        engine.state.meta[key]=meta
        engine:complete(key,os.time(),self.ui.document and file==self.ui.document.file)
        self:scheduleSync(.5)
    end
end

function ReadwiseBooks:onReaderReady()
    UIManager:nextTick(function() self:attachBook();if self.state.enabled then self:startSync(false) end end)
end
function ReadwiseBooks:onPageUpdate(page)
    if not page or page==self.last_page then return end
    if self.last_page and self.state.enabled and self.book_key then
        local stats=self.ui.statistics
        local entries=stats and stats.page_stat[self.last_page]
        local since=entries and entries[#entries] and entries[#entries][1] or os.time()
        local engine=self:ensureEngine()
        local ok=pcall(engine.reading,engine,self.book_key,since)
        if not ok then self.sync_error="Reading marker could not be saved. Check settings storage.";return end
        self.changed_pages=(self.changed_pages or 0)+1
        local threshold=self.settings:readSetting("pages_before_update",0)
        if threshold>0 and (self.page_scheduled or self.changed_pages>=threshold) then
            self.page_scheduled=true
            UIManager:unschedule(shared.page_task);UIManager:scheduleIn(10,shared.page_task)
        end
    end
    self.last_page=page
end
function ReadwiseBooks:onNetworkConnected() self:scheduleSync(.5) end
function ReadwiseBooks:onNetworkDisconnecting()
    if self.state.enabled then self:flushStatistics();self:startSync(false);self:drainStep() end
end
function ReadwiseBooks:onResume()
    self.suspending=false
    self:scheduleSync(1)
end
function ReadwiseBooks:onSuspend()
    if self.suspending or not self.state.enabled then return end
    self.suspending=true
    local saved=pcall(self.persistSync,self)
    UIManager:unschedule(shared.tick)
    shared.running,shared.scheduled=false,false
    if not saved then self.sync_error="Sync bookkeeping could not be saved before suspend. Check settings storage.";return end
    -- Request connectivity under KOReader policy, but do not block suspend on uploads.
    NetworkMgr:runWhenOnline(function() if shared.owner and not shared.owner.suspending then shared.owner:scheduleSync(.5) end end)
end
function ReadwiseBooks:onCloseDocument()
    local stats=self.ui.statistics
    local entries=stats and stats.page_stat and stats.page_stat[stats.curr_page]
    local tuple=entries and entries[#entries]
    local recording=self.state.enabled and self:statisticsEnabled()
    local book=self.book_key
    self.closed=true
    UIManager:unschedule(shared.page_task)
    -- Native close finalizes its active page; deferred work runs after that handler.
    UIManager:nextTick(function()
        -- Keep the tuple reference: native persistence replaces its volatile page table.
        if recording and self.state.enabled and book and tuple and tuple[2]>0 then
            local engine=self:ensureEngine()
            local ok=pcall(engine.reading,engine,book,tuple[1])
            if not ok then self.sync_error="Reading marker could not be saved. Check settings storage.";return end
        end
        if shared.engine then shared.engine:rescan() end
        for _,event in ipairs(self.state.completions or {}) do
            if event.book==self.book_key then event.wait_for_close=nil end
        end
        if self.state.enabled then
            local ok=pcall(self.persistSync,self)
            if ok and shared.owner then shared.owner:scheduleSync(.5) end
        end
    end)
end
function ReadwiseBooks:onSaveSettings()
    if self.state.enabled then
        local ok=pcall(self.persistSync,self)
        if not ok then self.sync_error="Sync bookkeeping could not be saved. Check settings storage." end
    end
end

function ReadwiseBooks:showQueue()
    local engine=self:ensureEngine()
    local status=engine:status{running=shared.running,scheduled=shared.scheduled,online=NetworkMgr:isOnline(),
        statistics_enabled=self:statisticsEnabled(),error=self.sync_error}
    local lines={status.heading,"",status.message}
    if #status.held>0 then
        lines[#lines+1]="\nOn hold: "..#status.held..(#status.held==1 and " book" or " books")
        for _,item in ipairs(status.held) do
            lines[#lines+1]="\n"..item.title
            for _,reason in ipairs(item.reasons) do lines[#lines+1]="- "..reason end
        end
        lines[#lines+1]="\nHeld reading stays on your device. It is not discarded or blindly sent again."
    end
    lines[#lines+1]="\nReopen this window to refresh."
    local screen=require("device").screen
    UIManager:show(InfoMessage:new{text=table.concat(lines,"\n"),show_icon=false,
        width=math.floor(screen:getWidth()*.9),height=#status.held>0 and math.floor(screen:getHeight()*.75) or nil})
end

function ReadwiseBooks:bookChoices()
    local engine=self:ensureEngine()
    local items={}
    for key,choice in pairs(engine.choices) do
        local bookkey=key
        local candidates={}
        for _,book in ipairs(choice.candidates) do
            local id=book.id
            candidates[#candidates+1]={text=tostring(book.title).." / "..tostring(book.author).." ["..id.."]",
                enabled=book.status~="deleted",callback=function() engine:choose(bookkey,id);shared.running=false;self:startSync(true) end}
        end
        items[#items+1]={text=choice.title,sub_item_table=candidates}
    end
    if #items==0 then items[1]={text="No choices pending. Run Sync now to scan history.",enabled=false} end
    return items
end

function ReadwiseBooks:editPageThreshold()
    local dialog
    dialog=InputDialog:new{title="Upload after changed pages (0 disables)",input_type="number",
        input=tostring(self.settings:readSetting("pages_before_update",0)),buttons={{
            {text="Cancel",callback=function() UIManager:close(dialog) end},
            {text="Save",callback=function()
                local n=tonumber(dialog:getInputText())
                if not n or n<0 or n%1~=0 or n>10000 then self:message("Enter a whole number from 0 to 10000.");return end
                self.settings:saveSetting("pages_before_update",n);self.settings:flush();UIManager:close(dialog)
            end},
        }}}
    UIManager:show(dialog);dialog:onShowKeyboard()
end

return ReadwiseBooks
