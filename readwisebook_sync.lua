local H = require("readwisebook_history")
local JSON = require("json")
local Sync = {}
Sync.__index = Sync
Sync.device = { model = "Palma 2", vendor = "ONYX", type = "Handset" }

local function text(s)
    return type(s) == "string" and s:gsub("%z", ""):gsub("%s+", " "):match("^%s*(.-)%s*$"):lower() or ""
end
local function value(v) if v ~= JSON.util.null then return v end end
local function isbn(s)
    if type(s) ~= "string" then return end
    s = s:gsub("[%s%-]", ""):upper()
    if #s == 10 and s:match("^%d%d%d%d%d%d%d%d%d[%dX]$") then
        local checksum=0
        for i=1,10 do checksum=checksum+(s:sub(i,i)=="X" and 10 or tonumber(s:sub(i,i)))*(11-i) end
        if checksum%11~=0 then return end
        local base, sum = "978" .. s:sub(1,9), 0
        for i=1,12 do sum = sum + tonumber(base:sub(i,i)) * (i%2==0 and 3 or 1) end
        return base .. ((10-sum%10)%10)
    end
    if #s == 13 and s:match("^%d+$") then
        local checksum=0
        for i=1,13 do checksum=checksum+tonumber(s:sub(i,i))*(i%2==0 and 3 or 1) end
        if checksum%10==0 then return s end
    end
end
local function matches(meta, book)
    local product = value(book.product)
    if isbn(meta.isbn) and product and isbn(product.isbn) == isbn(meta.isbn) then return true end
    return text(meta.title) ~= "" and text(meta.title) == text(book.title) and text(meta.authors) == text(book.author)
end
local function utc(t) return os.date("!%Y-%m-%dT%H:%M:%SZ",t) end

function Sync.new(state, source, request, persist)
    for _, key in ipairs{ "acks", "ack_sources", "maps", "creates", "meta", "manifests", "completions", "readthroughs", "errors" } do state[key] = state[key] or {} end
    source.book_keys=H.bookKeys(state)
    local self = setmetatable({state=state,source=source,request=request,persist=persist},Sync)
    self:begin()
    return self
end
function Sync:save() self.persist() end
function Sync:rescan()
    self.cursor,self.scan_done,self.pending=nil,false,nil
    self.check_complete=false
end
function Sync:begin()
    self.books, self.by_id, self.sessions, self.choices, self.held = {}, {}, {}, {}, {}
    self.library_next, self.library_done = "/books?limit=500",false
    self.cursor, self.scan_done, self.pending = nil,false,nil
    self.delay, self.last_error = .1,nil
    self.state.errors={}
    self.check_complete=false
end

local function friendlyIssue(err)
    err=tostring(err or "")
    local messages={
        {"Backwards navigation","Some reading goes back to earlier pages. That reading is on hold."},
        {"Missing native title/author","Missing title or author. Fix the book details, then retry."},
        {"Choose the destination","Choose the matching book in Resolve books."},
        {"Uncertain book creation","The new book wasn't confirmed. Use Retry failed items to check safely."},
        {"Uncertain or overlapping","An upload wasn't confirmed or may already exist. Use Retry failed items to check safely."},
        {"outcome is uncertain","An upload wasn't confirmed. Use Retry failed items to check safely."},
        {"reread","Marked finished. Choose Start reread if you're reading it again."},
        {"in the future","Reading dates are in the future. Check the Palma's clock, then retry."},
        {"deleted or changed","Reading history changed. This reading is kept for review."},
        {"native row changed","Reading history changed. This reading is kept for review."},
        {"missing or changed","Reading history changed. This reading is kept for review."},
        {"identity","The saved book link needs review. Reading has been kept."},
        {"identities","The saved book link needs review. Reading has been kept."},
        {"denominator","Reading positions are missing or inconsistent. This reading is kept for review."},
        {"fractions","Reading positions are missing or inconsistent. This reading is kept for review."},
        {"Overlapping source","Some reading times overlap. This reading is kept for review."},
        {"missing or deleted","The linked book is missing. Check your Readwise account and book."},
        {"Book creation","Readwise couldn't add the book. Check its details, then retry."},
        {"Completion","The finished date couldn't sync. Use Retry failed items."},
        {"shelf update","The reading status couldn't sync. Use Retry failed items."},
        {"429","Readwise asked us to slow down. Waiting before retrying."},
        {"timed out","Couldn't reach Readwise. Check Wi-Fi, then retry."},
        {"offline","Couldn't reach Readwise. Check Wi-Fi, then retry."},
        {"token","Check your Readwise access token, then retry."},
        {"saved","Couldn't save sync progress. Check free space, then retry."},
        {"storage","Couldn't save sync progress. Check free space, then retry."},
        {"native statistics","Reading history is unavailable. Check Reading statistics, then retry."},
    }
    for _,item in ipairs(messages) do if err:find(item[1],1,true) then return item[2] end end
    return "This item couldn't sync. Use Retry failed items; your reading is kept."
