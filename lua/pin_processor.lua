-- pin_processor.lua — 0/9/8/7/6 固定首选键（拼读双拼本机功能）
-- 固定候选写 pin_candidates.tsv（编码首列 + 位次列: 首选/次选/第三...），
-- 由 pin_filter.lua 按位次全局重排——固定优先，不被候选排序/自动调频打乱。
-- 键位语义（2026-11-21 终版定案；2026-12-07 目标候选改页相对 + 0 键收窄）：
--   目标候选一律相对"当前显示页"计——翻页后按 6-0 = 固定当前页显示的
--   1~5 位（与 1~5 数字选重同页基准）；页内位次不存在 → 吞键不动作。
--   0 = 切换键（仅第 1 页生效）——第 1 页且首选位已有固定 → 解除（清空
--       首选位，不上屏）；其余情况一律固定当前页第 1 位并上屏（第二页
--       按 0 = 固定全量第 6 位，即第二页显示的第 1 位）。
--   9/8/7/6 = 固定（替换）——把当前页第 2/3/4/5 候选固定为首选并上屏，
--       已有固定首选时直接替换（不解除）。
--   次选及以后列仅手动编辑文件，键不触碰。
-- 1-5 不拦截（正常数字选重）。
-- 文件: pin_candidates.tsv（编码<TAB>首选<TAB>次选...；空列 = 该位未固定，
--       行内空列原样保留）；# 注释；临时文件原子替换 + 每日 .bak；
--       已有文件头注释原样保留。

local function get_pin_file()
    return rime_api.get_user_data_dir() .. "\\pin_candidates.tsv"
end

local DEFAULT_HEADER = table.concat({
    "# 固定候选（拼读双拼本机功能）",
    "# 行格式: 编码<TAB>首选<TAB>次选<TAB>第三...（列号 = 候选展示位次，",
    "#   空列 = 该位未固定，行内空列原样保留）",
    "#   目标候选相对当前显示页计：翻页后按 6-0 = 当前页显示的 1~5 位；",
    "#   0 = 切换键：第 1 页且首选位已有固定 → 解除（清空首选列，不上屏）；",
    "#       其余情况固定当前页第 1 位并上屏（第二页按 0 = 全量第 6 位）",
    "#   9/8/7/6 = 固定（替换）当前页第 2/3/4/5 候选为首选并上屏",
    "#   次选及以后列仅手动编辑；pin_filter.lua 按位次重排（列词提到对应",
    "#   位次，空位原序补位），并给固定词 comment 追加 📌。固定优先于",
    "#   自动调频。# 注释; 删本文件 = 功能休眠。",
}, "\n") .. "\n"

