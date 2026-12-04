local ffi = require("ffi")
local has_dkjson, dkjson = pcall(require, "dkjson")

pcall(ffi.cdef, [[
    typedef struct {
        uint32_t cb;
        const char* lpReserved;
        const char* lpDesktop;
        const char* lpTitle;
        uint32_t dwX;
        uint32_t dwY;
        uint32_t dwXSize;
        uint32_t dwYSize;
        uint32_t dwXCountChars;
        uint32_t dwYCountChars;
        uint32_t dwFillAttribute;
        uint32_t dwFlags;
        uint16_t wShowWindow;
        uint16_t cbReserved2;
        void* lpReserved2;
        void* hStdInput;
        void* hStdOutput;
        void* hStdError;
    } SMI_STARTUPINFOA;

    typedef struct {
        void* hProcess;
        void* hThread;
        uint32_t dwProcessId;
        uint32_t dwThreadId;
    } SMI_PROCESS_INFORMATION;

    int __stdcall CreateProcessA(
        const char* lpApplicationName,
        char* lpCommandLine,
        void* lpProcessAttributes,
        void* lpThreadAttributes,
        int bInheritHandles,
        uint32_t dwCreationFlags,
        void* lpEnvironment,
        const char* lpCurrentDirectory,
        SMI_STARTUPINFOA* lpStartupInfo,
        SMI_PROCESS_INFORMATION* lpProcessInformation
    );
    int __stdcall GetExitCodeProcess(void* hProcess, uint32_t* lpExitCode);
    int __stdcall TerminateProcess(void* hProcess, uint32_t uExitCode);
    int __stdcall CloseHandle(void* hObject);
]])

local k32 = ffi.load("kernel32")

local M = {}
local req_seq = 0
local CREATE_NO_WINDOW = 0x08000000
local STILL_ACTIVE = 259
local active_jobs = {}

local function cleanup_files(job)
    if job.req_file then pcall(os.remove, job.req_file) end
    pcall(os.remove, job.resp_file)
    pcall(os.remove, job.hdr_file)
    pcall(os.remove, job.err_file)
end

local function decode_json_safe(raw)
    if not raw or raw == "" then return nil end
    if has_dkjson and dkjson and dkjson.decode then
        local ok, res = pcall(dkjson.decode, raw)
        if ok then return res end
    end
    return nil
end

function M.parse_proxy(raw)
    if type(raw) ~= "string" then return nil end
    local s = raw:match("^%s*(.-)%s*$")
    if s == "" then return nil end

    local scheme, rest = s:match("^([%w%+%-]+)://(.+)$")
    local mode = "auto"
    if scheme then
        scheme = scheme:lower()
        if scheme == "socks5" or scheme == "socks" or scheme == "socks5h" then
            mode = "socks5"
        elseif scheme == "http" or scheme == "https" then
            mode = "http"
        else
            return nil, "unsupported_proxy_scheme"
        end
    else
        rest = s
    end

    rest = rest:match("^([^/]+)") or rest
    local user, pass, hostport = rest:match("^([^:]+):([^@]+)@(.+)$")
    if not hostport then
        hostport = rest
    end

    local host, port = hostport:match("^%[([^%]]+)%]:(%d+)$")
    if not host then
        host, port = hostport:match("^([^:]+):(%d+)$")
    end
    port = tonumber(port)
    if not host or host == "" or not port or port < 1 or port > 65535 then
        return nil, "invalid_proxy_format"
    end

    local auth = (user and pass) and (user .. ":" .. pass .. "@") or ""
    return {
        mode = mode,
        host = host,
        port = port,
        socks_url = "socks5h://" .. auth .. host .. ":" .. tostring(port),
        http_url  = "http://" .. auth .. host .. ":" .. tostring(port)
    }
end

