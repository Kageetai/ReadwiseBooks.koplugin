return function(test,equal)
    local module=os.getenv("READWISEBOOKS_SQLITE_MODULE")
    if not module then return end
    -- Host-only adapter: these unused xsys helpers are not involved in prepare/step.
    local previous=package.loaded.xsys
    package.loaded.xsys=package.loaded.xsys or {string={}}
    local sql=dofile(module)
    package.loaded.xsys=previous
    local Source=require("readwisebooks_source")
    local file=os.tmpname()
    local db=sql.open(file)
    local setup=db:prepare("CREATE TABLE book(id INTEGER,title TEXT,authors TEXT,md5 TEXT)");setup:step();setup:close()
    setup=db:prepare("CREATE TABLE page_stat_data(id_book INTEGER,page INTEGER,start_time INTEGER,duration INTEGER,total_pages INTEGER)");setup:step();setup:close()
    setup=db:prepare("INSERT INTO book VALUES(1,'Title','Author','digest')");setup:step();setup:close()
    for n=1,205 do
        setup=db:prepare(string.format("INSERT INTO page_stat_data VALUES(1,%d,%d,10,1000)",n,1000+n*30));setup:step();setup:close()
    end
    db:close()
    test("real SQLite scanning pages through raw native rows without modifying them",function()
        local source=Source.new(file,sql.open,function(s) return s end)
        local first,_,cursor,done=assert(source:scan())
        equal(#first,101);equal(done,false)
        local second,_,cursor2,done2=source:scan(cursor)
        equal(second[2].rowid,101);equal(done2,false)
        local third,_,_,done3=source:scan(cursor2)
        equal(third[#third].rowid,205);equal(done3,true)
        local rows=assert(source:load({{id=1,key=first[1].key}}))
        equal(rows[1].duration,10)
        local check=sql.open(file,"ro")
        equal(tonumber(check:prepare("SELECT count(*) FROM page_stat_data"):step()[1]),205)
        check:close()
    end)
    test("exclusion catalog uses current native history without changing active scan state",function()
        local source=Source.new(file,sql.open,function(s) return s end)
        source.history_start=4000;source.excluded={["md5:digest"]=true}
        local _,_,cursor=source:scan()
        local previous,frontier=source.previous,source.frontier
        local edit=sql.open(file,"rw")
        edit:prepare("INSERT INTO book VALUES(2,'Article','Author','article-digest')"):step()
        edit:prepare("INSERT INTO book VALUES(3,'No recorded history','Author','empty-digest')"):step()
        edit:prepare("INSERT INTO page_stat_data VALUES(2,1,100,10,1000)"):step();edit:close()
        local books=assert(source:listBooks());equal(#books,2)
        local found={};for _,book in ipairs(books) do found[book.book]=book.title end
        equal(found["md5:digest"],"Title");equal(found["md5:article-digest"],"Article")
        equal(source.previous,previous);equal(source.frontier,frontier)
        local next_rows=assert(source:scan(cursor));assert(#next_rows>0)
        edit=sql.open(file,"rw");edit:prepare("DELETE FROM page_stat_data WHERE id_book=2"):step();edit:close()
        books=assert(source:listBooks());equal(#books,1);equal(books[1].book,"md5:digest")
        edit=sql.open(file,"rw");edit:prepare("DELETE FROM book WHERE id IN (2,3)"):step();edit:close()
    end)
    test("missing native database is not created",function()
        local missing=file.."-missing"
        local rows=Source.new(missing,sql.open,function(s) return s end):scan()
        equal(rows,nil)
        equal(io.open(missing,"rb"),nil)
    end)
    test("history cutoff seeks directly to eligible native rows and preserves cursor pagination",function()
        local source=Source.new(file,sql.open,function(s) return s end)
        source.history_start=4000
        local first,_,cursor,done=source:scan()
        equal(first[1].rowid,100);equal(#first,101);equal(done,false)
        local second,_,_,finished=source:scan(cursor)
        equal(second[2].rowid,200);equal(finished,true)
        local old=assert(source:load({{id=1,key=require("readwisebooks_history").fingerprint({book="md5:digest",page=1,start_time=1030,duration=10,total_pages=1000},function(s)return s end)}}))
        equal(old[1].start_time,1030)
    end)
    test("historical backlog drains automatically across bounded SQLite batches",function()
        local Sync=require("readwisebooks_sync")
        local JSON=require("json")
        local state,posts={enabled=true},0
        local engine=Sync.new(state,Source.new(file,sql.open,function(s) return s end),function(method,path,body)
            if method=="GET" and path:find("/books",1,true) then return {results={{id=8,title="Title",author="Author",status="finished"}},next=JSON.util.null} end
            if method=="GET" then return {results={},next=JSON.util.null} end
            local results={}
            for _,p in ipairs(body.items) do
                assert(p.percent_at_start>=0 and p.percent_at_start<=p.percent_at_end)
                posts=posts+1;results[#results+1]={status="created",session_id=posts}
            end
            return {results=results}
        end,function() end)
        for _=1,300 do if not engine:step() then break end end
        equal(posts,3)
        local n=0;for _ in pairs(state.acks) do n=n+1 end
        equal(n,205)
        engine:begin()
        for _=1,300 do if not engine:step() then break end end
        equal(posts,3)
    end)
    test("read-only scans are reused until native edits or older inserts",function()
        local old_lfs=package.loaded["libs/libkoreader-lfs"]
        package.loaded["libs/libkoreader-lfs"]={attributes=function(path)
            local handle=io.open(path,"rb")
            if not handle then return end
            handle:close()
            return {dev=1,ino=1}
        end}
        local JSON=require("json")
        local source=Source.new(file,function(path,mode)
            equal(mode,"ro")
            return sql.open(path,mode)
        end,function(s) return s end)
        local scans,posts=0,0
        source.scan=function(self,...)
            scans=scans+1
            return Source.scan(self,...)
        end
        local engine=require("readwisebooks_sync").new({enabled=true},source,function(method,path,body)
            if method=="GET" then
                return {results=path:find("/books",1,true) and {{id=8,title="Title",author="Author",status="finished"}} or {},next=JSON.util.null}
            end
            local results={}
            for _ in ipairs(body.items) do
                posts=posts+1;results[#results+1]={status="created",session_id=posts}
            end
            return {results=results}
        end,function() end)
        local function drain()
            engine:begin()
            for _=1,300 do if not engine:step() then return end end
            error("drain did not finish")
        end
        drain()
        local previous_scans,previous_posts=scans,posts
        drain();equal(scans,previous_scans)
        local edit=sql.open(file,"rw")
        edit:prepare("UPDATE page_stat_data SET duration=11 WHERE rowid=1"):step()
        edit:prepare("INSERT INTO page_stat_data VALUES(1,1,1000,10,1000)"):step()
        edit:close()
        drain()
        assert(scans>previous_scans)
        equal(posts,previous_posts+1)
        assert(engine.state.errors["md5:digest"]:find("changed",1,true))
        edit=sql.open(file,"rw")
        edit:prepare("DELETE FROM page_stat_data WHERE start_time=1000"):step()
        edit:prepare("UPDATE page_stat_data SET duration=10 WHERE rowid=1"):step()
        edit:close()
        source.revision_conn:close()
        package.loaded["libs/libkoreader-lfs"]=old_lfs
    end)
    test("backward movement across scan batches is uploaded and acknowledged once",function()
        local edit=sql.open(file,"rw")
        edit:prepare("UPDATE page_stat_data SET page=50 WHERE rowid=101"):step();edit:close()
        local JSON,Sync=require("json"),require("readwisebooks_sync")
        local state,posts={enabled=true},0
        local engine=Sync.new(state,Source.new(file,sql.open,function(s) return s end),function(method,path,body)
            if method=="GET" and path:find("/books",1,true) then
                return {results={{id=8,title="Title",author="Author",status="finished"}},next=JSON.util.null}
            elseif method=="GET" then return {results={},next=JSON.util.null} end
            local results={}
            for _,p in ipairs(body.items) do
                assert(p.percent_at_start<=p.percent_at_end)
                posts=posts+1;results[#results+1]={status="created",session_id=posts}
            end
            return {results=results}
        end,function() end)
        for _=1,300 do if not engine:step() then break end end
        local count=0;for _ in pairs(state.acks) do count=count+1 end
        equal(count,205);equal(posts,3);equal(state.errors["md5:digest"],nil)
        engine:begin()
        for _=1,300 do if not engine:step() then break end end
        equal(posts,3)
        edit=sql.open(file,"rw")
        edit:prepare("UPDATE page_stat_data SET page=101 WHERE rowid=101"):step();edit:close()
    end)
    test("duplicate boundary rows and page-zero time drain without changing native statistics",function()
        local edit=sql.open(file,"rw")
        edit:prepare("INSERT INTO page_stat_data SELECT id_book,page,start_time,duration,total_pages FROM page_stat_data WHERE rowid=100"):step()
        edit:prepare("UPDATE page_stat_data SET page=0 WHERE rowid=7"):step();edit:close()
        local JSON,Sync=require("json"),require("readwisebooks_sync")
        local state,posts={enabled=true},0
        local engine=Sync.new(state,Source.new(file,sql.open,function(s) return s end),function(method,path,body)
            if method=="GET" and path:find("/books",1,true) then
                return {results={{id=8,title="Title",author="Author",status="finished"}},next=JSON.util.null}
            elseif method=="GET" then return {results={},next=JSON.util.null} end
            local p=body.items[1];assert(p.percent_at_start>=0 and p.percent_at_end>=p.percent_at_start)
            local results={}
            for _,p in ipairs(body.items) do
                assert(p.percent_at_start>=0 and p.percent_at_start<=p.percent_at_end)
                posts=posts+1;results[#results+1]={status="created",session_id=posts}
            end
            return {results=results}
        end,function() end)
        for _=1,300 do if not engine:step() then break end end
        local count=0;for _ in pairs(state.acks) do count=count+1 end
        equal(count,205);equal(posts,4);equal(state.errors["md5:digest"],nil)
        engine:begin()
        for _=1,300 do if not engine:step() then break end end
        equal(posts,4)
        edit=sql.open(file,"rw")
        equal(tonumber(edit:prepare("SELECT count(*) FROM page_stat_data"):step()[1]),206)
        equal(tonumber(edit:prepare("SELECT page FROM page_stat_data WHERE rowid=7"):step()[1]),0)
        edit:prepare("DELETE FROM page_stat_data WHERE rowid=206"):step()
        edit:prepare("UPDATE page_stat_data SET page=7 WHERE rowid=7"):step();edit:close()
    end)
    test("contained records across SQLite scan boundaries count once and stay unchanged",function()
        local JSON,Sync=require("json"),require("readwisebooks_sync")
        for _,extra in ipairs{{start=4002,duration=4,active=2050},{start=4000,duration=15,active=2055}} do
            local edit=sql.open(file,"rw")
            edit:prepare(string.format("INSERT INTO page_stat_data VALUES(1,100,%d,%d,1000)",extra.start,extra.duration)):step();edit:close()
            local state,posts,active={enabled=true},0,0
            local engine=Sync.new(state,Source.new(file,sql.open,function(s) return s end),function(method,path,body)
                if method=="GET" then return {results=path:find("/books",1,true) and {{id=8,title="Title",author="Author",status="finished"}} or {},next=JSON.util.null} end
                local results={}
                for _,p in ipairs(body.items) do
                    posts=posts+1;results[#results+1]={status="created",session_id=posts}
                    local function epoch(s)
                        local y,m,d,h,min,sec=s:match("(%d+)%-(%d+)%-(%d+)T(%d+):(%d+):(%d+)")
                        return os.time{year=y,month=m,day=d,hour=h,min=min,sec=sec}
                    end
                    active=active+epoch(p.ended_at)-epoch(p.started_at)-p.paused_seconds
                end
                return {results=results}
            end,function() end)
            for _=1,300 do if not engine:step() then break end end
            equal(state.errors["md5:digest"],nil);equal(active,extra.active)
            equal(engine:status({}).heading,"Caught up")
            local before=posts;engine:begin()
            for _=1,300 do if not engine:step() then break end end
            equal(posts,before)
            edit=sql.open(file,"rw")
            equal(tonumber(edit:prepare("SELECT count(*) FROM page_stat_data"):step()[1]),206)
            equal(tonumber(edit:prepare("SELECT duration FROM page_stat_data WHERE rowid=206"):step()[1]),extra.duration)
            edit:prepare("DELETE FROM page_stat_data WHERE rowid=206"):step();edit:close()
        end
    end)
    test("same-timestamp groups spanning scans expose the containing row first",function()
        local edit=sql.open(file,"rw")
        for n=1,102 do
            local insert=edit:prepare(string.format("INSERT INTO page_stat_data VALUES(1,100,4000,%d,1000)",n==102 and 20 or 4))
            insert:step();insert:close()
        end
        edit:close()
        local H=require("readwisebooks_history")
        local source=Source.new(file,sql.open,function(s) return s end)
        local ack,selected={},{}
        local cursor
        repeat
            local rows,err,next_cursor,done=source:scan(cursor);assert(not err)
            local m,errors=H.plan(rows,ack,30)
            equal(next(errors),nil)
            for _,r in ipairs(m.rows) do ack[r.key]=true end
            for _,part in ipairs(m.parts) do
                for _,ref in ipairs(part.refs) do
                    for _,r in ipairs(rows) do if r.rowid==ref.id and r.start_time==4000 then selected[#selected+1]=r.duration end end
                end
            end
            cursor=next_cursor
            if done then break end
        until false
        equal(#selected,1);equal(selected[1],20)
        edit=sql.open(file,"rw");edit:prepare("DELETE FROM page_stat_data WHERE rowid>205"):step();edit:close()
    end)
    test("a corrected native title cannot reimport an acknowledged 0.2.0 library",function()
        local JSON,Sync=require("json"),require("readwisebooks_sync")
        local legacy=JSON.encode({"digest","Title","Author"})
        local state={enabled=true,meta={[legacy]={md5="digest",title="Title",authors="Author"}},maps={[legacy]=8},acks={}}
        for n=1,205 do state.acks[JSON.encode({legacy,n,1000+n*30,10,1000})]=true end
        local edit=sql.open(file,"rw")
        edit:prepare("UPDATE book SET title='Corrected', authors='Corrected author' WHERE id=1"):step();edit:close()
        local writes=0
        local engine=Sync.new(state,Source.new(file,sql.open,function(s) return s end),function(method)
            if method~="GET" then writes=writes+1 end
            return {results={{id=8,title="Title",author="Author",status="finished"}},next=JSON.util.null}
        end,function() end)
        for _=1,300 do if not engine:step() then break end end
        equal(writes,0)
        equal(state.maps[legacy],8)
        local count=0;for _ in pairs(state.acks) do count=count+1 end
        equal(count,205)
    end)
    test("cross-batch overlaps retain their full interval context",function()
        local edit=sql.open(file,"rw")
        edit:prepare("UPDATE page_stat_data SET duration=10000 WHERE rowid=1"):step()
        edit:close()
        local source=Source.new(file,sql.open,function(s) return s end)
        local _,_,cursor=source:scan()
        local second=source:scan(cursor)
        equal(second[1].rowid,1)
        assert(second[1].context)
    end)
    test("excluded long spans do not hide genuine included overlaps across batches",function()
        local edit=sql.open(file,"rw")
        edit:prepare("INSERT INTO book VALUES(2,'Manual','Author','excluded-digest')"):step()
        edit:prepare("INSERT INTO page_stat_data VALUES(2,1,1031,20000,1000)"):step();edit:close()
        local JSON,Sync=require("json"),require("readwisebooks_sync")
        local posts=0
        local state={enabled=true,excluded={["md5:excluded-digest"]=true},maps={["md5:digest"]=8}}
        local engine=Sync.new(state,Source.new(file,sql.open,function(s) return s end),function(method,path)
            if method=="GET" then return {results=path:find("/books",1,true) and {{id=8,status="finished"}} or {},next=JSON.util.null} end
            posts=posts+1;return {results={{status="created",session_id=posts}}}
        end,function() end)
        for _=1,300 do if not engine:step() then break end end
        equal(posts,0)
        assert(state.errors["md5:digest"]:find("Overlapping",1,true))
        equal(state.errors["md5:excluded-digest"],nil)
    end)
    os.remove(file)
end
