-- 词句流 / 语句流双模兼容 AI 整段合并处理器 + 隐私安全本地 SFT 采集器
-- 1. 默认词句流（rime_ice + express_editor）：不干扰原生逗号/千分位、空格即上屏、打词后按退格直接删尾字、左 Shift 原样上屏英文；
-- 2. 可选语句流（rime_ice_fluency + fluency_editor）：
--    - 缓冲末尾已确认词后按 BackSpace：直接将已确认词删掉最后 1 个汉字并上屏（解决语句流下无法「打词删字」的痛点）
--    - 已有确认中文词时按左 Shift：自动先把已确认中文上屏再切英文（防止中文被 commit_code 退化回纯拼音）
-- 3. 两种模式下句尾连敲 '' 均可合并当前未上屏整段触发 AI。

local M = {}

local kRejected = 0
local kAccepted = 1
local kNoop = 2
local IS_WINDOWS = (package.config:sub(1, 1) == "\\")
local SEP = IS_WINDOWS and "\\" or "/"

local function get_user_dir()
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

local function json_escape(s)
    if not s then return "" end
    return (s:gsub("\\", "\\\\")
             :gsub('"', '\\"')
             :gsub("\n", "\\n")
             :gsub("\r", "\\r")
             :gsub("\t", "\\t"))
end

local function is_privacy_safe(raw, text)
    if not raw or not text then return false end
    if #raw < 6 or #text < 4 then return false end
    if raw:find("%d%d%d%d%d%d") or text:find("%d%d%d%d%d%d") then return false end
    if text:find("sk%-[A-Za-z0-9]") or text:find("ghp_[A-Za-z0-9]") or text:find("AKIA[A-Z0-9]") then return false end
    if text:find("https?://") or text:find("^[A-Za-z0-9._%%+-]+@[A-Za-z0-9.-]+%.[A-Za-z]+$") then return false end
    return true
end

local function append_sft_event(env, ev_type, mode, raw, draft, target)
    if not env.sft_log_path then return end
    local f = io.open(env.sft_log_path, "ab")
    if not f then return end
    local line = string.format(
        '{"ts":%d,"event":"%s","mode":"%s","raw":"%s","draft":"%s","target":"%s"}\n',
        os.time(),
        json_escape(ev_type),
        json_escape(mode),
        json_escape(raw),
        json_escape(draft or ""),
        json_escape(target)
    )
    f:write(line)
    f:close()
end

local INITIALS = {
    "zh", "ch", "sh", "b", "p", "m", "f", "d", "t", "n", "l",
    "g", "k", "h", "j", "q", "x", "r", "z", "c", "s", "y", "w", ""
}
local FINALS = {
    "iang", "iong", "uang", "ang", "eng", "ing", "ong", "iao", "ian", "uai", "uan",
    "ai", "ei", "ui", "ao", "ou", "iu", "ie", "ue", "ve", "er", "an", "en", "in", "un", "vn",
    "ia", "ua", "uo", "a", "o", "e", "i", "u", "v"
}
local STD_PY = {}
for _, ini in ipairs(INITIALS) do
    for _, fin in ipairs(FINALS) do
        local s = ini .. fin
        if #s >= 2 then
            STD_PY[s] = true
            STD_PY[s:gsub("v", "u")] = true
        end
    end
end

-- 判断当前小写输入是否可完全拆成标准双字母以上汉语拼音（例如 haode=hao+de 为 true，而 config / main / readme 为 false）
local function is_pure_chinese_pinyin(s)
    if not s or #s < 2 or not s:match("^[a-z]+$") then
        return false
    end
    local n = #s
    local ok = { [1] = true }
    for i = 1, n do
        if ok[i] then
            for len = 2, math.min(6, n - i + 1) do
                if STD_PY[s:sub(i, i + len - 1)] then
                    ok[i + len] = true
                end
            end
        end
    end
    return ok[n + 1] == true
end

local function drop_last_utf8_char(s)
    if not s or #s == 0 then return "" end
    local off = utf8.offset(s, -1)
    if not off or off <= 1 then return "" end
    return s:sub(1, off - 1)
end

