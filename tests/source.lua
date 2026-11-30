return function(test, equal)
    local Source = require("readwisebooks_source")
    local queries, closed, title, digest = {}, 0, "Title", "digest"
    local function open(path, mode)
        equal(path, "fixture.sqlite3")
        equal(mode, "ro")
        return {
            prepare = function(_, sql)
                queries[#queries+1] = sql
                local i = 0
                return { step = function()
                    i = i + 1
                    if i == 1 then return { 1, 2, 1, 1000, 20, 100, title, "Author", digest } end
                end }
            end,
            close = function() closed = closed + 1 end,
        }
    end
    test("statistics source uses raw rows and read-only connections", function()
        local source = Source.new("fixture.sqlite3", open, function(s) return s end)
        local rows = assert(source:scan())
        equal(rows[1].duration,20)
        equal(rows[1].book, require("readwisebooks_history").bookkey(rows[1]))
        assert(queries[1]:find("page_stat_data",1,true))
        equal(closed,1)
        local restored = assert(source:load({{id=1,key=rows[1].key}}))
        equal(restored[1].page,1)
        equal(closed,2)
    end)
    test("metadata corrections preserve source identity and pending row fingerprints",function()
        local source=Source.new("fixture.sqlite3",open,function(s) return s end)
        local before=assert(source:scan())[1]
        title="Corrected title"
        local after=assert(source:scan())[1]
        equal(after.book,before.book)
        equal(after.key,before.key)
        equal(after.source_key,before.source_key)
        assert(source:load({{id=1,key=before.key}}))
    end)
    test("0.2.0 acknowledgments, mappings, and manifests keep their existing identities",function()
        local JSON,H=require("json"),require("readwisebooks_history")
        local legacy=JSON.encode({"digest","Old title","Author"})
        local fingerprint=JSON.encode({legacy,1,1000,20,100})
        local state={meta={[legacy]={md5="digest",title="Old title",authors="Author"}},
            maps={[legacy]=42},acks={[fingerprint]=true},readthroughs={[legacy]={{start=1000}}}}
        local source=Source.new("fixture.sqlite3",open,function(s) return s end,H.bookKeys(state))
        local corrected=assert(source:scan())[1]
        equal(corrected.book,legacy)
        equal(state.maps[corrected.book],42)
        assert(state.acks[corrected.key])
        equal(state.readthroughs[corrected.book][1].start,1000)
        assert(source:load({{id=1,key=fingerprint}}))
    end)
    test("legacy history without a document digest is held rather than reidentified",function()
        local JSON,H=require("json"),require("readwisebooks_history")
        local legacy=JSON.encode({"","Old title","Author"})
        local state={meta={[legacy]={title="Old title",authors="Author"}}}
        digest=nil
        local source=Source.new("fixture.sqlite3",open,function(s) return s end,H.bookKeys(state))
        local row=assert(source:scan())[1]
        assert(row.identity_error,"legacy acknowledgments must not silently become eligible again")
        digest="digest"
    end)
end
