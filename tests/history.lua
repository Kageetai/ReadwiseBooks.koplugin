return function(test, equal)
    local H = require("readwisebooks_history")
    local function row(id, start, duration, page, book, total)
        return { rowid = id, key = "row" .. id, book = book or "a", start_time = start,
            duration = duration, page = page or 1, total_pages = total or 100 }
    end
    test("consecutive spans merge active time but exclude gaps", function()
        local m = H.plan({ row(1, 1000, 20, 1), row(2, 1025, 20, 2) }, {}, 30)
        equal(#m.parts, 1)
        local p = assert(H.payload(m.parts[1], { [1] = row(1,1000,20,1), [2] = row(2,1025,20,2) }, 8, "Europe/Berlin"))
        equal(p.paused_seconds, 5)
        equal(p.percent_at_start, 0)
        equal(p.percent_at_end, .02)
        equal(p.publish_to_feed, false)
    end)
    test("another book, layout changes, and acknowledged spans break grouping", function()
        local rows = { row(1,1000,10), row(2,1010,10,1,"b"), row(3,1020,10,2), row(4,1030,10,3,"a",200) }
        equal(#H.plan(rows, {},30).parts, 4)
        equal(#H.plan({ rows[1], row(5,1010,10,2), rows[3] }, { row5 = true },30).parts, 2)
    end)
    test("midnight row splits with fixed per-part source associations", function()
        local start = os.time{year=2026,month=11,day=1,hour=23,min=59,sec=50}
        local r = row(1,start,20)
        local m = H.plan({r},{},30)
        equal(#m.parts,2)
        equal(m.parts[1].refs[1].id,1)
        equal(m.parts[2].refs[1].id,1)
        local p = assert(H.payload(m.parts[2],{[1]=r},8,"Europe/Berlin"))
        equal(p.percent_at_start,.005)
        equal(p.percent_at_end,.01)
    end)
    test("overlapping and invalid-layout spans stay unsent", function()
        local m, errors = H.plan({row(1,1000,20),row(2,1010,20),row(3,1100,10,1,"b",0)}, {},30)
        equal(#m.parts,0)
        assert(errors.row1 and errors.row2 and errors.row3)
    end)
    test("backward page movements split sessions and preserve all reading time",function()
        local rows={row(1,1000,10,5),row(2,1015,10,3),row(3,1030,10,4),row(4,1045,10,3)}
        local manifest,errors=H.plan(rows,{},30)
        equal(next(errors),nil)
        equal(#manifest.rows,4);equal(#manifest.parts,3)
        local by_id={};for _,r in ipairs(rows) do by_id[r.rowid]=r end
        local first=assert(H.payload(manifest.parts[1],by_id,8,"Europe/Berlin"))
        local second=assert(H.payload(manifest.parts[2],by_id,8,"Europe/Berlin"))
        local third=assert(H.payload(manifest.parts[3],by_id,8,"Europe/Berlin"))
        equal(first.percent_at_start,.04);equal(first.percent_at_end,.05)
        equal(second.percent_at_start,.02);equal(second.percent_at_end,.04)
        equal(third.percent_at_start,.02);equal(third.percent_at_end,.03)
        equal(second.paused_seconds,5)
        local active=0
        for _,part in ipairs(manifest.parts) do
            local payload=assert(H.payload(part,by_id,8,"Europe/Berlin"))
            active=active+part.finish-part.start-payload.paused_seconds
            assert(payload.percent_at_start<=payload.percent_at_end)
        end
        equal(active,40)
    end)
    test("completion and reread boundaries split otherwise mergeable spans",function()
        local rows={row(1,1000,20),row(2,1020,20,2)}
        local m=H.plan(rows,{},30,{a={1025}})
        equal(#m.parts,2)
        equal(m.parts[1].finish,1025)
        equal(m.parts[2].start,1025)
    end)
    test("identical native statistics count once without hiding genuine overlaps",function()
        local a,b=row(1,1000,10,1),row(2,1000,10,1)
        b.key=a.key
        local m,errors=H.plan({a,b},{},30)
        equal(next(errors),nil);equal(#m.rows,1);equal(#m.parts,1)
        local p=assert(H.payload(m.parts[1],{[1]=a},8,"Europe/Berlin"))
        equal(m.parts[1].finish-m.parts[1].start-p.paused_seconds,10)
        equal(#H.plan({a,b},{row1=true},30).parts,0)
        local overlap,issues=H.plan({a,row(3,1005,10,1)},{},30)
        equal(#overlap.parts,0);assert(issues.row1 and issues.row3)
    end)
    test("contained same-page records use only the containing span without changing source rows",function()
        for _,inner_start in ipairs{1000,1010} do
            local outer,inner=row(1,1000,15,4),row(2,inner_start,4,4)
            local m,errors=H.plan({outer,inner},{},30)
            equal(next(errors),nil);equal(#m.rows,1);equal(#m.parts,1)
            equal(m.parts[1].refs[1].id,1)
            local p=assert(H.payload(m.parts[1],{[1]=outer},8,"Europe/Berlin"))
            equal(m.parts[1].finish-m.parts[1].start-p.paused_seconds,15)
            equal(inner.duration,4);equal(inner.start_time,inner_start)
            equal(#H.plan({outer,inner},{row1=true},30).parts,0)
        end
    end)
    test("same-start containment chooses the longer row even when it appears second",function()
        local m,errors=H.plan({row(1,1000,4,4),row(2,1000,15,4)},{},30)
        equal(next(errors),nil);equal(#m.rows,1);equal(m.parts[1].refs[1].id,2)
    end)
    test("containment cannot hide different pages, layouts, books, or partial overlaps",function()
        for _,other in ipairs{row(2,1010,4,5),row(2,1010,4,4,"a",200),
            row(2,1010,4,4,"b"),row(2,1010,10,4)} do
            local m,errors=H.plan({row(1,1000,15,4),other},{},30)
            equal(#m.parts,0);assert(errors.row1 and errors.row2)
        end
        local m,errors=H.plan({row(1,1000,15,4),row(2,1010,4,4),row(3,1012,10,5)},{},30)
        equal(#m.parts,0);assert(errors.row1 and errors.row3)
    end)
    test("containing context suppresses covered rows but excluded or out-of-range context does not",function()
        local outer,inner=row(1,1000,15,4),row(2,1010,4,4)
        outer.context=true
        local m,errors=H.plan({outer,inner},{},30)
        equal(next(errors),nil);equal(#m.parts,0)
        local selected,issues=H.plan({outer,inner},{},30,nil,nil,1005)
        equal(next(issues),nil);equal(selected.parts[1].refs[1].id,2)
        outer.book="b"
        local included,problems=H.plan({outer,inner},{},30,nil,{b=true})
        equal(next(problems),nil);equal(included.parts[1].refs[1].id,2)
    end)
    test("duplicate context cannot hide an eligible row at a scan boundary",function()
        local context,eligible=row(1,1000,10,1),row(2,1000,10,1)
        context.context=true;eligible.key=context.key
        local m,errors=H.plan({context,eligible},{},30)
        equal(next(errors),nil);equal(#m.rows,1);equal(m.parts[1].refs[1].id,2)
        eligible.context=true;context.context=nil
        local first,issues=H.plan({context,eligible},{},30)
        equal(next(issues),nil);equal(first.parts[1].refs[1].id,1)
    end)
    test("page-zero rows retain time at zero progress across midnight",function()
        local start=os.time{year=2026,month=11,day=1,hour=23,min=59,sec=50}
        local r=row(1,start,20,0)
        local m,errors=H.plan({r},{},30)
        equal(next(errors),nil);equal(#m.parts,2)
        local active=0
        for _,part in ipairs(m.parts) do
            local p=assert(H.payload(part,{[1]=r},8,"Europe/Berlin"))
            equal(p.percent_at_start,0);equal(p.percent_at_end,0)
            active=active+part.finish-part.start-p.paused_seconds
        end
        equal(active,20)
        local invalid,issues=H.plan({row(2,1000,10,-1),row(3,1100,10,0,"a",0)},{},30)
        equal(#invalid.parts,0);assert(issues.row2 and issues.row3)
    end)
    test("excluded books neither create overlap holds nor merge surrounding reading",function()
        local rows={row(1,1000,10),row(2,1005,20,1,"b"),row(3,1030,10,2)}
        local m,errors=H.plan(rows,{},30,nil,{b=true})
        equal(next(errors),nil);equal(#m.parts,2);equal(#m.rows,2)
    end)
end