local function get_naive_first_draft(env, raw)
    if not env.py_translator then return "" end
    local clean = raw:gsub("'", "")
    local out = {}
    local pos = 1
    local guard = 0
    while pos <= #clean and guard < 32 do
        guard = guard + 1
        local ch = clean:sub(pos, pos)
        if ch == "," then
            table.insert(out, "，")
            pos = pos + 1
        elseif ch == ";" then
            table.insert(out, "；")
            pos = pos + 1
        else
            local num_s, num_e = clean:find("^%d+", pos)
            if num_s then
                table.insert(out, clean:sub(num_s, num_e))
                pos = num_e + 1
            else
                local a_s, a_e = clean:find("^[A-Za-z]+", pos)
                local sub = a_s and clean:sub(a_s, a_e) or clean:sub(pos)
                local ok, xlation = pcall(function()
                    local seg = Segment(0, #sub)
                    seg.tags = Set({"abc"})
                    return env.py_translator:query(sub, seg)
                end)
                local best, consumed = nil, 0
                if ok and xlation then
                    for cand in xlation:iter() do
                        best = cand.text
                        consumed = cand._end - cand.start
                        break
                    end
                end
                if best and consumed > 0 then
                    table.insert(out, best)
                    pos = pos + consumed
                else
                    table.insert(out, clean:sub(pos, pos))
                    pos = pos + 1
                end
            end
        end
    end
    return table.concat(out, "")
end

function M.init(env)
    local user_dir = get_user_dir()
    env.sft_log_path = table.concat({user_dir, "ai_engine", "sft_dataset", "raw_events.jsonl"}, SEP)
    env.is_fluency_schema = (env.engine.schema.schema_id == "rime_ice_fluency")
    env.last_raw = ""
    env.last_ai_attempt = nil
    env.sample_counter = 0

    local ok, tr = pcall(Component.Translator, env.engine, "translator", "script_translator")
    if ok and tr then
        env.py_translator = tr
    end

    env.commit_conn = env.engine.context.commit_notifier:connect(function(ctx)
        local committed = ctx:get_commit_text() or ""
        local raw = (#(ctx.input or "") > 0) and ctx.input or env.last_raw
        env.last_raw = ""
        if #committed == 0 or #raw == 0 then return end

        local base_raw, suffix = raw:match("^([A-Za-z][A-Za-z0-9'_,;-]-)''(|fy|sh|ai)$")
        if base_raw and suffix ~= nil then
            local norm_mode = (suffix == "") and "@" or suffix
            if not committed:find("^⏳") and not committed:find("^⚠️") and not committed:find("^💡") and is_privacy_safe(base_raw, committed) then
                local draft = ctx:get_property("ai_last_computed_draft") or ""
                append_sft_event(env, "ai_accepted", norm_mode, base_raw, draft, committed)
            end
            env.last_ai_attempt = nil
            return
        end

        if env.last_ai_attempt and (os.time() - env.last_ai_attempt.ts <= 20) then
            local prev = env.last_ai_attempt
            env.last_ai_attempt = nil
            if is_privacy_safe(prev.raw, committed) and committed ~= prev.raw then
                append_sft_event(env, "ai_rejected_followup", prev.mode, prev.raw, prev.draft, committed)
                return
            end
        end

        if not raw:find("''", 1, true) and raw:match("^[A-Za-z0-9',]+$") and is_privacy_safe(raw, committed) then
            if utf8.len(committed) and utf8.len(committed) >= 4 and committed ~= raw then
                local naive = get_naive_first_draft(env, raw)
                if #naive > 0 and naive ~= committed then
                    append_sft_event(env, "fluency_user_choice", "@", raw, naive, committed)
                elseif #raw >= 16 then
                    env.sample_counter = env.sample_counter + 1
                    if env.sample_counter % 10 == 0 then
                        append_sft_event(env, "fluency_anchor", "@", raw, naive, committed)
                    end
                end
            end
        end
    end)
end

function M.fini(env)
    if env.commit_conn then
        env.commit_conn:disconnect()
        env.commit_conn = nil
    end
end

function M.func(key, env)
    local ctx = env.engine.context
    local kname = key:repr()

    -- 语句流模式下的左 Shift 保护：若缓冲区已有确认好的中文，先将中文上屏再切英文，避免中文变回拼音
    if env.is_fluency_schema and ctx:is_composing() and not ctx:has_menu() then
        if kname == "Shift_L" or kname == "Release+Shift_L" then
            local ok_ct, preview = pcall(function() return ctx:get_commit_text() end)
            if ok_ct and preview and #preview > 0 and preview ~= ctx.input then
                env.engine:commit_text(preview)
                ctx:clear()
                ctx:set_option("ascii_mode", true)
                return kAccepted
            end
        end
    end

    if key:release() then
        return kNoop
    end

    -- 仅在语句流方案（逗号被设为候选列表）下处理空缓冲区的单独逗号
    if not ctx:is_composing() then
        if env.is_fluency_schema and (key.keycode == 44 or kname == "comma") and not key:ctrl() and not key:alt() and not key:super() then
            if not ctx:get_option("ascii_mode") and not ctx:get_option("ascii_punct") then
                env.engine:commit_text("，")
                return kAccepted
            end
        end
        return kNoop
    end

    local inp = ctx.input or ""
    if #inp >= 2 then
        env.last_raw = inp
    end

    -- 智能点号 '.' 分流：
    -- 若正在敲的是非纯拼音英文词或含大写字母（如 config.json / README.md / a.py），按 '.' 直接拼入英文缓冲以便回车整词上屏；
    -- 若正在敲的是标准中文拼音（如 haode.），则放行给原生标点处理器直接上屏「好的。」
    if (key.keycode == 46 or kname == "period") and not key:ctrl() and not key:alt() and not key:super() then
        if inp:match("^[A-Za-z0-9_.-]+$") and (inp:find("[A-Z0-9_.-]") or not is_pure_chinese_pinyin(inp)) then
            ctx:push_input(".")
            return kAccepted
        end
    end

    -- 语句流模式下的「打词删字」支持：当全部音节都已空格选词确认完毕（无未决菜单）时按 BackSpace，
    -- 直接删掉已选结果的最后 1 个汉字并上屏剩余部分，而非将整个词炸回拼音
    if env.is_fluency_schema and kname == "BackSpace" and not ctx:has_menu() and ctx.caret_pos == #inp then
        local ok_ct, preview = pcall(function() return ctx:get_commit_text() end)
        if ok_ct and preview and utf8.len(preview) and utf8.len(preview) >= 2 and preview ~= inp then
            local shortened = drop_last_utf8_char(preview)
            ctx:clear()
            if #shortened > 0 then
                env.engine:commit_text(shortened)
            end
            return kAccepted
        end
    end

    if kname == "Escape" or kname == "BackSpace" then
        local base_raw, suffix = inp:match("^([A-Za-z][A-Za-z0-9'_,;-]-)''(|fy|sh|ai)$")
        if base_raw and suffix ~= nil then
            env.last_ai_attempt = {
                ts = os.time(),
                mode = (suffix == "") and "@" or suffix,
                raw = base_raw,
                draft = ctx:get_property("ai_last_computed_draft") or "",
            }
        end
    end

    -- 双单引号 '' 整段合并触发
    if key.keycode == 39 or kname == "apostrophe" then
        if #inp >= 2 and not inp:find("''[A-Za-z]*$") then
            if inp:sub(-1) == "'" then
                local base_inp = inp:sub(1, -2)
                local saved_prev = ctx:get_property("ai_pending_preview") or ""
                local ok_ct, committed_preview = pcall(function() return ctx:get_commit_text() end)
                if ok_ct and committed_preview then
                    committed_preview = committed_preview:gsub("['‘’]+$", "")
                end
                local best_prev = (#saved_prev > #(committed_preview or "")) and saved_prev or committed_preview
                ctx:clear()
                if best_prev and #best_prev > 0 then
                    ctx:set_property("ai_user_draft", best_prev)
                    ctx:set_property("ai_user_input", base_inp)
                end
                ctx.input = base_inp .. "''"
                return kAccepted
            elseif not ctx:has_menu() then
                local ok_ct, committed_preview = pcall(function() return ctx:get_commit_text() end)
                if ok_ct and committed_preview and #committed_preview > 0 then
                    ctx:set_property("ai_pending_preview", committed_preview)
                end
                ctx.input = inp .. "'"
                return kAccepted
            end
        end
    end

    return kNoop
end

return M
