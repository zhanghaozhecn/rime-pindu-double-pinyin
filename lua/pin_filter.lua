-- pin_filter.lua — 固定候选全局重排（拼读双拼）
-- 2026-11-21 定案：固定候选为独立的位次表方案（自 LLM 词码对修正解耦）——
-- 本 filter 读 pin_candidates.tsv（编码<TAB>首选<TAB>次选<TAB>第三...，
-- 列号 = 候选展示位次，空列 = 该位未固定），把当前输入码命中的列词提到
-- 对应位次（不在流中的列词跳过、空位由未固定候选按原序补齐），并给固定词
-- comment 追加 📌。文件缺失或码未命中 → 原样透传（零配置可用）。本机部署
-- 中置于 llm_filter 之后 → 固定优先于 LLM 重排。写入方 = pin_processor.lua
-- 的 0/9/8/7/6 键（目标相对当前显示页，2026-12-07 改页相对；只写首选列）；
-- 次选及以后列仅手动编辑。不注入候选流中不存在的词。

local PIN_EMOJI = "📌"

-- 按 TAB 切分（保留空列——位次语义不允许吞空档）
local function split_tabs(line)
    local cols = {}
    local pos = 1
    while true do
        local t = line:find("\t", pos, true)
        if not t then
            cols[#cols + 1] = line:sub(pos)
            break
        end
        cols[#cols + 1] = line:sub(pos, t - 1)
        pos = t + 1
    end
    return cols
end

local function load_pins()
    local ok, ud = pcall(function() return rime_api.get_user_data_dir() end)
    if not ok or type(ud) ~= "string" or ud == "" then return nil end
    local f = io.open(ud .. "\\pin_candidates.tsv", "r")
    if not f then return nil end
    local map = {}
    for line in f:lines() do
        line = line:gsub("\r$", "")
        if line ~= "" and line:sub(1, 1) ~= "#" then
            local cols = split_tabs(line)
            if #cols >= 2 then
                local code = table.remove(cols, 1)
                map[code] = cols
            end
        end
    end
    f:close()
    return map
end

local function filter(translation, env)
    local pins = load_pins()
    local input = env.engine.context.input
    local row = pins and pins[input] or nil
    if not row or #row == 0 then
        for cand in translation:iter() do yield(cand) end
        return
    end

    -- 收集当前候选流（uniquifier 已去重；同文本取首个）
    local cands = {}
    for cand in translation:iter() do cands[#cands + 1] = cand end

    -- 位次固定：row[i] 非空时其词放到第 i 位并追加 📌（不在流中 → 该位
    -- 留给补位逻辑；空列（""）天然不命中任何候选）
    local out, used = {}, {}
    for i = 1, #row do
        if row[i] ~= "" then
            for _, c in ipairs(cands) do
                if not used[c.text] and c.text == row[i] then
                    used[c.text] = true
                    out[i] = ShadowCandidate(c, c.type, c.text,
                        c.comment ~= "" and (c.comment .. " " .. PIN_EMOJI)
                            or PIN_EMOJI, true)
                    break
                end
            end
        end
    end
    -- 未固定候选按原序补空位
    local pos = 1
    for _, c in ipairs(cands) do
        if not used[c.text] then
            while out[pos] do pos = pos + 1 end
            out[pos] = c
        end
    end
    for i = 1, #cands do
        if out[i] then yield(out[i]) end
    end
end

return filter
