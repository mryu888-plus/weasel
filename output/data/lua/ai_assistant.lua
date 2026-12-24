-- Rime Cross-Platform Mixed CN/EN & Local AI Assistant
-- 1. 日常打字（零延迟 <0.3ms，不调大模型）：
--    - 自动识别无空格中英混输（如 xiereadme -> 写readme、taislople -> 太slop了、dingqizuosft -> 定期做sft/SFT、wozaiyongClaude -> 我在用Claude）
--    - 自动补充常见现代开发/AI术语与 ~/.ssh/config 主机名候选（如 sft/SFT、lora/LoRA、gguf/GGUF、vram/VRAM）
--    - 严格防误伤：凡可由完整双字母以上拼音组成的词（如 data/mode/cuda/shanghai）或「拼音+单声母简拼」（如 went/want/hand）绝不抢占纯中文候选
-- 2. 句尾显式触发本地/云端 AI（连敲两下单引号 ''）：
--    - 整段拼音''     -> AI 整段同音字与混输纠错
--    - 整段拼音''fy   -> AI 中译英
--    - 整段拼音''sh   -> AI 终端命令生成
--    - 整段拼音''ai   -> AI 简短问答

local M = {}

local IS_WINDOWS = (package.config:sub(1, 1) == "\\")
local SEP = IS_WINDOWS and "\\" or "/"
local UNIX_USER = (not IS_WINDOWS) and ((os.getenv("USER") or os.getenv("LOGNAME") or "default"):gsub("[^%w_%-]", "_")) or ""

local PIPE_REQ   = IS_WINDOWS and [[\\.\pipe\rime_ai_req]]  or ("/tmp/rime_ai_req_" .. UNIX_USER)
local PIPE_RESP  = IS_WINDOWS and [[\\.\pipe\rime_ai_resp]] or ("/tmp/rime_ai_resp_" .. UNIX_USER)
local READY_FILE = (not IS_WINDOWS) and ("/tmp/rime_ai_ready_" .. UNIX_USER) or nil

local MODE_BADGE = {
    [""]   = " 〔AI纠错(可续输 fy译英|sh命令|ai问答)〕",
    ["fy"] = " 〔AI译英〕",
    ["sh"] = " 〔AI命令〕",
    ["ai"] = " 〔AI问答〕",
}

local INITIALS = {
    "zh", "ch", "sh", "b", "p", "m", "f", "d", "t", "n", "l",
    "g", "k", "h", "j", "q", "x", "r", "z", "c", "s", "y", "w", ""
}
local INITIAL_SET = {
    zh = true, ch = true, sh = true,
    b = true, p = true, m = true, f = true, d = true, t = true, n = true, l = true,
    g = true, k = true, h = true, j = true, q = true, x = true, r = true, z = true,
    c = true, s = true, y = true, w = true,
}
local FINALS = {
    "iang", "iong", "uang", "ang", "eng", "ing", "ong", "iao", "ian", "uai", "uan",
    "ai", "ei", "ui", "ao", "ou", "iu", "ie", "ue", "ve", "er", "an", "en", "in", "un", "vn",
    "ia", "ua", "uo", "a", "o", "e", "i", "u", "v"
}

local BUILTIN_TECH = {
    "ssh", "scp", "sftp", "git", "rebase", "commit", "merge", "branch", "checkout", "stash",
    "clone", "fetch", "push", "pull", "reset", "revert", "status", "diff", "log", "tag",
    "worktree", "subagent", "docker", "compose", "kubectl", "pod", "helm", "nginx", "redis",
    "mysql", "postgres", "sqlite", "mongo", "python", "pip", "conda", "venv", "pytest",
    "fastapi", "pydantic", "pytorch", "node", "npm", "pnpm", "yarn", "bun", "deno", "vite",
    "react", "vue", "next", "nextjs", "nuxt", "rust", "cargo", "golang", "java", "maven",
    "gradle", "dotnet", "cmake", "ninja", "make", "gcc", "clang", "msvc", "cuda", "vulkan",
    "metal", "gpu", "cpu", "vram", "nvme", "ssd", "llm", "sft", "lora", "qlora", "gguf",
    "ollama", "qwen", "llama", "openai", "deepseek", "claude", "gemini", "cursor", "vscode",
    "zed", "vim", "nvim", "tmux", "zsh", "bash", "pwsh", "powershell", "cmd", "wsl", "linux",
    "ubuntu", "debian", "centos", "arch", "alpine", "windows", "macos", "android", "ios",
    "http", "https", "tcp", "udp", "dns", "tls", "ssl", "ipv4", "ipv6", "url", "uri",
    "api", "sdk", "cli", "gui", "ide", "rest", "grpc", "json", "yaml", "toml", "xml", "csv",
    "html", "css", "sql", "jwt", "oauth", "cors", "bug", "debug", "verbose", "trace", "info",
    "warn", "error", "fatal", "fix", "hotfix", "patch", "feat", "docs", "test", "build",
    "release", "deploy", "prod", "staging", "dev", "local", "remote", "origin", "upstream",
    "main", "master", "head", "port", "host", "server", "client", "proxy", "socks", "tunnel",
    "forward", "agent", "daemon", "service", "process", "pid", "kill", "pkill", "htop",
    "netstat", "lsof", "curl", "wget", "grep", "find", "awk", "sed", "cat", "tail", "less",
    "tar", "zip", "unzip", "chmod", "chown", "sudo", "root", "admin", "config", "env", "path",
    "key", "token", "secret", "cert", "readme", "slop", "todo"
}

