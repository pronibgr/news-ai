-- Неблокирующий HTTP/HTTPS клиент БЕЗ effil (устраняет краши lua51.dll 0xC0000005)
-- На Windows использует curl.exe (CreateProcessA), на Wine / fallback — однопоточный неблокирующий LuaSocket + LuaSec в M.tick()
local has_dkjson, dkjson = pcall(require, 'dkjson')
local has_socket, socket = pcall(require, 'socket')
local has_url, url_mod = pcall(require, 'socket.url')
local has_ssl, ssl = pcall(require, 'ssl')

local M = {
    _proxy_enabled = false,
    _proxy_addr = "",
    _used_curl = false
}

local nb_jobs = {}
local dns_cache = {}

local function is_connect_in_progress(err)
    if not err then return false end
    if err == "timeout" then return true end
    local low = tostring(err):lower()
    return low:find("progress", 1, true) ~= nil
end

local function is_already_connected(err)
    if not err then return false end
    local low = tostring(err):lower()
    return low:find("already connected", 1, true) ~= nil
end

local function resolve_ipv4(host)
    if host:match("^%d+%.%d+%.%d+%.%d+$") then
        return host
    end
    local now = os.clock()
    local cached = dns_cache[host]
    if cached and now < cached.exp then
        return cached.ip
    end
    local ip, err = socket.dns.toip(host)
    if ip and ip ~= "" then
        dns_cache[host] = { ip = ip, exp = now + 300.0 }
        return ip
    end
    return nil, err or "dns_resolve_failed"
end

function M.set_proxy(enabled, addr)
    M._proxy_enabled = enabled and true or false
    M._proxy_addr = type(addr) == "string" and addr or ""
end

local function decode_json_safe(raw)
    if not raw or raw == "" then return nil end
    if has_dkjson and dkjson and dkjson.decode then
        local ok, res = pcall(dkjson.decode, raw)
        if ok then return res end
    end
    return nil
end

local function decode_chunked_body(raw)
    if not raw or raw == "" then return "", false end
    local pos = 1
    local len = #raw
    local out = {}
    while true do
        local crlf = raw:find("\r\n", pos, true)
        if not crlf then
            return table.concat(out), false
        end
        local size_hex = raw:sub(pos, crlf - 1):match("^%s*(%x+)")
        if not size_hex then
            return table.concat(out), false
        end
        local chunk_len = tonumber(size_hex, 16) or 0
        pos = crlf + 2
        if chunk_len == 0 then
            local tail = raw:sub(pos)
            if tail:find("^\r\n") or tail:find("\r\n\r\n") then
                return table.concat(out), true
            end
            return table.concat(out), false
        end
        if (pos + chunk_len + 1) > len then
            return table.concat(out), false
        end
        table.insert(out, raw:sub(pos, pos + chunk_len - 1))
        pos = pos + chunk_len + 2
    end
end

local function parse_http_headers(hdr_raw)
    local code = 0
    local hdrs = {}
    local first = true
    for line in hdr_raw:gmatch("[^\r\n]+") do
        if first then
            first = false
            local c = line:match("^HTTP/[%d%.]+%s+(%d%d%d)")
            if c then code = tonumber(c) or 0 end
        else
            local k, v = line:match("^([^:]+):%s*(.-)%s*$")
            if k then
                hdrs[k:lower()] = v
            end
        end
    end
    return code, hdrs
end

