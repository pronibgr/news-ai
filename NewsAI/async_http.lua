-- Настоящие асинхронные HTTP-запросы в фоновом потоке без фризов игры (effil)
local has_effil, effil = pcall(require, 'effil')
local has_dkjson, dkjson = pcall(require, 'dkjson')

local M = {
    _proxy_enabled = false,
    _proxy_addr = ""
}

function M.set_proxy(enabled, addr)
    M._proxy_enabled = enabled and true or false
    M._proxy_addr = type(addr) == "string" and addr or ""
end

function M.tick()
    if M._proxy_enabled then
        local ok_ph, ph = pcall(require, 'NewsAI.proxy_http')
        if ok_ph and ph and ph.tick then
            ph.tick()
        end
    end
end

local function decode_json_safe(raw)
    if not raw or raw == "" then return nil end
    if has_dkjson and dkjson and dkjson.decode then
        local ok, res = pcall(dkjson.decode, raw)
        if ok then return res end
    end
    return nil
end

local function sync_http_fallback(method, url, body, proxy_addr)
    if proxy_addr and proxy_addr ~= "" then
        local ok_ph, ph = pcall(require, 'NewsAI.proxy_http')
        if ok_ph and ph and ph.request then
            return ph.request(method, url, body, proxy_addr)
        end
        return false, 0, "proxy_module_unavailable"
    end

    local ok_req, requests = pcall(require, 'requests')
    if ok_req and requests and requests.request then
        local ok, resp = pcall(requests.request, method, url, {
            headers = body and { ["Content-Type"] = "application/json" } or nil,
            data = body
        })
        if ok and resp then
            return true, resp.status_code or 0, resp.text or ""
        end
    end

    local ok_https, https = pcall(require, 'ssl.https')
    local ok_ltn12, ltn12 = pcall(require, 'ltn12')
    if ok_https and https and ok_ltn12 and ltn12 then
        local response_body = {}
        local req_tbl = {
            url = url,
            method = method,
            sink = ltn12.sink.table(response_body)
        }
        if body then
            req_tbl.headers = {
                ["Content-Type"] = "application/json",
                ["Content-Length"] = tostring(#body)
            }
            req_tbl.source = ltn12.source.string(body)
        end
        local ok, res, code = pcall(https.request, req_tbl)
        if ok then
            return true, tonumber(code) or (res == 1 and 200 or 0), table.concat(response_body)
        end
    end

    return false, 0, "no_http_backend"
end

function M.request(method, url, json_body, on_complete)
    if M._proxy_enabled then
        local p_addr = (M._proxy_addr or ""):match("^%s*(.-)%s*$")
        if p_addr == "" then
            if on_complete then on_complete(false, 0, nil, "proxy_addr_empty") end
            return
        end
        local ok_ph, ph = pcall(require, 'NewsAI.proxy_http')
        if ok_ph and ph and ph.request_async then
            ph.request_async(method, url, json_body, p_addr, on_complete)
        else
            if on_complete then on_complete(false, 0, nil, "proxy_module_unavailable") end
        end
        return
    end

    if has_effil and effil and effil.thread then
        local runner = effil.thread(function(m, u, b)
            local ok_https, https = pcall(require, 'ssl.https')
            local ok_ltn12, ltn12 = pcall(require, 'ltn12')
            if ok_https and https and ok_ltn12 and ltn12 then
                local response_body = {}
                local req_tbl = {
                    url = u,
                    method = m,
                    sink = ltn12.sink.table(response_body)
                }
                if b then
                    req_tbl.headers = {
                        ["Content-Type"] = "application/json",
                        ["Content-Length"] = tostring(#b)
                    }
                    req_tbl.source = ltn12.source.string(b)
                end
                local ok, res, code = pcall(https.request, req_tbl)
                if ok then
                    return true, tonumber(code) or (res == 1 and 200 or 0), table.concat(response_body)
                end
            end

            local ok_req, requests = pcall(require, 'requests')
            if ok_req and requests and requests.request then
                local ok, resp = pcall(requests.request, m, u, {
                    headers = b and { ["Content-Type"] = "application/json" } or nil,
                    data = b
                })
                if ok and resp then
                    return true, tonumber(resp.status_code) or 0, tostring(resp.text or "")
                end
            end

            return false, 0, "effil_http_failed"
        end)
        runner.path = package.path
        runner.cpath = package.cpath
        local thr = runner(method, url, json_body)

        lua_thread.create(function()
            local deadline = os.clock() + 25.0
            while true do
                local st, err = thr:status()
                if err then
                    if on_complete then on_complete(false, 0, nil, tostring(err)) end
                    return
                end
                if st == "completed" then
                    local ok, code, raw = thr:get()
                    local parsed = decode_json_safe(raw)
                    if on_complete then on_complete(ok, code or 0, parsed, raw) end
                    return
                elseif st == "failed" or st == "canceled" then
                    local gerr = ""
                    pcall(function() gerr = tostring(thr:getError()) end)
                    if on_complete then on_complete(false, 0, nil, gerr) end
                    return
                end
                if os.clock() > deadline then
                    if on_complete then on_complete(false, 408, nil, "timeout") end
                    return
                end
                wait(0)
            end
        end)
        return
    end

    -- Fallback если effil недоступен
    lua_thread.create(function()
        local ok, code, raw = sync_http_fallback(method, url, json_body)
        local parsed = decode_json_safe(raw)
        if on_complete then on_complete(ok, code, parsed, raw) end
    end)
end

return M