end

function Sync:status(context)
    context=context or {}
    local held,pending,completions={},0,0
    local function hold(book,reason)
        held[book]=held[book] or {title=(self.state.meta[book] or {}).title or "Unidentified book",reasons={},seen={}}
        local item=held[book]
        if not item.seen[reason] then item.seen[reason]=true;item.reasons[#item.reasons+1]=reason end
    end
    for book,err in pairs(self.state.errors) do hold(book,friendlyIssue(err)) end
    for book in pairs(self.state.creates) do hold(book,friendlyIssue("Uncertain book creation")) end
    for _,manifest in ipairs(self.state.manifests) do
        for _,part in ipairs(manifest.parts) do
            if not part.id then
                pending=pending+1
                if part.error or part.uncertain then hold(part.book,friendlyIssue(part.error or "outcome is uncertain"))
                elseif self.check_complete and not held[part.book] then hold(part.book,"Reading is still waiting. Use Retry failed items.") end
            end
        end
    end
    for _,event in ipairs(self.state.completions) do
        if not event.done then
            completions=completions+1
            if event.wait_for_close then hold(event.book,"Close this book to send its finished date.")
            elseif self.check_complete then hold(event.book,"Its finished date is waiting for earlier reading to sync.") end
        end
    end
    local items={}
    for key,item in pairs(held) do item.key=key;table.sort(item.reasons);items[#items+1]=item end
    table.sort(items,function(a,b) if a.title==b.title then return a.key<b.key end;return a.title<b.title end)
    local status={held=items}
    local clean=self.check_complete and #items==0 and pending==0 and completions==0
    local err=context.error or self.last_error
    if not self.state.enabled then
        status.heading,status.message="Paused","Sync is paused. Enable Readwise sync to continue. Your reading is kept."
    elseif context.statistics_enabled==false then
        status.heading,status.message="Needs attention","Enable KOReader's Reading statistics plugin and recording, then choose Sync now."
    elseif self.state.auth_error then
        status.heading,status.message="Needs attention","Check or replace your Readwise access token, then retry."
    elseif context.online==false and not clean then
        status.heading,status.message="Needs attention","Connect Wi-Fi and keep KOReader open to finish syncing."
    elseif err then
        local phase=context.running and "The check is still in progress. "
            or (self.check_complete and "Finished checking. " or "The check couldn't finish. ")
        status.heading,status.message="Needs attention",phase..friendlyIssue(err)
        if context.scheduled then status.message=status.message.." Another check is scheduled automatically." end
    elseif context.running or (context.scheduled and not self.check_complete) then
        status.heading,status.message="Working","Checking your reading and sending it to Readwise. Keep KOReader open and online."
        if #items>0 then status.message=status.message.." The books below are on hold; other reading can continue." end
    elseif clean then
        status.heading,status.message="Caught up","Done. All saved reading and finished-book updates are synced. Nothing is on hold."
        if self.checked_at then status.message=status.message.."\nLast checked at "..os.date("%H:%M",self.checked_at).."." end
    elseif self.check_complete then
        status.heading,status.message="Needs attention","Finished checking. The books below are still on hold; everything else has synced."
    elseif #items>0 then
        status.heading,status.message="Needs attention","Some books are on hold. Choose Sync now to check the rest."
    else
        status.heading,status.message="Working","Reading is waiting to be checked. Choose Sync now, or close your book to start."
    end
    return status
end
function Sync:call(method,path,body)
    if method~="GET" then self:save() end
    self.did_request=true
    local result,err,status,retry = self.request(method,path,body)
    self.delay = method=="GET" and 3.1 or 1.3
    if not result then
        self.last_error = err or "Readwise request failed."
        if status==401 or status==403 then self.state.auth_error=true;self:save() end
        self.delay = math.max(30, retry or 0)
    end
    return result,err,status
end
function Sync:choose(key,id)
    assert(self.by_id[id] and self.by_id[id].status~="deleted", "Choose an existing non-deleted book")
    self.state.maps[key]=id
    self.state.creates[key]=nil
    self:save()
end
function Sync:reading(key,time)
    if not self.state.enabled then return end
    if self.check_complete then self:rescan() end
    local reads=self.state.readthroughs[key] or {}
    if #reads==0 then
        local read={start=time}
        for _,event in ipairs(self.state.completions) do
            if event.book==key and event.time>=time and (not read.completed or event.time<read.completed) then read.completed=event.time end
        end
        reads[1]=read;self.state.readthroughs[key]=reads;self:save()
    end
end
function Sync:reread(key,time)
    local reads=self.state.readthroughs[key] or {}
    reads[#reads+1]={start=time,explicit=true}
    self.state.readthroughs[key]=reads
    self:save()
end
function Sync:complete(key,time,wait_for_close)
    if not self.state.enabled then return end
    local events=self.state.completions
    for i=#events,1,-1 do
        if events[i].book==key then
            local reads=self.state.readthroughs[key] or {}
            local last=reads[#reads]
            if not last or (last.completed and last.completed==events[i].time) then return end
            break
        end
    end
    events[#events+1]={book=key,time=time,wait_for_close=wait_for_close or nil}
    self.check_complete=false
    local reads=self.state.readthroughs[key] or {}
    if reads[#reads] then reads[#reads].completed=time end
    self:save()
end

function Sync:link(key,meta)
    if self.state.book_keys[meta.md5]==false then
        self.state.errors[key]="Conflicting saved book identities need review.";return false
    end
    if self.state.maps[key] then return true end
    local exact,titles,isbns={},{},{}
    for _,book in ipairs(self.books) do
        if type(book.id)=="number" then
            local product=value(book.product)
            if isbn(meta.isbn) and product and isbn(product.isbn)==isbn(meta.isbn) then isbns[#isbns+1]=book end
            if matches(meta,book) then exact[#exact+1]=book end
            if text(meta.title)~="" and text(meta.title)==text(book.title) then titles[#titles+1]=book end
        end
    end
    if #isbns>0 then exact=isbns end
    if #exact==1 and exact[1].status~="deleted" then
        self.state.maps[key],self.state.creates[key]=exact[1].id,nil;self:save();return true
    end
    local candidates=#exact>0 and exact or titles
    if #candidates>0 then
        self.choices[key]={title=meta.title,candidates=candidates}
        self.state.errors[key]="Choose the destination book in Resolve books."
        return false
    end
    if self.state.creates[key] then
        self.state.errors[key]="Uncertain book creation: no unique match yet; no automatic recreate."
        return false
    end
    if not isbn(meta.isbn) and (text(meta.title)=="" or text(meta.authors)=="" or text(meta.authors)=="n/a") then
        self.state.errors[key]="Missing native title/author; open the book or link it after fixing metadata."
        return false
    end
    self.state.creates[key]=true;self:save()
    local product={title=meta.title,author=meta.authors}
    if isbn(meta.isbn) then product={isbn=isbn(meta.isbn)} end
    local result,err,status=self:call("POST","/books",{items={ { product=product } }})
    local item=result and #result.results==1 and result.results[1]
    if item and type(item.book_id)=="number" and (item.status=="created" or item.status=="existing") then
        self.state.maps[key],self.state.creates[key]=item.book_id,nil
        -- Read the resulting library before deciding on shelves or dates.
        self.library_next,self.library_done="/books?limit=500",false
        self.books,self.by_id={},{}
    elseif (item and item.status=="error") or (status and status>=400 and status<500) then
        self.state.creates[key]=nil
        self.state.errors[key]=err or "Book creation was rejected; check native metadata."
        self.held[key]=true
    else
        self.state.errors[key]=err or "Uncertain book creation; waiting for a unique library match."
        self.held[key]=true
    end
    self:save()
    return nil -- A request was made; yield before the next one.
end

function Sync:sessionList(id)
    local cache=self.sessions[id]
    if not cache then cache={items={},next="/sessions?book_ids="..id.."&limit=1000"};self.sessions[id]=cache end
    if cache.done then return cache.items end
    local result,err=self:call("GET",cache.next)
    if not result then return nil,err end
    for _,item in ipairs(result.results) do cache.items[#cache.items+1]=item end
    cache.next=value(result.next)
    cache.done=not cache.next
    return nil -- One page per step, even on the last page.
end

local function sameSession(remote,payload)
    if remote.book_id~=payload.book_id or remote.started_at~=payload.started_at or remote.ended_at~=payload.ended_at
        or remote.format~="ebook" or remote.paused_seconds~=payload.paused_seconds then return false end
    for _,key in ipairs{"percent_at_start","percent_at_end"} do
        if type(remote[key])~="number" or math.abs(remote[key]-payload[key])>1e-8 then return false end
    end
    local device=value(remote.device) or {}
    for _,key in ipairs{"model","type","vendor"} do
        if value(device[key])~=payload.device[key] then return false end
    end
    return true
end
function Sync:finishRows(manifest)
    local changed=false
    for _,row in ipairs(manifest.rows) do
        local done=true
        for _,part in ipairs(manifest.parts) do
            for _,ref in ipairs(part.refs) do if ref.id==row.id and not part.id then done=false end end
        end
        if done and not self.state.acks[row.key] then
            self.state.acks[row.key]=true
            if row.source_key then self.state.ack_sources[row.source_key]=row.key end
            changed=true
        end
    end
    if changed then self:save() end
end
function Sync:part(manifest,part)
    local refs={}
    for _,row in ipairs(manifest.rows) do
        for _,ref in ipairs(part.refs) do if ref.id==row.id then refs[#refs+1]=row;break end end
    end
    local rows,err=self.source:load(refs)
    if not rows then part.error=err;self.held[part]=true;self.state.errors[part.book]=err;return end
    local id=self.state.maps[part.book]
    local payload
    payload,err=H.payload(part,rows,id,"Europe/Berlin",Sync.device)
    if not payload then part.error=err;self.held[part]=true;self.state.errors[part.book]=err;return end
    if part.finish>os.time() then
        self.state.errors[part.book]="Native reading ends in the future; check the device clock. Source retained."
        self.held[part]=true;return
    end
    local sessions,lookup_error=self:sessionList(id)
    if not sessions then
        if lookup_error then self.held[part]=true;part.error=lookup_error;self.state.errors[part.book]=lookup_error end
        return
    end
    local exact,overlap={},false
    for _,remote in ipairs(sessions) do
        if not remote.is_deleted or remote.is_deleted==JSON.util.null then
            if sameSession(remote,payload) then exact[#exact+1]=remote end
            if type(remote.started_at)=="string" and type(remote.ended_at)=="string"
                and remote.started_at<payload.ended_at and remote.ended_at>payload.started_at then overlap=true end
        end
    end
    if #exact==1 and type(exact[1].id)=="number" then
        part.id,part.uncertain,part.error=exact[1].id,nil,nil;self:save();self:finishRows(manifest);return
    end
    if #exact>1 or overlap or part.uncertain then
        part.error="Uncertain or overlapping session: retained for reconciliation; not resent."
        self.state.errors[part.book]=part.error;self.held[part]=true;self:save();return
    end
    local book=self.by_id[id]
    if not book or book.status=="deleted" then
        self.state.errors[part.book]="Destination book is missing or deleted; check the account and mapping."
        self.held[part]=true;return
    end
    local reads=self.state.readthroughs[part.book] or {}
    local read=reads[#reads]
    if read and read.completed and part.start>=read.completed then
        self.state.errors[part.book]="New reading after completion needs Start reread; source retained."
        self.held[part]=true;return
    end
    if read and not read.completed and part.start>=read.start and not part.reading_applied then
        if book.status=="finished" and not read.explicit then
            self.state.errors[part.book]="Finished book: use Start reread before uploading new reading."
            self.held[part]=true;return
        end
        local update={id=id,status="currently_reading"}
        if not value(book.started_reading_at) then update.started_reading_at=utc(read.start) end
        local result,update_error=self:call("PATCH","/books",{items={update}})
        if result and #result.results==1 and result.results[1].status=="updated" then
            part.reading_applied=true;book.status="currently_reading"
            book.started_reading_at=value(book.started_reading_at) or update.started_reading_at
            self:save()
        else self.state.errors[part.book]=update_error or "Reading shelf update was rejected.";self.held[part]=true end
        return
    end
    part.uncertain=true;self:save()
    local result,create_error,status=self:call("POST","/sessions",{items={payload}})
    local item=result and #result.results==1 and result.results[1]
    if item and type(item.session_id)=="number" and item.status=="created" then
        part.id,part.uncertain,part.error=item.session_id,nil,nil
        local remote={}
        for k,v in pairs(payload) do remote[k]=v end
        remote.id=item.session_id;sessions[#sessions+1]=remote
        self:save();self:finishRows(manifest)
    else
        if (item and item.status=="error") or (status and status>=400 and status<500) then part.uncertain=nil end
        part.error=create_error or "Session creation was rejected or its outcome is uncertain."
        self.state.errors[part.book]=part.error;self.held[part]=true;self:save()
    end
end

function Sync:completion(event)
    if self.held[event.book] or self.state.errors[event.book] then return end
    local id=self.state.maps[event.book]
    if not id then
        self.held[event.book]=true;self.state.errors[event.book]="Completion needs a linked book and native metadata.";return
    end
    local update={id=id,status="finished",finished_reading_at=utc(event.time)}
    local result,err=self:call("PATCH","/books",{items={update}})
    if result and #result.results==1 and result.results[1].status=="updated" then
        event.done=true
        if self.by_id[id] then self.by_id[id].status="finished" end
        self:save()
    else self.state.errors[event.book]=err or "Completion update was rejected.";self.held[event.book]=true end
end

function Sync:step()
    self.delay=.1
    self.did_request=false
    if not self.state.enabled or self.state.auth_error then return false end
    if not self.library_done then
        local result=self:call("GET",self.library_next)
        if not result then return false end
        for _,book in ipairs(result.results) do
            self.books[#self.books+1]=book;self.by_id[book.id]=book
        end
        self.library_next=value(result.next)
        self.library_done=not self.library_next
        return true
    end
    local blocked,earliest={},{}
    for _,manifest in ipairs(self.state.manifests) do
        for _,part in ipairs(manifest.parts) do
            if not part.id and (not earliest[part.book] or part.start<earliest[part.book].start) then earliest[part.book]=part end
        end
    end
    for book,part in pairs(earliest) do if self.held[part] then blocked[book]=true end end
    for index,manifest in ipairs(self.state.manifests) do
        local all=true
        for _,part in ipairs(manifest.parts) do
            if not part.id then
                all=false
                if earliest[part.book]==part and not self.held[part] and not blocked[part.book] then
                    local waiting=false
                    for _,event in ipairs(self.state.completions) do
                        if not event.done and not event.wait_for_close and event.book==part.book and event.time<=part.start
                            and not self.state.errors[event.book] and not self.held[event.book] then
                            -- A close-flushed row may be behind the old cursor, even when manifests already exist.
                            if self.pending or (not self.scan_done and (not self.cursor or self.cursor.time<event.time)) then
                                waiting=true;break
                            end
                            self:completion(event);return true
                        end
                    end
                    if not waiting then self:part(manifest,part);return true end
                end
            end
        end
        if all then
            self:finishRows(manifest)
            table.remove(self.state.manifests,index);self:save();return true
        end
    end
    if not self.pending and not self.scan_done then
        local rows,err,cursor,done=self.source:scan(self.cursor)
        if not rows then self.last_error=err;return false end
        self.pending,self.cursor,self.scan_done=rows,cursor,done
    end
    if self.pending then
        local rows=self.pending
        for _,row in ipairs(rows) do
            if row.identity_error then row.context=true;self.state.errors[row.book]=row.identity_error end
            if row.source_key and self.state.ack_sources[row.source_key] and self.state.ack_sources[row.source_key]~=row.key then
                row.context=true
                self.state.errors[row.book]="Already uploaded native row changed; not exporting it again automatically."
            end
            local meta=self.state.meta[row.book] or {title=row.title,authors=row.authors,md5=row.md5}
            self.state.meta[row.book]=meta
            if not row.context and not self.state.acks[row.key] and not self.held[row.book] then
                local linked=self:link(row.book,meta)
                if linked==nil then return true end
                if not linked then self.held[row.book]=true end
            end
        end
        local used={}
        for key,v in pairs(self.state.acks) do used[key]=v end
        for _,manifest in ipairs(self.state.manifests) do for _,r in ipairs(manifest.rows) do used[r.key]=true end end
        for _,row in ipairs(rows) do if self.held[row.book] or blocked[row.book] then row.context=true end end
        local boundaries={}
        for _,event in ipairs(self.state.completions) do
            boundaries[event.book]=boundaries[event.book] or {}
            table.insert(boundaries[event.book],event.time)
        end
        for book,reads in pairs(self.state.readthroughs) do
            boundaries[book]=boundaries[book] or {}
            for _,read in ipairs(reads) do table.insert(boundaries[book],read.start) end
        end
        local manifest,errors=H.plan(rows,used,self.gap or 30,boundaries)
        for _,row in ipairs(rows) do if errors[row.key] then self.state.errors[row.book]=errors[row.key] end end
        if #manifest.parts>0 then self.state.manifests[#self.state.manifests+1]=manifest end
        self.pending=nil;self:save();return true
    end
    for _,event in ipairs(self.state.completions) do
        if not event.done and not event.wait_for_close and not blocked[event.book] and not self.held[event.book] and not self.state.errors[event.book] then
            if not self.state.maps[event.book] then
                local linked=self:link(event.book,self.state.meta[event.book] or {})
                if linked==nil then return true end
                if not linked then self.held[event.book]=true;return true end
            end
            self:completion(event);return true
        end
    end
    self.check_complete,self.checked_at=true,os.time()
    return false
end

return Sync
