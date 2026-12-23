-- 语句流整段 AI 缓冲区合并处理器 + 无感隐私安全 SFT 训练语料采集器（跨平台 Windows / macOS / Linux）

local M = {}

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
    if key:release() then
        return kNoop
    end

    local ctx = env.engine.context
    local kname = key:repr()

    if not ctx:is_composing() then
        if (key.keycode == 44 or kname == "comma") and not key:ctrl() and not key:alt() and not key:super() then
            if not ctx:get_option("ascii_mode") and not ctx:get_option("ascii_punct") then
                env.engine:commit_text("，")
                return 1
            end
        end
        return kNoop
    end

    local inp = ctx.input or ""
    if #inp >= 2 then
        env.last_raw = inp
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
                return 1
            elseif not ctx:has_menu() then
                local ok_ct, committed_preview = pcall(function() return ctx:get_commit_text() end)
                if ok_ct and committed_preview and #committed_preview > 0 then
                    ctx:set_property("ai_pending_preview", committed_preview)
                end
                ctx.input = inp .. "'"
                return 1
            end
        end
    end

    return kNoop
end

return M
