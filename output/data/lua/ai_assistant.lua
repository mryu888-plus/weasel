-- Rime Cross-Platform AI Assistant (Windows Weasel / macOS Squirrel / Linux fcitx5-rime & ibus-rime)
-- 用法（语句流中敲完一整段拼音，可含空格分段或逗号多子句，在末尾连敲两下单引号 ''）：
--   整段拼音''     -> AI 整段纠错/润色还原
--   整段拼音''fy   -> AI 地道中译英
--   整段拼音''sh   -> AI 终端命令生成
--   整段拼音''ai   -> 问 AI 极速短答/补全

local M = {}

local IS_WINDOWS = (package.config:sub(1, 1) == "\\")
local SEP = IS_WINDOWS and "\\" or "/"
local UNIX_USER = (not IS_WINDOWS) and ((os.getenv("USER") or os.getenv("LOGNAME") or "default"):gsub("[^%w_%-]", "_")) or ""

local PIPE_REQ   = IS_WINDOWS and [[\\.\pipe\rime_ai_req]]  or ("/tmp/rime_ai_req_" .. UNIX_USER)
local PIPE_RESP  = IS_WINDOWS and [[\\.\pipe\rime_ai_resp]] or ("/tmp/rime_ai_resp_" .. UNIX_USER)
local READY_FILE = (not IS_WINDOWS) and ("/tmp/rime_ai_ready_" .. UNIX_USER) or nil

local MODE_BADGE = {
    [""]   = " 〔✨AI纠错(可续输 fy译英|sh命令|ai问答)〕",
    ["fy"] = " 〔✨AI译英〕",
    ["sh"] = " 〔✨AI命令〕",
    ["ai"] = " 〔✨AI问答〕",
}

local INITIALS = {
    "zh", "ch", "sh", "b", "p", "m", "f", "d", "t", "n", "l",
    "g", "k", "h", "j", "q", "x", "r", "z", "c", "s", "y", "w", ""
}
local FINALS = {
    "iang", "iong", "uang", "ang", "eng", "ing", "ong", "iao", "ian", "uai", "uan",
    "ai", "ei", "ui", "ao", "ou", "iu", "ie", "ue", "ve", "er", "an", "en", "in", "un", "vn",
    "ia", "ua", "uo", "a", "o", "e", "i", "u", "v"
}

local BUILTIN_TECH = {
    "ssh", "scp", "sftp", "git", "rebase", "commit", "merge", "branch", "checkout", "stash",
    "clone", "fetch", "push", "pull", "reset", "revert", "status", "diff", "log", "tag",
    "docker", "compose", "kubectl", "pod", "helm", "nginx", "redis", "mysql", "postgres",
    "sqlite", "mongo", "python", "pip", "conda", "venv", "pytest", "node", "npm", "pnpm",
    "yarn", "bun", "deno", "vite", "react", "vue", "next", "nuxt", "rust", "cargo", "golang",
    "java", "maven", "gradle", "dotnet", "cmake", "make", "gcc", "clang", "cuda", "vulkan",
    "metal", "gpu", "cpu", "vram", "nvme", "ssd", "llm", "sft", "lora", "qlora", "gguf",
    "ollama", "qwen", "llama", "openai", "claude", "gemini", "cursor", "vscode", "zed",
    "vim", "nvim", "tmux", "zsh", "bash", "pwsh", "powershell", "cmd", "wsl", "linux",
    "ubuntu", "debian", "centos", "arch", "alpine", "windows", "macos", "android", "ios",
    "http", "https", "tcp", "udp", "dns", "tls", "ssl", "ipv4", "ipv6", "url", "uri",
    "api", "rest", "grpc", "json", "yaml", "toml", "xml", "csv", "html", "css", "sql",
    "jwt", "oauth", "cors", "bug", "debug", "verbose", "trace", "info", "warn", "error",
    "fatal", "fix", "hotfix", "patch", "feat", "docs", "test", "build", "release", "deploy",
    "prod", "staging", "dev", "local", "remote", "origin", "upstream", "main", "master",
    "head", "port", "host", "server", "client", "proxy", "socks", "tunnel", "forward",
    "agent", "daemon", "service", "process", "pid", "kill", "pkill", "htop", "netstat",
    "lsof", "curl", "wget", "grep", "find", "awk", "sed", "cat", "tail", "less", "tar",
    "zip", "unzip", "chmod", "chown", "sudo", "root", "admin", "config", "env", "path",
    "key", "token", "secret", "cert", "readme"
}

