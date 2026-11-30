return function(test,equal)
    local Sync,JSON=require("readwisebooks_sync"),require("json")
    local function fixture(state)
        local requests=0
        local e=Sync.new(state or {enabled=true},{scan=function() return {},nil,nil,true end},function()
            requests=requests+1;return {results={},next=JSON.util.null}
        end,function() end)
        return e,function() return requests end
    end
    local function finish(e)
        for _=1,10 do if not e:step() then return end end
        error("empty check should finish")
    end
    test("exclusion count includes only current statistics books and refreshes without changing saved exclusions",function()
        local e,requests=fixture({enabled=false,excluded={present=true,removed=true}})
        local rows={{book="present"},{book="present"},{book="included"}}
        e.source.listBooks=function() return rows end
        local before=JSON.encode(e.state)
        equal(e:status({}).excluded,1)
        assert(e:status({}).message:find("1 book excluded.",1,true))
        rows={};equal(e:status({}).excluded,0)
        assert(not e:status({}).message:find("book excluded",1,true))
        equal(JSON.encode(e.state),before);equal(requests(),0)
    end)
    test("unavailable statistics do not report stale exclusions as a current count",function()
        local e=fixture({enabled=false,excluded={removed=true}})
        e.source.listBooks=function() return nil,"Unavailable" end
        local status=e:status({})
        equal(status.excluded,nil)
        assert(status.message:find("Exclusion count unavailable",1,true))
        assert(not status.message:find("1 book excluded",1,true))
    end)
    test("caught up requires a finished scan, not empty counters",function()
        local e=fixture()
        assert(e:status({}).heading~="Caught up")
        equal(e:status({running=true}).heading,"Working")
        finish(e)
        equal(e:status({}).heading,"Caught up")
        assert(e:status({}).message:find("Done"))
        e:rescan()
        assert(e:status({}).heading~="Caught up")
    end)
    test("held raw history prevents caught up even with no frozen sessions",function()
        local e=fixture();finish(e)
        e.state.meta.a={title="A book"}
        e.state.errors.a="Backwards navigation needs API validation; source retained."
        local status=e:status({})
        equal(status.heading,"Needs attention")
        assert(status.message:find("Finished checking"))
        equal(#status.held,1)
        equal(status.held[1].title,"A book")
        assert(not status.held[1].reasons[1]:find("API"))
        equal(e:status({running=true}).heading,"Working")
    end)
    test("uncertain uploads and book warnings are grouped without hiding either",function()
        local e=fixture();finish(e)
        e.state.meta.a={title="A book"}
        e.state.errors.a="Backwards navigation needs API validation; source retained."
        e.state.manifests={{parts={{book="a",uncertain=true,error="Uncertain or overlapping session: retained for reconciliation; not resent."}}}}
        local status=e:status({})
        equal(status.heading,"Needs attention")
        equal(#status.held,1)
        equal(#status.held[1].reasons,2)
        assert(table.concat(status.held[1].reasons," "):find("Retry failed items"))
    end)
    test("completion waiting for close stays visible until confirmed",function()
        local e=fixture();finish(e)
        e.state.meta.a={title="Finished book"}
        e:complete("a",2000,true)
        local status=e:status({})
        assert(status.heading~="Caught up")
        equal(status.held[1].title,"Finished book")
        assert(status.held[1].reasons[1]:find("Close this book"))
    end)
    test("idle, offline, authentication, and storage failures have actionable states",function()
        local e=fixture()
        e.state.enabled=false;equal(e:status({}).heading,"Idle")
        e.state.enabled=true
        equal(e:status({online=false}).heading,"Needs attention")
        assert(e:status({online=false}).message:find("Wi-Fi",1,true))
        e.state.auth_error=true
        assert(e:status({running=true}).message:find("token"))
        e.state.auth_error=nil
        assert(e:status({error="Sync bookkeeping could not be saved."}).message:find("space"))
        assert(e:status({statistics_enabled=false}).message:find("Reading statistics"))
    end)
    test("manual mode distinguishes active uploads from a completed check",function()
        local e=fixture({enabled=false})
        equal(e:status({running=true}).heading,"Working")
        for _=1,10 do if not e:step(true) then break end end
        local status=e:status({})
        equal(status.heading,"Caught up")
        assert(status.message:find("nothing is uploading",1,true))
        assert(status.message:find("Automatic uploads are off",1,true))
        equal(e:status({scheduled=true}).heading,"Working")
        e.state.meta.a={title="Held book"};e.state.errors.a="Backwards navigation"
        local held=e:status({})
        equal(held.heading,"Needs attention")
        assert(held.message:find("No uploads are running",1,true))
    end)
    test("new reading and completion invalidate the last finished check",function()
        local e=fixture();finish(e)
        e:reading("a",1000)
        assert(e:status({}).heading~="Caught up")
        finish(e)
        e:complete("a",2000,true)
        assert(e:status({}).heading~="Caught up")
    end)
    test("status is read-only and lists all held books in a stable order",function()
        local e,requests=fixture();finish(e)
        for n=20,1,-1 do
            local key=tostring(n)
            e.state.meta[key]={title=string.format("Book %02d",n)}
            e.state.errors[key]="Missing native title/author; open the book or link it after fixing metadata."
        end
        local before=requests()
        local status=e:status({})
        equal(#status.held,20)
        equal(status.held[1].title,"Book 01")
        equal(status.held[20].title,"Book 20")
        equal(requests(),before)
    end)
    test("errors distinguish an active check, a finished check, and an interrupted check",function()
        local e=fixture()
        e.last_error="Network or TLS request failed or timed out."
        assert(e:status({running=true}).message:find("still in progress",1,true))
        assert(e:status({}).message:find("couldn't finish",1,true))
        finish(e)
        assert(e:status({}).message:find("Finished checking",1,true))
    end)
end