local function build_raw_http_request(method, parsed_url, body, extra_headers)
    local path = (parsed_url.path and parsed_url.path ~= "") and parsed_url.path or "/"
    if parsed_url.query and parsed_url.query ~= "" then
        path = path .. "?" .. parsed_url.query
    end
    local host_hdr = parsed_url.host or ""
    if parsed_url.port and tostring(parsed_url.port) ~= "" then
        local pnum = tonumber(parsed_url.port)
        local def_p = (parsed_url.scheme == "https") and 443 or 80
        if pnum and pnum ~= def_p then
            host_hdr = host_hdr .. ":" .. tostring(pnum)
        end
    end

    local lines = {
        string.format("%s %s HTTP/1.1", method or "GET", path),
        "Host: " .. host_hdr,
        "User-Agent: NewsAI/1.2",
        "Accept: application/json",
        "Accept-Encoding: identity",
        "Connection: close"
    }
    if type(extra_headers) == "table" then
        for k, v in pairs(extra_headers) do
            if type(k) == "string" and v ~= nil then
                local kl = k:lower()
                if kl ~= "host" and kl ~= "content-length" and kl ~= "connection" and kl ~= "accept-encoding" then
                    table.insert(lines, k:gsub("[\r\n]", "") .. ": " .. tostring(v):gsub("[\r\n]", ""))
                end
            end
        end
    end
    if body then
        table.insert(lines, "Content-Type: application/json")
        table.insert(lines, "Content-Length: " .. tostring(#body))
    end
    table.insert(lines, "")
    table.insert(lines, body or "")
    return table.concat(lines, "\r\n")
end

local function finish_nb_job(job, ok, code, raw_body, err_msg)
    if job.sock then
        pcall(function() job.sock:close() end)
        job.sock = nil
    end
    if job.on_complete then
        if ok then
            local parsed = decode_json_safe(raw_body)
            pcall(job.on_complete, true, code or 0, parsed, raw_body)
        else
            pcall(job.on_complete, false, code or 0, nil, err_msg or "http_error")
        end
    end
end

local function try_complete_nb_recv(job, closed)
    local buf = table.concat(job.chunks)
    if not job.hdr_parsed then
        local sep_s, sep_e = buf:find("\r\n\r\n", 1, true)
        if sep_s then
            job.hdr_parsed = true
            local hdr_str = buf:sub(1, sep_s - 1)
            job.http_code, job.resp_headers = parse_http_headers(hdr_str)
            job.body_raw = buf:sub(sep_e + 1)
            job.chunks = { job.body_raw }
        elseif closed then
            return true, false, 0, nil, "empty_http_response"
        else
            return false
        end
    else
        job.body_raw = buf
        job.chunks = { job.body_raw }
    end

    local hdrs = job.resp_headers or {}
    local te = (hdrs["transfer-encoding"] or ""):lower()
    local cl = tonumber(hdrs["content-length"] or "")

    if te:find("chunked", 1, true) then
        local decoded, complete = decode_chunked_body(job.body_raw)
        if complete or closed then
            return true, true, job.http_code, decoded, nil
        end
    elseif cl then
        if #job.body_raw >= cl or closed then
            return true, true, job.http_code, job.body_raw:sub(1, cl), nil
        end
    elseif closed then
        return true, true, job.http_code, job.body_raw, nil
    end
    return false
end

local function step_nb_jobs()
    if #nb_jobs == 0 then return end
    local now = os.clock()
    local i = 1
    while i <= #nb_jobs do
        local job = nb_jobs[i]
        local remove_now = false

        if now > job.deadline then
            table.remove(nb_jobs, i)
            finish_nb_job(job, false, 408, nil, "timeout")
            remove_now = true
        elseif job.stage == "connect" then
            local _, writable = socket.select(nil, { job.sock }, 0)
            if writable and writable[1] then
                local peer = job.sock:getpeername()
                if peer then
                    job.stage = job.is_https and "ssl_init" or "send"
                else
                    local cok, cerr = job.sock:connect(job.ip, job.port)
                    if cok == 1 or is_already_connected(cerr) then
                        job.stage = job.is_https and "ssl_init" or "send"
                    elseif cerr and not is_connect_in_progress(cerr) then
                        table.remove(nb_jobs, i)
                        finish_nb_job(job, false, 0, nil, tostring(cerr))
                        remove_now = true
                    end
                end
            end
        elseif job.stage == "ssl_init" then
            if not has_ssl or not ssl then
                table.remove(nb_jobs, i)
                finish_nb_job(job, false, 0, nil, "ssl_module_unavailable")
                remove_now = true
            else
                local ss, werr = ssl.wrap(job.sock, {
                    mode = "client",
                    protocol = "any",
                    options = { "all", "no_sslv2", "no_sslv3" },
                    verify = "none"
                })
                if not ss then
                    table.remove(nb_jobs, i)
                    finish_nb_job(job, false, 0, nil, tostring(werr or "ssl_wrap_failed"))
                    remove_now = true
                else
                    pcall(function() ss:sni(job.host) end)
                    ss:settimeout(0)
                    job.sock = ss
                    job.stage = "handshake"
                end
            end
        elseif job.stage == "handshake" then
            for _ = 1, 4 do
                local hok, herr = job.sock:dohandshake()
                if hok then
                    job.stage = "send"
                    break
                elseif herr ~= "wantread" and herr ~= "wantwrite" and herr ~= "timeout" then
                    table.remove(nb_jobs, i)
                    finish_nb_job(job, false, 0, nil, "ssl_handshake: " .. tostring(herr))
                    remove_now = true
                    break
                end
            end
        elseif job.stage == "send" then
            local sent, serr, last = job.sock:send(job.req_raw, job.sent_idx)
            if sent then
                job.sent_idx = sent + 1
                if job.sent_idx > #job.req_raw then
                    job.stage = "recv"
                end
            elseif last and last >= job.sent_idx then
                job.sent_idx = last + 1
            elseif serr and serr ~= "timeout" and serr ~= "wantread" and serr ~= "wantwrite" then
                table.remove(nb_jobs, i)
                finish_nb_job(job, false, 0, nil, "send: " .. tostring(serr))
                remove_now = true
            end
        elseif job.stage == "recv" then
            for _ = 1, 6 do
                local data, rerr, part = job.sock:receive(8192)
                local piece = data or part
                if piece and #piece > 0 then
                    table.insert(job.chunks, piece)
                end
                local closed = (rerr == "closed")
                local done, ok, code, body, perr = try_complete_nb_recv(job, closed)
                if done then
                    table.remove(nb_jobs, i)
                    finish_nb_job(job, ok, code, body, perr)
                    remove_now = true
                    break
                elseif rerr and rerr ~= "timeout" and rerr ~= "wantread" and rerr ~= "wantwrite" then
                    table.remove(nb_jobs, i)
                    finish_nb_job(job, false, 0, nil, "recv: " .. tostring(rerr))
                    remove_now = true
                    break
                elseif not piece or #piece == 0 then
                    break
                end
            end
        end

        if not remove_now then
            i = i + 1
        end
    end
end

function M.tick()
    if M._used_curl or M._proxy_enabled then
        local ok_ph, ph = pcall(require, 'NewsAI.proxy_http')
        if ok_ph and ph and ph.tick then
            ph.tick()
        end
    end
    step_nb_jobs()
end

function M.request(method, url, json_body, on_complete, extra_headers)
    if M._proxy_enabled then
        local p_addr = (M._proxy_addr or ""):match("^%s*(.-)%s*$")
        if p_addr == "" then
            if on_complete then pcall(on_complete, false, 0, nil, "proxy_addr_empty") end
            return
        end
        local ok_ph, ph = pcall(require, 'NewsAI.proxy_http')
        if ok_ph and ph and ph.request_async then
            M._used_curl = true
            ph.request_async(method, url, json_body, p_addr, on_complete, extra_headers)
        else
            if on_complete then pcall(on_complete, false, 0, nil, "proxy_module_unavailable") end
        end
        return
    end

    -- На Windows 10/11 используем системный curl.exe — 0 вызовов в lua51.dll / ssl.dll
    local has_win_curl = (type(doesFileExist) == "function") and doesFileExist("C:\\Windows\\System32\\curl.exe")
    if has_win_curl then
        local ok_ph, ph = pcall(require, 'NewsAI.proxy_http')
        if ok_ph and ph and ph.request_async then
            M._used_curl = true
            ph.request_async(method, url, json_body, nil, on_complete, extra_headers)
            return
        end
    end

    -- Однопоточный неблокирующий LuaSocket + LuaSec (без effil!) для Wine / сред без curl.exe
    if not (has_socket and socket and has_url and url_mod) then
        if on_complete then pcall(on_complete, false, 0, nil, "socket_unavailable") end
        return
    end

    local parsed = url_mod.parse(url)
    if not parsed or not parsed.host or parsed.host == "" then
        if on_complete then pcall(on_complete, false, 0, nil, "invalid_url") end
        return
    end

    local scheme = (parsed.scheme or "https"):lower()
    local is_https = (scheme == "https")
    local port = tonumber(parsed.port) or (is_https and 443 or 80)

    local ip, dns_err = resolve_ipv4(parsed.host)
    if not ip then
        if on_complete then pcall(on_complete, false, 0, nil, "dns: " .. tostring(dns_err)) end
        return
    end

    local sock, serr = socket.tcp()
    if not sock then
        if on_complete then pcall(on_complete, false, 0, nil, tostring(serr or "tcp_create_failed")) end
        return
    end
    sock:settimeout(0)
    local cok, cerr = sock:connect(ip, port)
    local connected_now = (cok == 1) or is_already_connected(cerr)
    if not connected_now and not is_connect_in_progress(cerr) then
        pcall(function() sock:close() end)
        if on_complete then pcall(on_complete, false, 0, nil, "connect: " .. tostring(cerr)) end
        return
    end

    local raw_req = build_raw_http_request(method, parsed, json_body, extra_headers)
    table.insert(nb_jobs, {
        sock = sock,
        host = parsed.host,
        ip = ip,
        port = port,
        is_https = is_https,
        stage = connected_now and (is_https and "ssl_init" or "send") or "connect",
        req_raw = raw_req,
        sent_idx = 1,
        chunks = {},
        hdr_parsed = false,
        http_code = 0,
        resp_headers = {},
        body_raw = "",
        deadline = os.clock() + 25.0,
        on_complete = on_complete
    })
end

return M
