return function(test, equal)
    local handler, tls_config
    local names = { "readwise.io" }
    local socketutil = { block_timeout = 60, total_timeout = -1 }
    function socketutil:set_timeout(block, total)
        self.block_timeout, self.total_timeout = block, total
    end
    local modules = { "ssl.https", "socket.http", "socketutil", "ltn12" }
    local saved = {}
    for _, name in ipairs(modules) do saved[name] = package.loaded[name] end
    package.loaded["ssl.https"] = {
        tcp = function(config)
            tls_config = config
            return function()
                return {
                    connect = function() return 1 end,
                    close = function() end,
                    getpeercertificate = function()
                        return { extensions = function() return { ["2.5.29.17"] = { dNSName = names } } end }
                    end,
                }
            end
        end,
    }
    package.loaded["socket.http"] = { request = function(request) return handler(request) end }
    package.loaded.socketutil = socketutil
    package.loaded.ltn12 = { source = { string = function(body) return function() return body end end } }
    local HTTP = require("readwisebooks_http")
    test("HTTPS pins endpoint, verifies TLS, forbids redirects, and restores timeouts", function()
        handler = function(request)
            equal(request.url, "https://readwise.io/books/api/v1/books?limit=1")
            equal(request.method, "GET")
            equal(request.redirect, false)
            equal(type(request.create), "function")
            local connection = request.create()
            assert(connection:connect("readwise.io", 443))
            equal(tls_config.verify, "peer")
            equal(tls_config.cafile, "data/ca-bundle.crt")
            equal(request.headers.Authorization, "Token fixture-token")
            equal(request.headers.Accept, "application/json")
            equal(request.headers["Mcp-Session-Id"], nil)
            equal(request.headers["MCP-Protocol-Version"], nil)
            equal(request.source, nil)
            equal(socketutil.block_timeout, 5)
            equal(socketutil.total_timeout, 15)
            assert(request.sink('{"results":[],"next":null}'))
            return 1, 200, { ["content-type"] = "application/json" }
        end
        equal(HTTP.probe("fixture-token"), true)
        equal(socketutil.block_timeout, 60)
        equal(socketutil.total_timeout, -1)
    end)
    test("maintenance deletion is restricted to sessions and sends no request body",function()
        handler=function(request)
            equal(request.method,"DELETE");equal(request.url,"https://readwise.io/books/api/v1/sessions?ids=1,2")
            equal(request.source,nil)
            assert(request.sink('{"results":[{"id":1,"status":"deleted"},{"id":2,"status":"deleted"}]}'))
            return 1,200,{["content-type"]="application/json"}
        end
        assert(HTTP.request("fixture-token","DELETE","/sessions?ids=1,2"))
        local result=HTTP.request("fixture-token","DELETE","/books?ids=1")
        equal(result,nil)
    end)
    test("TLS rejects mismatched, nested-wildcard, and missing SANs before headers", function()
        for _, dns_names in ipairs({ { "attacker.example" }, { "*.io" }, { "*.*.io" }, {} }) do
            names = dns_names
            local checked = false
            handler = function(request)
                local connection = request.create()
                local ok = connection:connect("readwise.io", 443)
                equal(ok, nil)
                checked = true
                return nil, "hostname mismatch"
            end
            local status = HTTP.probe("fixture-token")
            equal(status, nil)
            assert(checked, "hostname validation must run")
        end
    end)
    test("TLS accepts exact SANs case insensitively", function()
        for _, dns_names in ipairs({ { "readwise.io" }, { "READWISE.IO" } }) do
            names = dns_names
            handler = function(request)
                assert(request.create():connect("readwise.io", 443))
                request.sink('{"results":[],"next":null}')
                return 1, 200, { ["content-type"] = "application/json" }
            end
            equal(HTTP.probe("fixture-token"), true)
        end
    end)
    test("a populated library succeeds without following pagination", function()
        local count = 0
        handler = function(request)
            count = count + 1
            request.sink('{"results":[{"id":1,"title":"Fixture"}],"next":"https://readwise.io/books/api/v1/books?cursor=next"}')
            return 1, 200, { ["content-type"] = "application/json; charset=utf-8" }
        end
        equal(HTTP.probe("fixture-token"), true)
        equal(count, 1)
    end)
    test("HTML login pages cannot masquerade as a successful connection", function()
        handler = function(request)
            request.sink("<html>fixture-token</html>")
            return 1, 200, { ["content-type"] = "text/html" }
        end
        local ok, err = HTTP.probe("fixture-token")
        equal(ok, nil)
        assert(not err:find("fixture-token"))
    end)
    test("network exceptions are sanitized and restore timeouts", function()
        handler = function() error("fixture-token") end
        local status, err = HTTP.probe("fixture-token")
        equal(status, nil)
        assert(not err:find("fixture-token"))
        equal(socketutil.block_timeout, 60)
        equal(socketutil.total_timeout, -1)
    end)
    test("responses exceeding the memory limit are rejected", function()
        handler = function(request)
            local ok = request.sink(string.rep("x", 2 * 1024 * 1024 + 1))
            equal(ok, nil)
            return nil, "sink error"
        end
        local status, err = HTTP.probe("fixture-token")
        equal(status, nil)
        assert(err:find("limit"))
    end)
    test("partial response on socket failure is rejected", function()
        handler = function(request)
            request.sink("{\"result\":")
            return nil, "timeout"
        end
        local status = HTTP.probe("fixture-token")
        equal(status, nil)
    end)
    test("HTTP proxy never receives the token", function()
        package.loaded["socket.http"].PROXY = "http://proxy.invalid"
        handler = function() error("must not send") end
        local status, err = HTTP.probe("fixture-token")
        equal(status, nil)
        assert(err:find("proxy"))
        package.loaded["socket.http"].PROXY = nil
    end)
    for _, status in ipairs({ 401, 403, 429, 500, 302 }) do
        test("HTTP " .. status .. " is sanitized and never retried", function()
            local count = 0
            handler = function(request)
                count = count + 1
                request.sink("fixture-token")
                return 1, status, {}
            end
            local ok, err = HTTP.probe("fixture-token")
            equal(ok, nil)
            equal(count, 1)
            assert(err:find(tostring(status)))
            assert(not err:find("fixture-token"))
        end)
    end
    for _, body in ipairs({ "{", "[]", '{"results":{}}', '{"results":[],"next":12}', '{"results":[]}', '{"error":"fixture-token"}' }) do
        test("invalid REST response is rejected", function()
            handler = function(request)
                request.sink(body)
                return 1, 200, { ["content-type"] = "application/json" }
            end
            local ok, err = HTTP.probe("fixture-token")
            equal(ok, nil)
            assert(not err:find("fixture-token"))
        end)
    end
    test("invalid credentials never leave the plugin", function()
        local sent = false
        handler = function() sent = true end
        for _, token in ipairs({ "", "a b", "a\r\nb" }) do equal(HTTP.probe(token), nil) end
        equal(sent, false)
    end)
    test("REST writes use JSON bodies and preserve per-item results", function()
        handler = function(request)
            equal(request.method, "POST")
            equal(request.url, "https://readwise.io/books/api/v1/sessions")
            local body = request.source()
            assert(body:find('"publish_to_feed":false', 1, true))
            request.sink('{"results":[{"status":"created","session_id":9}]}')
            return 1, 200, { ["content-type"] = "application/json" }
        end
        local value = assert(HTTP.request("fixture-token", "POST", "/sessions", { items = { { publish_to_feed = false } } }))
        equal(value.results[1].session_id, 9)
    end)
    test("pagination URLs cannot send tokens to another origin", function()
        local sent = false
        handler = function() sent = true end
        equal(HTTP.request("fixture-token", "GET", "https://attacker.example/books"), nil)
        equal(sent, false)
    end)
    for _, name in ipairs(modules) do package.loaded[name] = saved[name] end
end
