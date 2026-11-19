return function(test, equal)
    local Sync = require("readwisebook_sync")
    local H, JSON = require("readwisebook_history"), require("json")
    local function fixture(rows, options, state)
        options = options or {}
        local created, calls, saves, saved = {}, {}, 0
        state = state or { enabled = true }
        local source = {
            scan = function() return rows,nil,nil,true end,
            load = function(_, refs)
                local found = {}
                for _, r in ipairs(rows) do found[r.rowid] = r end
                for _, ref in ipairs(refs) do
                    if not found[ref.id] or found[ref.id].key ~= ref.key then return nil,"Source changed" end
                end
                return found
            end,
        }
        local remote = options.remote or {}
        local function request(method,path,body)
            calls[#calls+1] = { method=method,path=path,body=body }
            if options.request then
                local handled,a,b,c = options.request(method,path,body,remote)
                if handled then return a,b,c end
            end
            if method == "GET" and path:find("/books",1,true) then
                return { results=options.books or {{id=8,title="Title",author="Author",status="finished"}},next=JSON.util.null }
            elseif method == "GET" then return { results=remote,next=JSON.util.null }
            elseif method == "POST" and path == "/sessions" then
                local p = body.items[1]
                local item = JSON.decode(JSON.encode(p)); item.id = 100+#created
                remote[#remote+1] = item
                created[#created+1] = p
                return {results={{status="created",session_id=item.id}}}
            elseif method == "PATCH" then return {results={{status="updated",id=body.items[1].id}}}
            end
            error("unexpected "..method.." "..path)
        end
        local function persist()
            saves = saves+1
            saved = JSON.decode(JSON.encode(state))
            if options.fail_save and options.fail_save(saves) then error("disk full") end
        end
        local engine = Sync.new(state,source,request,persist)
        local function drain()
            engine:begin()
            for _=1,200 do if not engine:step() then return end end
            error("drain did not finish")
        end
        return engine,drain,created,calls,function() return saved end
    end
    local function row(id,start,duration,book)
        return {rowid=id,key="row"..id,book=book or "a",title="Title",authors="Author",page=id,total_pages=100,
            start_time=start or 1000,duration=duration or 20}
    end
    test("historical books link globally, upload, and never downgrade finished shelves", function()
        local e,drain,created,calls = fixture({row(1),row(2,1100,20,"b")})
        drain()
        equal(#created,2)
        assert(e.state.acks.row1 and e.state.acks.row2)
        for _, c in ipairs(calls) do assert(c.method~="PATCH") end
        drain(); equal(#created,2)
    end)
    test("paused sync sends nothing and resumes old and late-flushed rows", function()
        local rows={row(1)}
        local e,drain,created,calls = fixture(rows)
        e.state.enabled=false; drain(); equal(#calls,0)
        rows[#rows+1]=row(2,1100)
        e.state.enabled=true; drain(); equal(#created,2)
    end)
    test("split row retains first success across failure and restart", function()
        local start=os.time{year=2026,month=11,day=1,hour=23,min=59,sec=50}
        local options={request=function(method,path,body)
            if method=="POST" and body.items[1].started_at==os.date("!%Y-%m-%dT%H:%M:%SZ",start+10) then
                return true,nil,"validation",400
            end
            return false
        end}
        local rows={row(1,start,20)}
        local e,drain,created,_,saved=fixture(rows,options)
        drain(); equal(#created,1); equal(e.state.acks.row1,nil)
        local again,run,new=fixture(rows,{},saved())
        run(); equal(#new,1); assert(again.state.acks.row1)
    end)
    test("lost response reconciles created session after restart without another POST", function()
        local remote={}
        local rows={row(1)}
        local options={remote=remote,request=function(method,path,body)
            if method=="POST" then
                local p=require("json").decode(require("json").encode(body.items[1]));p.id=99;remote[#remote+1]=p
                return true,nil,"response lost"
            end
            return false
        end}
        local _,drain,_,_,saved=fixture(rows,options);drain()
        local e,run,created=fixture(rows,{remote=remote},saved());run()
        equal(#created,0);assert(e.state.acks.row1)
    end)
    test("ambiguous sessions and failed lookups never trigger creates", function()
        local rows={row(1)}
        local p=assert(H.payload(H.plan(rows,{},30).parts[1],{[1]=rows[1]},8,"Europe/Berlin",Sync.device))
        p.id=1
        local _,drain,created=fixture(rows,{remote={p,p}});drain();equal(#created,0)
        local _,run,new=fixture(rows,{request=function(method,path)
            if method=="GET" and path:find("sessions") then return true,nil,"offline" end
            return false
        end});run();equal(#new,0)
    end)
    test("an ambiguous book does not block a different book", function()
        local a,b=row(1),row(2,1100,20,"b");b.title="Other"
        local e,drain,created=fixture({a,b},{books={{id=1,title="Title",author="Author"},{id=2,title="Title",author="Author"},{id=3,title="Other",author="Author"}}})
        drain();equal(#created,1);assert(e.choices.a)
    end)
    test("completion remains queued during pause and follows earlier sessions", function()
        local e,drain,_,calls=fixture({row(1)})
        e:complete("a",2000)
        e.state.enabled=false;drain();equal(#calls,0)
        e.state.enabled=true;drain()
        equal(calls[#calls].method,"PATCH")
        equal(calls[#calls].body.items[1].status,"finished")
        assert(e.state.completions[1].done)
    end)
    test("uncertain book creation is reconciled rather than blindly repeated", function()
        local rows={row(1)}
        local _,drain,_,_,saved=fixture(rows,{books={},request=function(method)
            if method=="POST" then return true,nil,"lost response" end
            return false
        end});drain()
        local e,run,created,calls=fixture(rows,{books={}},saved());run()
        equal(#created,0)
        for _, c in ipairs(calls) do assert(c.method~="POST") end
        assert(e.state.creates.a)
    end)
    test("explicit reread and completion apply in chronological order", function()
        local rows={row(1,1000),row(2,3000)}
        local e,drain,_,calls=fixture(rows)
        e:reading("a",900);e:complete("a",2000);e:reread("a",2500)
        drain()
        local shelves={}
        for _,call in ipairs(calls) do
            if call.method=="PATCH" then shelves[#shelves+1]=call.body.items[1].status end
        end
        equal(shelves[#shelves],"currently_reading")
    end)
    test("a persistence failure before create prevents the network write", function()
        local rows={row(1)}
        local e,_,created=fixture(rows)
        e:begin()
        for _=1,20 do
            e.persist=function()
                for _,m in ipairs(e.state.manifests) do for _,p in ipairs(m.parts) do
                    if p.uncertain then error("disk full") end
                end end
            end
            local ok=pcall(e.step,e)
            if not ok then break end
        end
        equal(#created,0)
    end)
    test("changed acknowledged source data is retained even if remote history was removed",function()
        local rows={row(1)};rows[1].source_key="source-identity"
        local _,drain,_,_,saved=fixture(rows);drain()
        rows[1].key="changed-row";rows[1].duration=21
        local e,run,created=fixture(rows,{},saved());run()
        equal(#created,0)
        assert(e.state.errors.a:find("changed"))
    end)
    test("crash before final source acknowledgement recovers confirmed session IDs",function()
        local e,_,created=fixture({row(1)})
        local durable
        e.persist=function()
            if e.state.acks.row1 then error("crash before row acknowledgement") end
            durable=JSON.decode(JSON.encode(e.state))
        end
        e:begin()
        for _=1,100 do if not pcall(e.step,e) then break end end
        equal(#created,1)
        assert(durable and not durable.acks.row1)
        local restored,drain,new=fixture({row(1)},{},durable)
        drain();equal(#new,0);assert(restored.state.acks.row1)
    end)
    test("an uncertain second midnight part reconciles independently",function()
        local start=os.time{year=2026,month=11,day=1,hour=23,min=59,sec=50}
        local rows,remote={row(1,start,20)},{}
        local _,drain,created,_,saved=fixture(rows,{remote=remote,request=function(method,path,body)
            if method=="POST" and path=="/sessions" and body.items[1].started_at==os.date("!%Y-%m-%dT%H:%M:%SZ",start+10) then
                local p=JSON.decode(JSON.encode(body.items[1]));p.id=99;remote[#remote+1]=p
                return true,nil,"lost second response"
            end
            return false
        end})
        drain();equal(#created,1)
        local restored,run,new=fixture(rows,{remote=remote},saved());run()
        equal(#new,0);assert(restored.state.acks.row1)
    end)
    test("authentication failures stop uploads until credentials are replaced",function()
        local e,drain,created,calls=fixture({row(1)},{request=function() return true,nil,"Authentication failed",401 end})
        drain();assert(e.state.auth_error);equal(#created,0);equal(#calls,1)
        drain();equal(#calls,1)
    end)
    test("completion waits for native close to flush its active page",function()
        local e,drain,_,calls=fixture({row(1)})
        e:complete("a",2000,true)
        drain()
        for _,c in ipairs(calls) do assert(c.method~="PATCH") end
        assert(not e.state.completions[1].done)
        e.state.completions[1].wait_for_close=nil
        drain();equal(calls[#calls].method,"PATCH")
    end)
    test("valid ISBN-10 matches ISBN-13 before title and author",function()
        local e,drain=fixture({row(1)},{books={{id=8,title="Different edition title",author="Different author",product={isbn="9780141439549"}}}})
        e.state.meta.a={title="Title",authors="Author",isbn="0141439548"}
        drain();equal(e.state.maps.a,8)
    end)
    test("an invalid ISBN checksum cannot override a matching title and author",function()
        local e,drain=fixture({row(1)},{books={{id=8,title="Other",author="Other",product={isbn="9780141439549"}},{id=9,title="Title",author="Author"}}})
        e.state.meta.a={title="Title",authors="Author",isbn="0141439549"}
        drain();equal(e.state.maps.a,9)
    end)
    test("new reading after local completion requires an explicit reread boundary",function()
        local rows={row(1)}
        local e,drain,created=fixture(rows)
        e:reading("a",900);e:complete("a",1500);drain()
        rows[#rows+1]=row(2,1600)
        drain();equal(#created,1)
        assert(e.state.errors.a:find("reread"))
        e:reread("a",1550);drain();equal(#created,2)
    end)
    test("close-flushed rows behind an active cursor upload before completion",function()
        local rows={row(1,1000),row(3,3000)}
        local e,_,created,calls=fixture(rows)
        e:complete("a",2000,true)
        for _=1,100 do
            e:step()
            if #created==1 then break end
        end
        assert(e.scan_done and #created==1)
        table.insert(rows,2,row(2,1100))
        e:rescan()
        e.state.completions[1].wait_for_close=nil
        for _=1,200 do if not e:step() then break end end
        local late,completion
        for i,call in ipairs(calls) do
            if call.method=="POST" and call.path=="/sessions" and call.body.items[1].started_at==os.date("!%Y-%m-%dT%H:%M:%SZ",1100) then late=i end
            if call.method=="PATCH" and call.body.items[1].status=="finished" then completion=i end
        end
        assert(late and completion and late<completion,"native close reading must precede completion")
        assert(e.state.acks.row2 and e.state.completions[1].done)
    end)
    test("a first-page read finalized after marking complete keeps its completion boundary",function()
        local e=fixture({row(1)})
        e:complete("a",2000,true)
        e:reading("a",1000)
        equal(e.state.readthroughs.a[1].completed,2000)
    end)
end