local CN_PINYIN_COLLISIONS = {
    change = true, china = true, shanghai = true, beijing = true, chengdu = true,
    wuhan = true, shenzhen = true, guangzhou = true, hangzhou = true, nanjing = true,
    tianjin = true, chongqing = true, pingan = true, changan = true, xian = true,
}

local function get_default_user_dir()
    if rime_api and rime_api.get_user_data_dir then
        local d = rime_api.get_user_data_dir()
        if d and #d > 0 then return d end
    end
    if IS_WINDOWS then
        return (os.getenv("APPDATA") or "") .. "\\Rime"
    end
    local home = os.getenv("HOME") or ""
    for _, cand in ipairs({
        home .. "/Library/Rime",
        home .. "/.local/share/fcitx5/rime",
        home .. "/.config/ibus/rime",
        home .. "/.config/fcitx/rime",
    }) do
        local probe = io.open(cand .. "/default.custom.yaml", "r")
        if probe then
            probe:close()
            return cand
        end
    end
    return home .. "/Library/Rime"
end

local function open_rime_data_file(rel_parts)
    local rel = table.concat(rel_parts, SEP)
    local user_dir = get_default_user_dir()
    local f = io.open(user_dir .. SEP .. rel, "r")
    if f then return f end
    local shared_dir = rime_api and rime_api.get_shared_data_dir and rime_api.get_shared_data_dir() or nil
    if shared_dir and #shared_dir > 0 then
        f = io.open(shared_dir .. SEP .. rel, "r")
    end
    return f
end

local function load_vocab(env)
    local py = {}
    local f8105 = open_rime_data_file({"cn_dicts", "8105.dict.yaml"})
    local count = 0
    if f8105 then
        for line in f8105:lines() do
            if not line:find("^#") then
                local syl_col = line:match("^[^\t]+\t([^\t]+)")
                if syl_col then
                    for s in syl_col:gmatch("%a+") do
                        local low = s:lower()
                        py[low] = true
                        py[low:gsub("v", "u")] = true
                        count = count + 1
                    end
                end
            end
        end
        f8105:close()
    end
    if count < 300 then
        for _, ini in ipairs(INITIALS) do
            for _, fin in ipairs(FINALS) do
                if #(ini .. fin) > 0 then py[ini .. fin] = true end
            end
        end
    end

    local tech = {}
    for _, w in ipairs(BUILTIN_TECH) do
        if not py[w] then tech[w] = 0.8 end
    end

    local home = IS_WINDOWS and os.getenv("USERPROFILE") or os.getenv("HOME")
    if home and #home > 0 then
        local fssh = io.open(home .. SEP .. ".ssh" .. SEP .. "config", "r")
        if fssh then
            for line in fssh:lines() do
                local s = line:match("^%s*(.-)%s*$")
                local hosts = s:match("^[Hh][Oo][Ss][Tt]%s+(.+)$")
                if hosts and not s:find("^#") then
                    for alias in hosts:gmatch("%S+") do
                        if not alias:find("[*%?!]") then
                            tech[alias:lower()] = 0.5
                        end
                    end
                end
            end
            fssh:close()
        end
    end

    local eng = {}
    local fen = open_rime_data_file({"en_dicts", "en.dict.yaml"})
    if fen then
        for line in fen:lines() do
            if not line:find("^#") then
                local w = line:match("^([A-Za-z]+)\t")
                if w and #w >= 5 then
                    local low = w:lower()
                    if not py[low] and not CN_PINYIN_COLLISIONS[low] then
                        eng[low] = true
                    end
                end
            end
        end
        fen:close()
    end

    env.py_set = py
    env.tech_map = tech
    env.eng_set = eng
end

