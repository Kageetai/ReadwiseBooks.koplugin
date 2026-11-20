return function(test,equal)
    local M,JSON=require("scripts.migrate_sessions"),require("json")
    local function clone(x) return JSON.decode(JSON.encode(x)) end
    local function fixture(options,journal)
        options=options or {}
        local source={}
        for n=1,12 do source[n]={id=n,book_id=1,started_at=string.format("2026-11-01T00:%02d:00Z",n),ended_at=string.format("2026-11-01T00:%02d:20Z",n),paused_seconds=2,format="ebook",percent_at_start=n/100,percent_at_end=(n+1)/100,timezone="Europe/Berlin",device={model="Palma 2",type="Handset",vendor="ONYX"}} end
        if options.duplicate_source then source[2]=clone(source[1]);source[2].id=2 end
        local dest=clone(options.dest or {})
        journal=journal or {from=1,to=2,expected=12}
        local durable,posts,deletes=clone(journal),0,0
        local function request(method,path,body)
            if method=="GET" then
                local list=path:find("book_ids=1",1,true) and source or dest
                return {results=clone(list),next=JSON.util.null}
            elseif method=="POST" then
                posts=posts+1;assert(#body.items<=10)
                local results={}
                for _,p in ipairs(body.items) do
                    local original=tonumber(p.started_at:match("T00:(%d+):"))
                    assert(durable.uncertain[tostring(original)],"POST requires durable uncertainty")
                    equal(p.publish_to_feed,false);equal(p.book_id,2)
                    local copy=clone(p);copy.id=100+#dest;dest[#dest+1]=copy
                    results[#results+1]={status="created",session_id=copy.id}
                end
                if options.lost then options.lost=false;return nil,"Lost response" end
                return {results=results}
            elseif method=="DELETE" then
                deletes=deletes+1;assert(durable.deleting and durable.target_ids)
                equal(#dest,12)
                if options.partial_delete then table.remove(source,1);return nil,"Interrupted delete" end
                source={};return {results={}}
            end
            error("unexpected request")
        end
        local function save() durable=clone(journal) end
        return journal,request,save,function() return source,dest,posts,deletes,durable end
    end
    test("migration copies once, verifies before deletion, and restart never duplicates confirmed sessions",function()
        local j,request,save,inspect=fixture()
        M.run(j,request,save)
        local source,dest,posts,deletes=inspect()
        equal(#source,0);equal(#dest,12);equal(posts,2);equal(deletes,1)
        assert(j.finished and j.moved==12)
        M.run(j,request,save)
        local _,_,again=inspect();equal(again,posts)
    end)
    test("lost migration responses reconcile accepted copies without another POST",function()
        local j,request,save,inspect=fixture({lost=true})
        assert(not pcall(M.run,j,request,save))
        local source,dest,posts,deletes=inspect()
        equal(#source,12);equal(#dest,10);equal(posts,1);equal(deletes,0)
        M.run(j,request,save)
        source,dest,posts,deletes=inspect()
        equal(#source,0);equal(#dest,12);equal(posts,2);equal(deletes,1)
    end)
    test("uncertain absent migration copies are never automatically resent",function()
        local j,request,save,inspect=fixture()
        j.uncertain={["1"]=true};save()
        assert(not pcall(M.run,j,request,save))
        local source,_,posts,deletes=inspect();equal(#source,12);equal(posts,0);equal(deletes,0)
    end)
    test("ambiguous destination copies abort without deleting originals",function()
        local p={id=99,book_id=2,started_at="2026-11-01T00:01:00Z",ended_at="2026-11-01T00:01:20Z",paused_seconds=2,format="ebook",percent_at_start=.01,percent_at_end=.02,timezone="Europe/Berlin",device={model="Palma 2",type="Handset",vendor="ONYX"}}
        local other=clone(p);other.id=100
        local j,request,save,inspect=fixture({dest={p,other}})
        assert(not pcall(M.run,j,request,save))
        local source,_,posts,deletes=inspect();equal(#source,12);equal(posts,0);equal(deletes,0)
    end)
    test("partial source deletion keeps recovery journal and confirms remaining originals before retry",function()
        local j,request,save,inspect=fixture({partial_delete=true})
        assert(not pcall(M.run,j,request,save))
        local source,dest,posts,_,saved=inspect()
        equal(#source,11);equal(#dest,12);equal(posts,2);assert(saved.deleting and not saved.finished)
    end)
    test("failed source preflight cannot be bypassed by retrying the same journal",function()
        local j,request,save,inspect=fixture({duplicate_source=true})
        for _=1,2 do
            assert(not pcall(M.run,j,request,save));equal(j.originals,nil)
            local source,_,posts,deletes=inspect();equal(#source,12);equal(posts,0);equal(deletes,0)
        end
    end)
end
