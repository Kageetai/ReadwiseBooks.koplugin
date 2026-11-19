return function(test,equal)
    local module=os.getenv("READWISEBOOK_SQLITE_MODULE")
    if not module then return end
    -- Host-only adapter: these unused xsys helpers are not involved in prepare/step.
    local previous=package.loaded.xsys
    package.loaded.xsys=package.loaded.xsys or {string={}}
    local sql=dofile(module)
    package.loaded.xsys=previous
    local Source=require("readwisebook_source")
    local file=os.tmpname()
    local db=sql.open(file)
    db:prepare("CREATE TABLE book(id INTEGER,title TEXT,authors TEXT,md5 TEXT)"):step()
    db:prepare("CREATE TABLE page_stat_data(id_book INTEGER,page INTEGER,start_time INTEGER,duration INTEGER,total_pages INTEGER)"):step()
    db:prepare("INSERT INTO book VALUES(1,'Title','Author','digest')"):step()
    for n=1,205 do
        db:prepare(string.format("INSERT INTO page_stat_data VALUES(1,%d,%d,10,1000)",n,1000+n*30)):step()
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
    test("missing native database is not created",function()
        local missing=file.."-missing"
        local rows=Source.new(missing,sql.open,function(s) return s end):scan()
        equal(rows,nil)
        equal(io.open(missing,"rb"),nil)
    end)
    test("historical backlog drains automatically across bounded SQLite batches",function()
        local Sync=require("readwisebook_sync")
        local JSON=require("json")
        local state,posts={enabled=true},0
        local engine=Sync.new(state,Source.new(file,sql.open,function(s) return s end),function(method,path,body)
            if method=="GET" and path:find("/books",1,true) then return {results={{id=8,title="Title",author="Author",status="finished"}},next=JSON.util.null} end
            if method=="GET" then return {results={},next=JSON.util.null} end
            posts=posts+1;return {results={{status="created",session_id=posts}}}
        end,function() end)
        for _=1,300 do if not engine:step() then break end end
        equal(posts,3)
        local n=0;for _ in pairs(state.acks) do n=n+1 end
        equal(n,205)
        engine:begin()
        for _=1,300 do if not engine:step() then break end end
        equal(posts,3)
    end)
    test("a corrected native title cannot reimport an acknowledged 0.2.0 library",function()
        local JSON,Sync=require("json"),require("readwisebook_sync")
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
    os.remove(file)
end
