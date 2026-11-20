local JSON = require("json")
local H = {}

function H.inRange(start,since)
    return not since or since<=0 or (type(start)=="number" and start>=since)
end

function H.bookKeys(state)
    local keys=state.book_keys or {}
    for key,meta in pairs(state.meta or {}) do
        local digest=meta.md5
        if key:sub(1,1)=="[" then
            local ok,old=pcall(JSON.decode,key)
            if ok and type(old)=="table" then
                digest=digest or old[1]
                if old[1]=="" then keys.legacy_without_digest=true end
            end
        end
        if type(digest)=="string" and digest~="" then
            if keys[digest]~=nil and keys[digest]~=key then keys[digest]=false
            else keys[digest]=key end
        end
    end
    state.book_keys=keys
    return keys
end

function H.bookkey(row,keys)
    if type(row.md5)=="string" and row.md5~="" then
        if keys and keys[row.md5]==false then return "conflict:"..row.md5,"Conflicting saved book identities need review." end
        return (keys and keys[row.md5]) or "md5:"..row.md5
    end
    return "statistics:"..tostring(row.id_book),keys and keys.legacy_without_digest and "Legacy history without a document digest needs identity review." or nil
end

function H.fingerprint(row, hash)
    return hash(JSON.encode({ row.book, row.page, row.start_time, row.duration, row.total_pages }))
end

local function valid(row)
    for _, k in ipairs{ "rowid", "start_time", "duration", "page", "total_pages" } do
        local n = row[k]
        if type(n) ~= "number" or n ~= n or n % 1 ~= 0 then return false end
    end
    return row.duration > 0 and row.start_time > 0 and row.total_pages > 0
        and row.page >= 0 and row.page <= row.total_pages
end

local function position(row,time)
    -- Page zero has no numbered position; retain time without claiming progress.
    if row.page==0 then return 0 end
    return (row.page-1+(time-row.start_time)/row.duration)/row.total_pages
end

function H.covered(rows,excluded,since)
    excluded=excluded or {}
    local covered={}
    for _,row in ipairs(rows) do
        if valid(row) and not excluded[row.book] and H.inRange(row.start_time,since) then
            for _,other in ipairs(rows) do
                if valid(other) and not excluded[other.book] and H.inRange(other.start_time,since)
                    and other.book==row.book and other.page==row.page and other.total_pages==row.total_pages
                    and other.duration>row.duration and other.start_time<=row.start_time
                    and other.start_time+other.duration>=row.start_time+row.duration then
                    if not covered[row.key] or other.duration>covered[row.key].duration then covered[row.key]=other end
                end
            end
        end
    end
    return covered
end

function H.plan(rows, acknowledged, gap, boundaries, excluded, since)
    excluded=excluded or {}
    local unique,seen={},{}
    for _,row in ipairs(rows) do
        local index=seen[row.key]
        if not index then unique[#unique+1]=row;seen[row.key]=#unique
        elseif unique[index].context and not row.context then unique[index]=row end
    end
    rows=unique
    local covered=H.covered(rows,excluded,since)
    local manifest, errors, overlaps = { rows = {}, parts = {} }, {}, {}
    local frontier
    for _, row in ipairs(rows) do
        if covered[row.key] or excluded[row.book] or not H.inRange(row.start_time,since) then
            -- Excluded activity still separates sessions, but is not an overlap candidate.
        elseif not valid(row) then
            errors[row.key] = "Invalid native timestamp, duration, or layout denominator."
        else
            if frontier and row.start_time < frontier.start_time + frontier.duration then
                overlaps[row.key], overlaps[frontier.key] = true, true
            end
            if not frontier or row.start_time + row.duration > frontier.start_time + frontier.duration then frontier = row end
        end
    end
    local last
    for _, row in ipairs(rows) do
        if overlaps[row.key] then errors[row.key] = "Overlapping source spans need review." end
        if not covered[row.key] and not excluded[row.book] and H.inRange(row.start_time,since) and not row.context and not acknowledged[row.key] and not errors[row.key] then
            manifest.rows[#manifest.rows + 1] = { id = row.rowid, key = row.key, source_key=row.source_key }
            local from, finish = row.start_time, row.start_time + row.duration
            while from < finish do
                local day = os.date("*t", from)
                day.day, day.hour, day.min, day.sec, day.isdst = day.day + 1, 0, 0, 0, nil
                local to = math.min(finish, os.time(day), from + 86400)
                local boundary=false
                for _,cut in ipairs(boundaries and boundaries[row.book] or {}) do
                    if cut>from then to=math.min(to,cut) end
                    if last and cut>last.start and cut<=from then boundary=true end
                end
                local merge = last and last.book == row.book and last.total == row.total_pages
                    and from >= last.finish and from - last.finish <= gap
                    and os.date("%Y-%m-%d", last.start) == os.date("%Y-%m-%d", from)
                    and to - last.start <= 86400
                    and position(row,from) >= (last.position or 0)
                    and not boundary
                if not merge then
                    last = { book = row.book, start = from, finish = to, total = row.total_pages, refs = {} }
                    manifest.parts[#manifest.parts + 1] = last
                end
                last.refs[#last.refs + 1] = { id = row.rowid, from = from, to = to }
                last.finish = to
                last.position = position(row,to)
                from = to
            end
        else
            last = nil
        end
    end
    return manifest, errors
end

function H.payload(part, rows, book_id, timezone, device)
    local active, p0, p1 = 0
    for _, ref in ipairs(part.refs) do
        local row = rows[ref.id]
        if not row or not valid(row) then return nil, "Selected source data is missing or changed." end
        local first = position(row,ref.from)
        local final = position(row,ref.to)
        if ref.from < row.start_time or ref.to > row.start_time + row.duration or ref.to <= ref.from
            or (p1 and first < p1) then return nil, "Invalid or decreasing native fractions." end
        p0, p1, active = p0 or first, final, active + ref.to - ref.from
    end
    if not p0 or p0 < 0 or p1 > 1 or part.finish - part.start < active then return nil, "Invalid reconstructed span." end
    return {
        book_id = book_id, started_at = os.date("!%Y-%m-%dT%H:%M:%SZ", part.start),
        ended_at = os.date("!%Y-%m-%dT%H:%M:%SZ", part.finish), paused_seconds = part.finish - part.start - active,
        format = "ebook", percent_at_start = p0, percent_at_end = p1,
        timezone = timezone, device = device, publish_to_feed = false,
    }
end

return H