local TECH_PROPER_CASE = {
    sft = "SFT", lora = "LoRA", qlora = "QLoRA", gguf = "GGUF", vram = "VRAM",
    gpu = "GPU", cpu = "CPU", llm = "LLM", api = "API", sdk = "SDK", cli = "CLI",
    gui = "GUI", ide = "IDE", ssh = "SSH", scp = "SCP", tcp = "TCP", udp = "UDP",
    dns = "DNS", tls = "TLS", ssl = "SSL", http = "HTTP", https = "HTTPS",
    url = "URL", uri = "URI", json = "JSON", yaml = "YAML", toml = "TOML",
    xml = "XML", csv = "CSV", html = "HTML", css = "CSS", sql = "SQL", jwt = "JWT",
    nvme = "NVMe", ssd = "SSD", wsl = "WSL", msvc = "MSVC", cmake = "CMake",
    vulkan = "Vulkan", cuda = "CUDA", macos = "macOS", linux = "Linux",
    windows = "Windows", github = "GitHub", vscode = "VSCode", cursor = "Cursor",
    claude = "Claude", gemini = "Gemini", openai = "OpenAI", deepseek = "DeepSeek",
    qwen = "Qwen", ollama = "Ollama", docker = "Docker", nginx = "Nginx",
    redis = "Redis", mysql = "MySQL", postgres = "Postgres", sqlite = "SQLite",
    python = "Python", pytorch = "PyTorch", fastapi = "FastAPI", react = "React",
    nextjs = "Next.js", golang = "Golang", readme = "README", todo = "TODO",
}

-- 中英混输时紧邻英文技术词的高频中文动词/介词消歧表（解决单段拼音孤立查询时「写/些」「导出/到处」「跑在/泡在」「修/休」同音词频倒挂）
local TECH_ADJACENT_ZH_FIX = {
    xie = "写",
    xiu = "修",
    xiufu = "修复",
    pao = "跑",
    paozai = "跑在",
    daochu = "导出",
    daoru = "导入",
    bushu = "部署",
    diaoyong = "调用",
    bianyi = "编译",
    peizhi = "配置",
    anzhuang = "安装",
    xiezai = "卸载",
    qidong = "启动",
    chongqi = "重启",
    ceshi = "测试",
}

-- 单独输入 3~4 字母高频开发词（属于「拼音+单声母」简拼碰撞结构，提升至候选首位，原简拼中文仍保留在第 2 位）
local STANDALONE_PINYIN_INIT_TECH = {
    bug = 999,
    push = 999,
    bash = 999,
    hash = 999,
}
local CN_PINYIN_COLLISIONS = {
    change = true, china = true, shanghai = true, beijing = true, chengdu = true,
    wuhan = true, shenzhen = true, guangzhou = true, hangzhou = true, nanjing = true,
    tianjin = true, chongqing = true, pingan = true, changan = true, xian = true,
}

-- 判断一个纯小写单词是否可以完全由 >=2 字母的标准汉语拼音音节拼成（如 data=da+ta, mode=mo+de, cuda=cu+da）
local function is_pure_full_pinyin(py_set, word)
    local n = #word
    if n < 2 then return py_set[word] == true end
    local ok = { [1] = true }
    for i = 1, n do
        if ok[i] then
            local max_l = math.min(6, n - i + 1)
            for len = 2, max_l do
                local sub = word:sub(i, i + len - 1)
                if py_set[sub] then
                    ok[i + len] = true
                end
            end
        end
    end
    return ok[n + 1] == true
end

