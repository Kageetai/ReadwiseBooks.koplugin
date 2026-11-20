local JSON = require("json")
local https = require("ssl.https")
local http = require("socket.http")
local socketutil = require("socketutil")
local ltn12 = require("ltn12")

local HTTP = {}
local HOST = "readwise.io"

local function verifiedConnection()
    local connection = https.tcp{
        verify = "peer",
        cafile = "data/ca-bundle.crt",
    }()
    local connect = connection.connect
    function connection:connect(host, port)
        if host ~= HOST then return nil, "Unexpected TLS host" end
        local ok, err = connect(self, host, port)
        if not ok then return nil, err end
        -- Stable KOReader's LuaSec checks trust but does not check the hostname.
        local certificate = self:getpeercertificate()
        local san = certificate and (certificate:extensions() or {})["2.5.29.17"]
        for _, name in ipairs(san and san.dNSName or {}) do
            name = name:lower()
            if name == HOST then return 1 end
        end
        self:close()
        return nil, "TLS certificate hostname mismatch"
    end
    return connection
end

function HTTP.request(token, method, path, payload)
    if type(token) ~= "string" or token == "" or token:find("[%s%c]") then
        return nil, "Enter a valid Readwise access token first."
    end
    if http.PROXY then return nil, "HTTPS proxy is unsupported. Disable KOReader's HTTP proxy for this test." end
    local base = "https://readwise.io/books/api/v1"
    if path:sub(1, #base + 1) == base .. "/" then path = path:sub(#base + 1) end
    if not path:match("^/books[?]?") and not path:match("^/sessions[?]?") then
        return nil, "Invalid Readwise API path."
    end
    local route = path:match("^([^?]+)")
    if (route ~= "/books" and route ~= "/sessions") or path:find("[%s%c#]")
        or (method ~= "GET" and method ~= "POST" and method ~= "PATCH" and not (method=="DELETE" and route=="/sessions")) then
        return nil, "Invalid Readwise API request."
    end
    local headers = {
        Authorization = "Token " .. token,
        Accept = "application/json",
    }
    local body
    if payload then
        body = JSON.encode(payload)
        headers["Content-Type"] = "application/json"
        headers["Content-Length"] = tostring(#body)
    end
    local chunks, size, limit_error = {}, 0, nil
    local started = os.time()
    local function sink(chunk)
        if os.time() - started >= 15 then
            limit_error = "Readwise response exceeded the time limit. Retry on a stable connection."
        elseif chunk then
            size = size + #chunk
            if size > 2 * 1024 * 1024 then limit_error = "Readwise response exceeded the 2 MiB limit." end
        end
        if limit_error then return nil, limit_error end
        if chunk then chunks[#chunks + 1] = chunk end
        return 1
    end
    local previous_block, previous_total = socketutil.block_timeout, socketutil.total_timeout
    socketutil:set_timeout(5, 15)
    local ok, success, status, response_headers = pcall(http.request, {
        url = base .. path,
        method = method,
        headers = headers,
        source = body and ltn12.source.string(body),
        sink = sink,
        redirect = false,
        create = verifiedConnection,
    })
    socketutil:set_timeout(previous_block, previous_total)
    if limit_error then return nil, limit_error end
    if not ok or not success or not tonumber(status) then
        return nil, "Network or TLS request failed or timed out. Check Wi-Fi, device time, and KOReader certificates."
    end
    status = tonumber(status)
    if status == 401 or status == 403 then
        return nil, "Authentication failed (HTTP " .. status .. "). Check your access token and Readwise Books access.", status
    elseif status == 429 then
        return nil, "Readwise rate limit (HTTP 429). Wait before retrying.", status, tonumber(response_headers and response_headers["retry-after"])
    elseif status ~= 200 then
        return nil, "Readwise returned HTTP " .. status .. ". Redirects are not followed.", status
    end
    local content_type = response_headers and response_headers["content-type"] or ""
    if not content_type:find("application/json", 1, true) then return nil, "Readwise returned a non-JSON response." end
    local decoded, value = pcall(JSON.decode, table.concat(chunks))
    if not decoded or type(value) ~= "table" or not JSON.util.IsArray(value.results)
        or (method == "GET" and value.next ~= JSON.util.null and type(value.next) ~= "string") then
        return nil, "Readwise returned an invalid Books response."
    end
    return value
end

function HTTP.probe(token)
    local value, err = HTTP.request(token, "GET", "/books?limit=1")
    if not value then return nil, err end
    return true
end

return HTTP
