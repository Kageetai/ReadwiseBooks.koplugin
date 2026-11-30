local H = require("readwisebooks_history")
local JSON = require("json")
local Source = {}
Source.__index = Source
local SELECT = [[SELECT p.rowid, p.id_book, p.page, p.start_time, p.duration,
    p.total_pages, b.title, b.authors, b.md5 FROM page_stat_data p JOIN book b ON b.id=p.id_book ]]

function Source.new(path, open, hash, book_keys)
    return setmetatable({ path = path, open = open or require("lua-ljsqlite3/init").open,
        hash = hash or require("ffi/sha2").md5, book_keys=book_keys }, Source)
end

function Source:revision()
    local stmt
    local ok, revision = pcall(function()
        local attrs = assert(require("libs/libkoreader-lfs").attributes(self.path))
        local identity = tostring(assert(attrs.dev)) .. ":" .. tostring(assert(attrs.ino))
        if self.revision_identity ~= identity then
            if self.revision_conn then self.revision_conn:close() end
            self.revision_conn, self.revision_identity = nil, nil
        end
        if not self.revision_conn then
            self.revision_conn = self.open(self.path, "ro")
            self.revision_identity = identity
            self.revision_generation = (self.revision_generation or 0) + 1
        end
        -- SQLite data versions can only be compared on the same connection.
        stmt = self.revision_conn:prepare("PRAGMA data_version")
        local version = assert(tonumber(stmt:step()[1]))
        return table.concat({self.revision_generation, version, attrs.modification or 0, attrs.change or 0, attrs.size or 0}, ":")
    end)
    if stmt then stmt:close() end
    if ok then return revision end
    if self.revision_conn then self.revision_conn:close() end
    self.revision_conn, self.revision_identity = nil, nil
end

function Source:query(sql)
    local conn
    local ok, rows = pcall(function()
        conn = self.open(self.path, "ro")
        local stmt, result = conn:prepare(sql), {}
        while true do
            local r = stmt:step()
            if not r then break end
            local row = { rowid = tonumber(r[1]), id_book = tonumber(r[2]), page = tonumber(r[3]),
                start_time = tonumber(r[4]), duration = tonumber(r[5]), total_pages = tonumber(r[6]),
                title = r[7], authors = r[8], md5 = r[9] }
            row.book,row.identity_error = H.bookkey(row,self.book_keys)
            row.key = H.fingerprint(row, self.hash)
            row.source_key = self.hash(JSON.encode({row.book,row.page,row.start_time}))
            result[#result + 1] = row
        end
        return result
    end)
    if conn then conn:close() end
    if not ok then return nil, "Cannot read native statistics. Enable Reading statistics and check its database." end
    return rows
end

function Source:listBooks()
    -- One native row per book; ignore sync cutoffs and exclusions for this menu.
    return self:query(SELECT .. "GROUP BY b.id")
end

function Source:scan(cursor)
    if not cursor then self.previous,self.frontier=nil,nil end
    local clauses={}
    if self.history_start and self.history_start>0 then
        clauses[#clauses+1]=string.format("p.start_time >= %.0f",self.history_start)
    end
    if cursor then
        clauses[#clauses+1]=string.format("(p.start_time > %.0f OR (p.start_time = %.0f AND (p.duration < %.0f OR (p.duration = %.0f AND p.rowid > %.0f))))",
            cursor.time,cursor.time,cursor.duration,cursor.duration,cursor.id)
    end
    local where=#clauses>0 and ("WHERE "..table.concat(clauses," AND ").." ") or ""
    -- Containers must precede same-start artifacts, even across scan batches.
    local rows, err = self:query(SELECT .. where .. "ORDER BY p.start_time,p.duration DESC,p.rowid LIMIT 101")
    if not rows then return nil, err end
    local done = #rows <= 100
    if not done then rows[101].context = true end
    local last = rows[math.min(#rows,100)]
    local next_cursor = last and { time = last.start_time, duration = last.duration, id = last.rowid }
    if cursor and self.previous then
        self.previous.context = true
        table.insert(rows,1,self.previous)
        if self.frontier and self.frontier.rowid~=self.previous.rowid then
            self.frontier.context=true
            table.insert(rows,1,self.frontier)
        end
    end
    for _,row in ipairs(rows) do
        if not row.context and not (self.excluded and self.excluded[row.book])
            and (not self.frontier or row.start_time+row.duration>self.frontier.start_time+self.frontier.duration) then
            self.frontier=row
        end
    end
    self.previous = last
    return rows, nil, next_cursor, done
end

function Source:load(refs)
    local ids = {}
    for _, ref in ipairs(refs) do
        assert(type(ref.id) == "number" and ref.id % 1 == 0)
        ids[#ids + 1] = string.format("%.0f", ref.id)
    end
    if #ids == 0 then return {} end
    local rows, err = self:query(SELECT .. "WHERE p.rowid IN (" .. table.concat(ids,",") .. ")")
    if not rows then return nil,err end
    local by_id = {}
    for _, row in ipairs(rows) do by_id[row.rowid] = row end
    for _, ref in ipairs(refs) do
        if not by_id[ref.id] or by_id[ref.id].key ~= ref.key then return nil,"Selected native rows were deleted or changed; review pending uploads." end
    end
    return by_id
end

return Source