local function segment_alpha_dp(env, chunk)
    local low = chunk:lower()
    local n = #low
    local dp_cost = {}
    local dp_next = {}
    dp_cost[n + 1] = 0.0

    for i = n, 1, -1 do
        local best_c = 1e9
        local best_step = nil

        local max_t = math.min(16, n - i + 1)
        for len = max_t, 3, -1 do
            local sub = low:sub(i, i + len - 1)
            local tc = env.tech_map[sub]
            if tc then
                local c = tc + dp_cost[i + len]
                if c < best_c then
                    best_c = c
                    best_step = { len = len, kind = "en", text = chunk:sub(i, i + len - 1) }
                end
            end
        end

        local max_e = math.min(14, n - i + 1)
        for len = max_e, 5, -1 do
            local sub = low:sub(i, i + len - 1)
            if env.eng_set[sub] then
                local c = 2.15 + dp_cost[i + len]
                if c < best_c then
                    best_c = c
                    best_step = { len = len, kind = "en", text = chunk:sub(i, i + len - 1) }
                end
            end
        end

        local max_p = math.min(6, n - i + 1)
        for len = max_p, 1, -1 do
            local sub = low:sub(i, i + len - 1)
            if env.py_set[sub] then
                local pen = 1.0
                if len == 1 then
                    pen = (sub == "o") and 2.8 or 2.0
                end
                local c = pen + dp_cost[i + len]
                if c < best_c then
                    best_c = c
                    best_step = { len = len, kind = "py", text = sub }
                end
            end
        end

        local fallback_c = 4.5 + dp_cost[i + 1]
        if fallback_c < best_c then
            best_c = fallback_c
            best_step = { len = 1, kind = "py", text = chunk:sub(i, i) }
        end

        dp_cost[i] = best_c
        dp_next[i] = best_step
    end

    local spans = {}
    local idx = 1
    while idx <= n do
        local st = dp_next[idx]
        if not st then break end
        if #spans > 0 and spans[#spans].kind == "py" and st.kind == "py" then
            spans[#spans].text = spans[#spans].text .. st.text
        else
            table.insert(spans, { kind = st.kind, text = st.text })
        end
        idx = idx + st.len
    end
    return spans
end

local function translate_py_span(env, py_chunk)
    if not env.py_translator or #py_chunk == 0 then
        return py_chunk
    end
    local out = {}
    local pos = 1
    local len = #py_chunk
    local guard = 0
    while pos <= len and guard < 24 do
        guard = guard + 1
        local sub = py_chunk:sub(pos)
        local ok, xlation = pcall(function()
            local seg = Segment(0, #sub)
            seg.tags = Set({"abc"})
            return env.py_translator:query(sub, seg)
        end)
        local best_text = nil
        local consumed = 0
        if ok and xlation then
            for cand in xlation:iter() do
                best_text = cand.text
                consumed = cand._end - cand.start
                break
            end
        end
        if best_text and consumed > 0 then
            table.insert(out, best_text)
            pos = pos + consumed
        else
            table.insert(out, py_chunk:sub(pos, pos))
            pos = pos + 1
        end
    end
    return table.concat(out, "")
end

local function decode_pinyin_draft(env, raw)
    local out = {}
    local idx = 1
    local len = #raw
    while idx <= len do
        local sep_s, sep_e = raw:find("^['_%-.]+", idx)
        if sep_s then idx = sep_e + 1 end
        if idx > len then break end

        local ch = raw:sub(idx, idx)
        if ch == "," then
            table.insert(out, { kind = "zh", text = "，" })
            idx = idx + 1
        elseif ch == ";" then
            table.insert(out, { kind = "zh", text = "；" })
            idx = idx + 1
        else
            local num_s, num_e = raw:find("^%d+", idx)
            if num_s then
                table.insert(out, { kind = "en", text = raw:sub(num_s, num_e) })
                idx = num_e + 1
            else
                local a_s, a_e = raw:find("^[A-Za-z]+", idx)
                if a_s then
                    local tok = raw:sub(a_s, a_e)
                    if tok:match("^[A-Z]+$") and #tok <= 5 then
                        table.insert(out, { kind = "en", text = tok })
                    else
                        local spans = segment_alpha_dp(env, tok)
                        for _, sp in ipairs(spans) do
                            if sp.kind == "py" then
                                table.insert(out, { kind = "zh", text = translate_py_span(env, sp.text) })
                            else
                                table.insert(out, { kind = "en", text = sp.text })
                            end
                        end
                    end
                    idx = a_e + 1
                else
                    idx = idx + 1
                end
            end
        end
    end

    local buf = {}
    for i, item in ipairs(out) do
        if i > 1 and (item.kind == "en" or out[i - 1].kind == "en") then
            table.insert(buf, " ")
        end
        table.insert(buf, item.text)
    end
    return table.concat(buf, "")
end

function M.init(env)
    env.cache = {}
    env.cache_order = {}
    env.max_cache = 64
    load_vocab(env)
    local ok, tr = pcall(Component.Translator, env.engine, "translator", "script_translator")
    if ok and tr then
        env.py_translator = tr
    end
end

local function cache_put(env, key, val)
    if not env.cache[key] then
        table.insert(env.cache_order, key)
        if #env.cache_order > env.max_cache then
            local oldest = table.remove(env.cache_order, 1)
            env.cache[oldest] = nil
        end
    end
    env.cache[key] = val
end

local function is_unix_daemon_ready()
    if IS_WINDOWS then return true end
    local f = io.open(READY_FILE, "rb")
    if not f then return false end
    local s = f:read("*l")
    f:close()
    local ts = tonumber(s or "")
    if not ts then return false end
    return (os.time() - ts) <= 10
end

local function call_local_ai(mode, raw, draft)
    if not is_unix_daemon_ready() then
        return nil
    end

    local req = io.open(PIPE_REQ, "wb")
    if not req then
        return nil
    end
    req:write(mode .. "\t" .. raw .. "\t" .. (draft or "") .. "\n")
    req:close()

    local resp = io.open(PIPE_RESP, "rb")
    if not resp then
        return nil
    end
    local chunks = {}
    while true do
        local line = resp:read("*l")
        if not line or line == "__END__" then break end
        line = line:gsub("\r$", "")
        if #line > 0 then
            table.insert(chunks, line)
        end
    end
    resp:close()
    return table.concat(chunks, "\n")
end

local function yield_top(seg, text, comment, preedit, rank)
    local cand = Candidate("ai_assist", seg.start, seg._end, text, comment)
    cand.quality = 99999 - (rank or 0)
    if preedit then
        cand.preedit = preedit
    end
    yield(cand)
end

function M.func(input, seg, env)
    if not input:find("''", 2, true) then
        return
    end

    local raw, suffix = input:match("^([A-Za-z][A-Za-z0-9'_,;-]-)''([A-Za-z]*)$")
    if not raw or #raw < 2 then
        return
    end

    local dp_draft = decode_pinyin_draft(env, raw)
    local user_draft = ""
    local ok_prop, saved = pcall(function()
        if env.engine.context:get_property("ai_user_input") == raw then
            return env.engine.context:get_property("ai_user_draft") or ""
        end
        return ""
    end)
    if ok_prop and saved then user_draft = saved end

    local draft = dp_draft
    if #user_draft > 0 and user_draft ~= dp_draft then
        if not dp_draft:find("[A-Za-z]") then
            draft = user_draft
        end
    end
    local display = (#draft > 0) and draft or raw
    pcall(function() env.engine.context:set_property("ai_last_computed_draft", draft) end)

    if suffix == "f" then
        yield_top(seg, display, " 〔再输 y 触发 ✨AI中译英〕", input, 0)
        return
    elseif suffix == "s" then
        yield_top(seg, display, " 〔再输 h 触发 ✨AI终端命令〕", input, 0)
        return
    elseif suffix == "a" then
        yield_top(seg, display, " 〔再输 i 触发 ✨AI极速问答〕", input, 0)
        return
    end

    local badge = MODE_BADGE[suffix]
    if not badge then
        return
    end

    local bridge_mode = (suffix == "") and "@" or suffix
    local lines = env.cache[input]
    if not lines then
        local resp = call_local_ai(bridge_mode, raw, draft)
        if not resp or #resp == 0 then
            local hint = IS_WINDOWS
                and " 〔⚠️右键小狼毫托盘图标 -> AI助手 开启配置〕"
                or  " 〔⚠️本地AI守护进程未启动，请运行 ai_engine/start_ai.sh〕"
            yield_top(seg, display, hint, input, 0)
            return
        end
        lines = {}
        for line in resp:gmatch("[^\r\n]+") do
            local trimmed = line:match("^%s*(.-)%s*$")
            if trimmed and #trimmed > 0 then
                table.insert(lines, trimmed)
            end
        end
        if #lines > 0 and not lines[1]:find("^⏳") and not lines[1]:find("^⚠️") and not lines[1]:find("^💡") then
            cache_put(env, input, lines)
        end
    end

    local preedit = display .. " ''" .. suffix
    for i, text in ipairs(lines) do
        yield_top(seg, text, badge, preedit, i)
    end
end

return M