local function read_all(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

local function backup_once(path)
    local bak = path .. ".bak-" .. os.date("%Y%m%d")
    local f = io.open(bak, "r")
    if f then f:close(); return end
    local s = read_all(path)
    if not s then return end
    local out = io.open(bak, "w")
    if out then out:write(s); out:close() end
end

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

-- 全量读 → rows{code={列...（""=空位）}} + order{code 序} + header（原文件头注释）
local function load_all(path)
    local rows, order, header = {}, {}, {}
    local text = read_all(path)
    if not text then return rows, order, table.concat(DEFAULT_HEADER) end
    local in_header = true
    for line in text:gmatch("([^\n]*)\n") do
        if line ~= "" then
            if line:sub(1, 1) == "#" and in_header then
                header[#header + 1] = line
            else
                in_header = false
                local cols = split_tabs(line)
                if #cols >= 1 and cols[1] ~= "" and not rows[cols[1]] then
                    local code = table.remove(cols, 1)
                    rows[code] = cols
                    order[#order + 1] = code
                end
            end
        end
    end
    return rows, order, table.concat(header, "\n") .. "\n"
end

-- 全量写（行尾空列裁掉；临时文件原子替换 + rename 失败兜底直写）
local function save_all(path, header, rows, order)
    local parts = { header }
    for _, code in ipairs(order) do
        local cols = rows[code]
        if cols then
            while #cols > 0 and cols[#cols] == "" do
                cols[#cols] = nil
            end
            if #cols > 0 then
                parts[#parts + 1] = code .. "\t" .. table.concat(cols, "\t")
            end
        end
    end
    local body = table.concat(parts, "\n") .. "\n"
    local tmp = path .. ".tmp"
    local f = io.open(tmp, "w")
    if not f then return end
    f:write(body)
    f:close()
    os.remove(path)
    local ok = os.rename(tmp, path)
    if not ok then
        local g = io.open(path, "w")
        if g then g:write(body); g:close() end
        os.remove(tmp)
    end
end

-- 解除固定首选：清空首选位（次选及以后列原位保留，手动列不被动）；
-- 行内全空则删行。不上屏。
local function unpin_first(path, input)
    local rows, order, header = load_all(path)
    local row = rows[input]
    if not (row and row[1] and row[1] ~= "") then
        return false
    end
    row[1] = ""
    local any = false
    for _, w in ipairs(row) do
        if w ~= "" then any = true end
    end
    if not any then
        rows[input] = nil
        for i, c in ipairs(order) do
            if c == input then table.remove(order, i); break end
        end
    end
    save_all(path, header, rows, order)
    return true
end

-- 当前显示页起始绝对索引（与 selector 数字选重同式）：
-- page_start = ⌊selected_index/页大小⌋×页大小（翻页键 = 高亮整页移动，
-- selected_index 所在页即当前显示页）
local function page_start_idx(ctx, env, seg)
    local ps = env.engine.schema.config:get_int("menu/page_size")
    if not ps or ps < 1 then ps = 5 end
    local sel = seg.selected_index or 0
    if sel < 0 then sel = 0 end
    return math.floor(sel / ps) * ps
end

-- 固定（替换）当前显示页第 n 候选为首选并上屏该候选（2026-12-07 页相对）
local function pin_and_commit(ctx, env, input, n)
    local seg = ctx.composition:back()
    if not seg then return 2 end
    local abs_idx = page_start_idx(ctx, env, seg) + (n - 1)
    -- 存在核验：highlight 会把越界索引夹到全量候选末尾——夹后位置 ≠ 目标
    -- = 当前页第 n 位不存在 → 还原高亮、吞键不动作（不夹位误固定别的词）
    local before = seg.selected_index or 0
    ctx:highlight(abs_idx)
    if (seg.selected_index or 0) ~= abs_idx then
        ctx:highlight(before)
        return 1
    end
    local cand = ctx:get_selected_candidate()
    if not cand then return 2 end

    local path = get_pin_file()
    local rows, order, header = load_all(path)
    backup_once(path)
    local row = rows[input]
    if not row then
        row = {}
        rows[input] = row
        order[#order + 1] = input
    end
    row[1] = cand.text  -- 始终写首选位（替换已有固定）
    save_all(path, header, rows, order)

    -- 上屏走标准确认路径：用户词学习、commit_history 与正常数字选重
    -- 完全一致（Context 没有 commit_text，必须 confirm_current_selection）
    ctx:confirm_current_selection()
    return 1
end

local function processor(key_event, env)
    if key_event:release() then return 2 end

    -- 0→1, 9→2, 8→3, 7→4, 6→5（当前显示位次）
    local rep = key_event:repr()
    local n = ({ ["0"] = 1, ["9"] = 2, ["8"] = 3, ["7"] = 4, ["6"] = 5 })[rep]
    if not n then return 2 end

    local ctx = env.engine.context
    if not ctx:has_menu() then return 2 end
    local seg = ctx.composition:back()
    if not seg then return 2 end
    local input = ctx.input
    if input == "" then return 2 end

    if rep == "0" then
        -- 0 = 切换键（2026-12-07 收窄）：仅"第 1 页 + 首选位已有固定"才解除
        -- （不上屏）；其余一律固定当前页第 1 位并上屏（第二页按 0 = 固定
        -- 全量第 6 位，即第二页显示的第 1 位）
        if page_start_idx(ctx, env, seg) == 0 then
            local rows = load_all(get_pin_file())
            local row = rows[input]
            if row and row[1] and row[1] ~= "" then
                unpin_first(get_pin_file(), input)
                return 1
            end
        end
        return pin_and_commit(ctx, env, input, 1)
    end

    -- 9/8/7/6 = 固定（替换）显示第 2~5 候选为首选并上屏
    return pin_and_commit(ctx, env, input, n)
end

return processor