local function read_file_all(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local data = f:read("*a")
    f:close()
    return data
end

local function write_file_all(path, content)
    local f = io.open(path, "wb")
    if not f then return false end
    f:write(content)
    f:close()
    return true
end

local function start_curl_process(method, target_url, proxy_url, req_file, resp_file, hdr_file, err_file, timeout_sec, extra_headers, opts)
    opts = opts or {}
    local parts = {
        'curl.exe',
        '-s', '-S',
        '--max-time', tostring(timeout_sec or 15),
        '--connect-timeout', '8',
        '-X', method
    }
    if opts.follow_redirects then
        table.insert(parts, '-L')
    end
    if proxy_url and proxy_url ~= "" then
        table.insert(parts, '--proxy')
        table.insert(parts, '"' .. proxy_url .. '"')
    end
    table.insert(parts, '-D'); table.insert(parts, '"' .. hdr_file .. '"')
    table.insert(parts, '-o'); table.insert(parts, '"' .. resp_file .. '"')
    table.insert(parts, '--stderr'); table.insert(parts, '"' .. err_file .. '"')
    if type(extra_headers) == "table" then
        for k, v in pairs(extra_headers) do
            if type(k) == "string" and v ~= nil then
                local clean_k = k:gsub("[\r\n\"]", "")
                local clean_v = tostring(v):gsub("[\r\n\"]", "")
                table.insert(parts, '-H')
                table.insert(parts, '"' .. clean_k .. ': ' .. clean_v .. '"')
            end
        end
    end
    if type(opts.multipart) == "table" and #opts.multipart > 0 then
        for _, fld in ipairs(opts.multipart) do
            if type(fld) == "table" and fld.name then
                local fname = tostring(fld.name):gsub('["\r\n]', '')
                local arg_val
                if fld.file then
                    arg_val = fname .. '=@' .. tostring(fld.file):gsub('"', '')
                else
                    local vstr = tostring(fld.value or ""):gsub('"', '\\"')
                    arg_val = fname .. '=' .. vstr
                end
                table.insert(parts, '-F')
                table.insert(parts, '"' .. arg_val .. '"')
            end
        end
    elseif req_file then
        table.insert(parts, '-H')
        table.insert(parts, '"Content-Type: application/json"')
        table.insert(parts, '--data-binary')
        table.insert(parts, '"@' .. req_file .. '"')
    end
    table.insert(parts, '"' .. target_url .. '"')

    local cmd = table.concat(parts, " ")
    local cmd_buf = ffi.new("char[?]", #cmd + 256)
    ffi.copy(cmd_buf, cmd)

    local si = ffi.new("SMI_STARTUPINFOA")
    si.cb = ffi.sizeof("SMI_STARTUPINFOA")
    local pi = ffi.new("SMI_PROCESS_INFORMATION")

    local app_path = doesFileExist("C:\\Windows\\System32\\curl.exe") and "C:\\Windows\\System32\\curl.exe" or nil
    local created = k32.CreateProcessA(app_path, cmd_buf, nil, nil, 0, CREATE_NO_WINDOW, nil, nil, si, pi)
    if created == 0 then
        return nil, "CreateProcessA_failed"
    end

    return {
        pi = pi,
        si = si,
        cmd_buf = cmd_buf,
        exit_code = ffi.new("uint32_t[1]", STILL_ACTIVE),
        deadline = os.clock() + (timeout_sec or 15) + 4.0
    }
end

local function finish_job(job, ok, code, raw)
    cleanup_files(job)
    local parsed = (ok and not job.raw_binary) and decode_json_safe(raw) or nil
    if job.on_complete then
        job.on_complete(ok, code or 0, parsed, raw)
    end
end

function M.tick()
    if #active_jobs == 0 then return end
    local i = 1
    while i <= #active_jobs do
        local job = active_jobs[i]
        local proc = job.proc
        k32.GetExitCodeProcess(proc.pi.hProcess, proc.exit_code)
        local done = (proc.exit_code[0] ~= STILL_ACTIVE)
        local timed_out = (not done) and (os.clock() > proc.deadline)

        if done or timed_out then
            if timed_out then
                k32.TerminateProcess(proc.pi.hProcess, 1)
            end
            k32.CloseHandle(proc.pi.hThread)
            k32.CloseHandle(proc.pi.hProcess)

            local exit_c = timed_out and 28 or (tonumber(proc.exit_code[0]) or -1)
            if exit_c == 0 then
                local hdr_txt = read_file_all(job.hdr_file) or ""
                local http_code = 0
                for line in hdr_txt:gmatch("[^\r\n]+") do
                    local c = line:match("^HTTP/[%d%.]+%s+(%d%d%d)")
                    if c then http_code = tonumber(c) end
                end
                local resp_txt = read_file_all(job.resp_file) or ""
                table.remove(active_jobs, i)
                finish_job(job, true, http_code, resp_txt)
            elseif job.try_http_fallback then
                job.try_http_fallback = false
                local new_proc, perr = start_curl_process(
                    job.method, job.target_url, job.p.http_url,
                    job.req_file, job.resp_file, job.hdr_file, job.err_file, job.timeout_sec or 12, job.extra_headers, job.opts
                )
                if new_proc then
                    job.proc = new_proc
                    i = i + 1
                else
                    table.remove(active_jobs, i)
                    finish_job(job, false, 0, perr or "CreateProcessA_failed")
                end
            else
                local err_txt = timed_out and "curl_timeout" or ((read_file_all(job.err_file) or ""):gsub("[\r\n]+", " "):match("^%s*(.-)%s*$"))
                if not err_txt or err_txt == "" then err_txt = "curl_exit_" .. tostring(exit_c) end
                table.remove(active_jobs, i)
                finish_job(job, false, 0, err_txt)
            end
        else
            i = i + 1
        end
    end
end

function M.request_async(method, target_url, body, proxy_raw, on_complete, extra_headers, opts)
    opts = opts or {}
    local p = nil
    if type(proxy_raw) == "string" and proxy_raw:match("%S") then
        local perr
        p, perr = M.parse_proxy(proxy_raw)
        if not p then
            if on_complete then on_complete(false, 0, nil, perr or "invalid_proxy") end
            return
        end
    end

    req_seq = req_seq + 1
    local tmp_root = os.getenv("TEMP") or os.getenv("TMP")
    local base_dir = (tmp_root and tmp_root ~= "") and (tmp_root .. "\\NewsAI_http") or (getWorkingDirectory() .. "\\NewsAI")
    if not doesDirectoryExist(base_dir) then pcall(createDirectory, base_dir) end

    local id = tostring(req_seq) .. "_" .. tostring(math.floor(os.clock() * 1000))
    local has_multipart = (type(opts.multipart) == "table" and #opts.multipart > 0)
    local req_file  = (body and not has_multipart) and (base_dir .. "\\_tmp_req_" .. id .. ".json") or nil
    local resp_file = base_dir .. "\\_tmp_resp_" .. id .. ".bin"
    local hdr_file  = base_dir .. "\\_tmp_hdr_" .. id .. ".txt"
    local err_file  = base_dir .. "\\_tmp_err_" .. id .. ".txt"

    if req_file and not write_file_all(req_file, body) then
        base_dir = getWorkingDirectory() .. "\\NewsAI"
        if not doesDirectoryExist(base_dir) then pcall(createDirectory, base_dir) end
        req_file  = base_dir .. "\\_tmp_req_" .. id .. ".json"
        resp_file = base_dir .. "\\_tmp_resp_" .. id .. ".bin"
        hdr_file  = base_dir .. "\\_tmp_hdr_" .. id .. ".txt"
        err_file  = base_dir .. "\\_tmp_err_" .. id .. ".txt"
        if not write_file_all(req_file, body) then
            if on_complete then on_complete(false, 0, nil, "tmp_write_failed") end
            return
        end
    end

    local use_url = p and ((p.mode == "http") and p.http_url or p.socks_url) or nil
    local timeout_sec = tonumber(opts.timeout) or ((p and p.mode == "auto") and 12 or 18)
    local proc, serr = start_curl_process(method, target_url, use_url, req_file, resp_file, hdr_file, err_file, timeout_sec, extra_headers, opts)
    if not proc then
        if req_file then pcall(os.remove, req_file) end
        if on_complete then on_complete(false, 0, nil, serr or "CreateProcessA_failed") end
        return
    end

    table.insert(active_jobs, {
        method = method,
        target_url = target_url,
        p = p,
        extra_headers = extra_headers,
        opts = opts,
        timeout_sec = timeout_sec,
        raw_binary = (opts.raw_binary == true),
        try_http_fallback = (p ~= nil and p.mode == "auto"),
        req_file = req_file,
        resp_file = resp_file,
        hdr_file = hdr_file,
        err_file = err_file,
        proc = proc,
        on_complete = on_complete
    })
end

return M