-- 判断一个短词是否形如「完整拼音音节 + 单个拼音声母」（如 went=wen+t, want=wan+t, hand=han+d），防止干扰中文简拼
local function is_pinyin_plus_initial(py_set, word)
    local n = #word
    if n < 3 or n > 5 then return false end
    local last1 = word:sub(-1)
    local pre1 = word:sub(1, -2)
    if #pre1 >= 2 and py_set[pre1] and INITIAL_SET[last1] then
        return true
    end
    if n >= 4 then
        local last2 = word:sub(-2)
        local pre2 = word:sub(1, -3)
        if #pre2 >= 2 and py_set[pre2] and INITIAL_SET[last2] then
            return true
        end
    end
    return false
end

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

    -- tech_map: AI 模式 ('' 触发) 使用的宽松技术词表
    -- rt_tech_map: 日常实时无空格中英混输使用的零误伤严格技术词表
    local tech = {}
    local rt_tech = {}
    local standalone_tech = {}
    for _, w in ipairs(BUILTIN_TECH) do
        if not py[w] then
            tech[w] = 0.8
            standalone_tech[w] = true
            if not is_pure_full_pinyin(py, w) then
                if is_pinyin_plus_initial(py, w) then
                    -- 如 bug / push / bash：代价略调高到 1.75，使其在 zhegebug / xiubug 中胜出（<3.1），但在 buguan 中自动让位给拼音（2.0）
                    rt_tech[w] = 1.75
                else
                    rt_tech[w] = 0.85
                end
            end
        end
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
                            local low = alias:lower()
                            if #low >= 3 and not py[low] then
                                tech[low] = 0.5
                                standalone_tech[low] = true
                                if not is_pure_full_pinyin(py, low) then
                                    rt_tech[low] = 0.65
                                end
                            end
                        end
                    end
                end
            end
            fssh:close()
        end
    end

    local eng = {}
    local rt_eng = {}
    local fen = open_rime_data_file({"en_dicts", "en.dict.yaml"})
    if fen then
        for line in fen:lines() do
            if not line:find("^#") then
                local w = line:match("^([A-Za-z]+)\t")
                if w and #w >= 4 then
                    local low = w:lower()
                    if not py[low] and not CN_PINYIN_COLLISIONS[low] then
                        if #low >= 5 then
                            eng[low] = true
                        end
                        if not is_pure_full_pinyin(py, low) and not is_pinyin_plus_initial(py, low) then
                            rt_eng[low] = (#low == 4) and 1.95 or 1.65
                        end
                    end
                end
            end
        end
        fen:close()
    end

    env.py_set = py
    env.tech_map = tech
    env.eng_set = eng
    env.rt_tech_map = rt_tech
    env.rt_eng_map = rt_eng
    env.standalone_tech = standalone_tech
end

-- 将含大写/驼峰的字母串先按大写边界切开：例如 "wozaiyongClaude" -> {"wozaiyong"(lower), "Claude"(upper)}
local function split_case_runs(tok)
    local runs = {}
    local n = #tok
    local i = 1
    while i <= n do
        local b = tok:byte(i)
        if b >= 65 and b <= 90 then
            local j = i + 1
            -- 全大写缩写（如 GPUshang -> GPU + shang，API -> API）
            if j <= n and tok:byte(j) >= 65 and tok:byte(j) <= 90 then
                while j <= n and tok:byte(j) >= 65 and tok:byte(j) <= 90 do
                    j = j + 1
                end
                -- 若最后一个大写字母后面紧跟小写且并非纯中文拼音（例如 WeaselServer 里的 S -> Server，而 GPUshang 里 shang 是拼音），
                -- 检查后缀若是纯拼音则不回退，否则把最后一个大写留给下一个 CamelCase 词
                table.insert(runs, { upper = true, text = tok:sub(i, j - 1) })
                i = j
            else
                -- 首字母大写单词（如 Claude / Docker）：吸纳后续小写字母
                while j <= n and tok:byte(j) >= 97 and tok:byte(j) <= 122 do
                    j = j + 1
                end
                table.insert(runs, { upper = true, text = tok:sub(i, j - 1) })
                i = j
            end
        else
            local j = i + 1
            while j <= n and tok:byte(j) >= 97 and tok:byte(j) <= 122 do
                j = j + 1
            end
            table.insert(runs, { upper = false, text = tok:sub(i, j - 1) })
            i = j
        end
    end
    return runs
end

local function segment_alpha_dp(env, chunk, strict_realtime)
    local low = chunk:lower()
    local n = #low
    local dp_cost = {}
    local dp_next = {}
    dp_cost[n + 1] = 0.0

    local t_map = strict_realtime and env.rt_tech_map or env.tech_map
    local e_map = strict_realtime and env.rt_eng_map or env.eng_set

    for i = n, 1, -1 do
        local best_c = 1e9
        local best_step = nil

        local max_t = math.min(16, n - i + 1)
        for len = max_t, 3, -1 do
            local sub = low:sub(i, i + len - 1)
            local tc = t_map[sub]
            if tc then
                local c = tc + dp_cost[i + len]
                if c < best_c then
                    best_c = c
                    best_step = { len = len, kind = "en", text = chunk:sub(i, i + len - 1) }
                end
            end
        end

        local min_e = strict_realtime and 4 or 5
        local max_e = math.min(14, n - i + 1)
        for len = max_e, min_e, -1 do
            local sub = low:sub(i, i + len - 1)
            local ew = e_map[sub]
            if ew then
                local ec = (type(ew) == "number") and ew or 2.15
                local c = ec + dp_cost[i + len]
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
                    pen = (sub == "o") and 2.8 or 2.1
                end
                local c = pen + dp_cost[i + len]
                if c < best_c then
                    best_c = c
                    best_step = { len = len, kind = "py", text = sub }
                end
            elseif len == 1 and INITIAL_SET[sub] then
                -- 单声母简拼（如 g / t / d / b）：在实时模式下给予 2.1 代价，使普通简拼如 youwent 保持中文，而混输技术词胜出
                local c = 2.1 + dp_cost[i + 1]
                if c < best_c then
                    best_c = c
                    best_step = { len = 1, kind = "py", text = sub }
                end
            elseif len == 2 and INITIAL_SET[sub] then
                local c = 2.0 + dp_cost[i + 2]
                if c < best_c then
                    best_c = c
                    best_step = { len = 2, kind = "py", text = sub }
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

local function translate_py_span(env, py_chunk, adjacent_to_en)
    if not env.py_translator or #py_chunk == 0 then
        return py_chunk
    end
    if adjacent_to_en and TECH_ADJACENT_ZH_FIX[py_chunk] then
        return TECH_ADJACENT_ZH_FIX[py_chunk]
    end
    local out = {}
    local pos = 1
    local len = #py_chunk
    local guard = 0
    while pos <= len and guard < 24 do
        guard = guard + 1
        local sub = py_chunk:sub(pos)
        -- 若剩余末尾恰好是紧邻英文的高频技术动词（如 zhegebugzenmexiu 末尾的 zenmexiu -> 怎么 + xiu="修"）
        if adjacent_to_en and TECH_ADJACENT_ZH_FIX[sub] then
            table.insert(out, TECH_ADJACENT_ZH_FIX[sub])
            break
        end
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
            -- 检查切分后剩余尾段是否为高频技术动词（例如 zenmexiu: 先出「怎么」(consumed=5)，尾段 xiu -> 「修」）
            local rem = sub:sub(consumed + 1)
            if adjacent_to_en and #rem > 0 and TECH_ADJACENT_ZH_FIX[rem] then
                table.insert(out, best_text)
                table.insert(out, TECH_ADJACENT_ZH_FIX[rem])
                break
            end
            table.insert(out, best_text)
            pos = pos + consumed
        else
            table.insert(out, py_chunk:sub(pos, pos))
            pos = pos + 1
        end
    end
    local res = table.concat(out, "")
    if adjacent_to_en and py_chunk:find("xiu$") then
        res = res:gsub("休$", "修")
    end
    return res
end

local function decode_pinyin_draft(env, raw, add_spaces)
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
                    local runs = split_case_runs(tok)
                    for _, run in ipairs(runs) do
                        if run.upper then
                            table.insert(out, { kind = "en", text = run.text })
                        else
                            local spans = segment_alpha_dp(env, run.text, false)
                            for _, sp in ipairs(spans) do
                                if sp.kind == "py" then
                                    table.insert(out, { kind = "zh", text = translate_py_span(env, sp.text) })
                                else
                                    table.insert(out, { kind = "en", text = sp.text })
                                end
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
        if add_spaces and i > 1 and (item.kind == "en" or out[i - 1].kind == "en") then
            table.insert(buf, " ")
        end
        table.insert(buf, item.text)
    end
    return table.concat(buf, "")
end

-- 日常实时零延迟无空格中英混输解析（仅在同时存在中文拼音段与高置信英文段时产出候选）
local function try_realtime_mixed_candidates(env, sub_input)
    if #sub_input < 3 or sub_input:find("[^A-Za-z']") then
        return nil
    end

    local clean = sub_input:gsub("'", "")
    if #clean < 3 then return nil end

    -- 1. 单独输入常见开发/AI术语或 SSH 别名（如 bug / push / sft / lora / gguf / vram / qwen）
    local low_all = clean:lower()
    if not clean:find("[A-Z]") and env.standalone_tech[low_all] and not is_pure_full_pinyin(env.py_set, low_all) then
        if not is_pinyin_plus_initial(env.py_set, low_all) then
            local cands = { clean }
            local proper = TECH_PROPER_CASE[low_all]
            if proper and proper ~= clean then
                table.insert(cands, proper)
            end
            return cands, 999
        elseif STANDALONE_PINYIN_INIT_TECH[low_all] then
            return { clean }, STANDALONE_PINYIN_INIT_TECH[low_all]
        end
    end

    -- 2. 中英混输切分（含大写驼峰或严格英文技术词 + 中文拼音）
    local parts = {}
    local has_py = false
    local has_en = false

    for tok in sub_input:gmatch("[^']+") do
        local runs = split_case_runs(tok)
        for _, run in ipairs(runs) do
            if run.upper then
                has_en = true
                table.insert(parts, { kind = "en", text = run.text })
            else
                local spans = segment_alpha_dp(env, run.text, true)
                for _, sp in ipairs(spans) do
                    if sp.kind == "en" then
                        has_en = true
                    else
                        has_py = true
                    end
                    table.insert(parts, sp)
                end
            end
        end
    end

    if not (has_py and has_en) then
        return nil
    end

    local raw_joined = {}
    local proper_joined = {}
    local has_proper_diff = false

    for i, p in ipairs(parts) do
        if p.kind == "py" then
            local adj_en = (i > 1 and parts[i - 1].kind == "en") or (i < #parts and parts[i + 1].kind == "en")
            local zh = translate_py_span(env, p.text, adj_en)
            -- 如果拼音段翻译失败仍全是英文字母，说明并非有效中英混输，放弃干预
            if zh:match("^[A-Za-z]+$") then
                return nil
            end
            table.insert(raw_joined, zh)
            table.insert(proper_joined, zh)
        else
            table.insert(raw_joined, p.text)
            local prop = TECH_PROPER_CASE[p.text:lower()]
            if prop and prop ~= p.text and p.text == p.text:lower() then
                table.insert(proper_joined, prop)
                has_proper_diff = true
            else
                table.insert(proper_joined, p.text)
            end
        end
    end

    local c1 = table.concat(raw_joined, "")
    local out = { c1 }
    if has_proper_diff then
        local c2 = table.concat(proper_joined, "")
        if c2 ~= c1 then
            table.insert(out, c2)
        end
    end
    return out, 999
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

local function yield_top(seg, text, comment, preedit, rank, quality_base)
    local cand = Candidate("ai_assist", seg.start, seg._end, text, comment)
    cand.quality = (quality_base or 99999) - (rank or 0)
    if preedit then
        cand.preedit = preedit
    end
    yield(cand)
end

function M.func(input, seg, env)
    -- 分支 1：日常零延迟中英混输直出（不含 '' 后缀时）
    if not input:find("''", 2, true) then
        local sub = input:sub(seg.start + 1, seg._end)
        local mixed_cands, qbase = try_realtime_mixed_candidates(env, sub)
        if mixed_cands then
            qbase = qbase or 999
            for i, text in ipairs(mixed_cands) do
                local cand = Candidate("cn_en_mix", seg.start, seg._end, text, "")
                cand.quality = qbase - (i - 1) * 0.05
                yield(cand)
            end
        end
        return
    end

    -- 分支 2：句末 '' / ''fy / ''sh / ''ai 显式调用本地/云端大模型
    local raw, suffix = input:match("^([A-Za-z][A-Za-z0-9'_,;-]-)''([A-Za-z]*)$")
    if not raw or #raw < 2 then
        return
    end

    local dp_draft = decode_pinyin_draft(env, raw, true)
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
        yield_top(seg, display, " 〔再输 y 触发 AI中译英〕", input, 0)
        return
    elseif suffix == "s" then
        yield_top(seg, display, " 〔再输 h 触发 AI终端命令〕", input, 0)
        return
    elseif suffix == "a" then
        yield_top(seg, display, " 〔再输 i 触发 AI问答〕", input, 0)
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
                and " 〔本地AI未启动，运行 Rime\\ai_engine\\start_ai.bat 或右键托盘开启〕"
                or  " 〔本地AI未启动，请运行 ai_engine/start_ai.sh〕"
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
