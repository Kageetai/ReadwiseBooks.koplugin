-- Maintenance helper only: checkpoint before writes; never resend an uncertain copy.
local JSON=require("json")
local M={}
local fields={"started_at","ended_at","paused_seconds","format","percent_at_start","percent_at_end","timezone"}
local function value(v) if v~=JSON.util.null then return v end end
local function same(a,b)
    for _,key in ipairs(fields) do
        local x,y=value(a[key]),value(b[key])
        if type(x)=="number" and type(y)=="number" then
            if math.abs(x-y)>1e-9 then return false end
        elseif x~=y then return false end
    end
    for _,key in ipairs{"model","vendor","type"} do
        if value((value(a.device) or {})[key])~=value((value(b.device) or {})[key]) then return false end
    end
    return true
end
local function list(request,id)
    local items,next_page,seen={},"/sessions?book_ids="..id.."&limit=1000",{}
    while next_page do
        assert(not seen[next_page],"Repeated session page")
        seen[next_page]=true
        local page,err=request("GET",next_page)
        assert(page,err or "Session lookup failed")
        for _,item in ipairs(page.results) do
            assert(item.book_id==id and type(item.id)=="number","Unexpected session identity")
            if item.is_deleted~=true then items[#items+1]=item end
        end
        next_page=value(page.next)
    end
    return items
end
local function match(original,dest)
    local found
    for _,item in ipairs(dest) do
        if same(original,item) then
            assert(not found,"Duplicate destination matches; originals retained")
            found=item.id
        elseif item.started_at<original.ended_at and item.ended_at>original.started_at then
            error("Overlapping destination session; originals retained")
        end
    end
    return found
end
local function payload(item,id)
    assert(item.format=="ebook" and type(item.started_at)=="string" and type(item.ended_at)=="string"
        and item.started_at<item.ended_at,"Only finished ebook sessions can be migrated")
    assert(not value(item.published_at),"Published sessions need separate feed handling")
    assert(type(item.percent_at_start)=="number" and type(item.percent_at_end)=="number"
        and item.percent_at_start>=0 and item.percent_at_start<=item.percent_at_end and item.percent_at_end<=1,"Invalid positions")
    local result={book_id=id,publish_to_feed=false}
    for _,key in ipairs(fields) do result[key]=value(item[key]) end
    result.device=value(item.device)
    return result
end
function M.run(journal,request,save)
    assert(type(journal.from)=="number" and type(journal.to)=="number" and journal.from~=journal.to,"Invalid migration books")
    local source,dest=list(request,journal.from),list(request,journal.to)
    journal.uncertain=journal.uncertain or {}
    if not journal.originals then
        assert(#source==journal.expected,"Source session count changed; inspect before migrating")
        local frozen={}
        for n,item in ipairs(source) do
            local copy=payload(item,journal.from);copy.id=item.id
            frozen[#frozen+1]=copy
            for m=1,n-1 do
                assert(not same(item,source[m]),"Duplicate source sessions need review")
                assert(item.started_at>=source[m].ended_at or item.ended_at<=source[m].started_at,"Overlapping source sessions need review")
            end
        end
        journal.originals=frozen
        save()
    end
    local originals={}
    for _,item in ipairs(journal.originals) do
        assert(not originals[item.id],"Duplicate source identity")
        originals[item.id]=item
    end
    local function checkSource(current)
        local active={}
        for _,item in ipairs(current) do
            assert(originals[item.id] and same(item,originals[item.id]),"Source changed during migration")
            active[item.id]=true
        end
        return active
    end
    local active=checkSource(source)
    local missing={}
    for _,item in ipairs(journal.originals) do
        if match(item,dest) then journal.uncertain[tostring(item.id)]=nil
        else
            assert(active[item.id],"Missing original and destination copy; inspect journal")
            assert(not journal.uncertain[tostring(item.id)],"Copy outcome uncertain; reconcile later, never automatically resend")
            missing[#missing+1]=item
        end
    end
    save()
    for offset=1,#missing,10 do
        local batch={}
        for n=offset,math.min(offset+9,#missing) do
            batch[#batch+1]=payload(missing[n],journal.to)
            journal.uncertain[tostring(missing[n].id)]=true
        end
        save()
        local result,err=request("POST","/sessions",{items=batch})
        assert(result,err or "Copy outcome uncertain")
        assert(#result.results==#batch,"Copy response count mismatch; reconcile before retry")
        for _,item in ipairs(result.results) do
            assert((item.status=="created" or item.status=="existing") and type(item.session_id)=="number","Copy rejected or uncertain; originals retained")
        end
    end
    dest=list(request,journal.to)
    journal.target_ids={}
    for _,item in ipairs(journal.originals) do
        journal.target_ids[tostring(item.id)]=assert(match(item,dest),"Copy not confirmed; originals retained")
        journal.uncertain[tostring(item.id)]=nil
    end
    save()
    source=list(request,journal.from);checkSource(source)
    if #source>0 then
        local ids={};for _,item in ipairs(source) do ids[#ids+1]=tostring(item.id) end
        assert(#ids<=100,"Migration deletion exceeds one verified batch")
        journal.deleting=true;save()
        request("DELETE","/sessions?ids="..table.concat(ids,","))
    end
    assert(#list(request,journal.from)==0,"Source deletion incomplete; verified copies and journal retained")
    dest=list(request,journal.to)
    for _,item in ipairs(journal.originals) do
        assert(match(item,dest)==journal.target_ids[tostring(item.id)],"Final destination verification failed")
    end
    journal.finished,journal.moved,journal.destination_count=true,#journal.originals,#dest
    save()
    return journal
end
return M
