-- heatmap_view.lua
-- 「阅读热力图」独立视图 —— 全屏一页。
--
-- 版面（自上而下，六段 + 折线 + 页尾）：
--   1. 顶栏：<< 返回 / 居中标题 / 通栏细线
--   2. 四个大数字：总时长 · 活跃率 · 连续阅读 · 单日最长
--   3. 区间导航：< 2026-05-04 ~ 2026-11-01 · 近26周 >
--   4. 网格：周（列）× 7 天（行），起始日对齐周一；下面紧跟图例（含真实阈值）
--   5. 折线：每周总时长 · 本段 vs 前 N 周（Blitbuffer 没有画线 API，这里逐列画）
--   6. 书目小结（紧跟折线，灰色小字）
--   +. 页尾：每日一句（按日取，同一天不变）
--
-- 为什么是「折线 + 名句」而不是别的：日历管单月、阅读报告管周/月/年、阅读分析管
-- 年度与纪录，四个视图里没人回答「这半年比之前几个月怎么样」——折线补的就是这个；
-- 名句放在最后收口，只占 70 逻辑像素，不影响数据阅读。
--
-- 所有尺寸都用 Screen:scaleBySize 参数化：758×1024（Kobo Aura）、1072×1448
-- （Kindle Voyage / Paperwhite 3）、1264×1680（Kobo Libra 2）同一份代码自适应，
-- 行距/折线高度按剩余空间收缩，不做两套布局。
--
-- 注意：绝不能用 `_` 当循环变量，会遮蔽上面的 gettext。

local Blitbuffer     = require("ffi/blitbuffer")
local Device         = require("device")
local Font           = require("ui/font")
local Geom           = require("ui/geometry")
local GestureRange   = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local Quotes         = require("reading_quotes")
local Screen         = Device.screen
local StatsDb        = require("stats_db")
local TextWidget     = require("ui/widget/textwidget")
local UIManager      = require("ui/uimanager")
local Widget         = require("ui/widget/widget")
local logger         = require("logger")
local _              = require("gettext")

local SECS_DAY = 86400
local WHITE    = Blitbuffer.COLOR_WHITE
local BLACK    = Blitbuffer.COLOR_BLACK

-- 字体：用 fontmap 别名，才能跟随系统 UI 字体设置
local FONT_BOLD = "tfont"
local FONT_REG  = "cfont"

-- ============================================================
-- 跨度固定 26 周（设置项已删除，不再读写 G_reader_settings）
-- ============================================================

local WEEKS_FIXED = 26

-- ============================================================
-- 颜色：inkstain 的 5 级灰阶 + 本次新增的线条灰
-- ============================================================

local function makeGray(v)
    local c
    if Blitbuffer.Color8 then
        local ok
        ok, c = pcall(Blitbuffer.Color8, v)
        if ok and c then return c end
    end
    if Blitbuffer.ColorRGB32 then
        local ok
        ok, c = pcall(Blitbuffer.ColorRGB32, v, v, v, 0xFF)
        if ok and c then return c end
    end
    return nil
end

-- inkstain 的 HEATMAP_LEVEL_GRAY 是「黑度」{0.16, 0.34, 0.52, 0.70, 0.90}，
-- 取值时用的是 [level + 1]，而 level 0 已提前返回白色 —— 所以实际生效的是
-- 0.34 / 0.52 / 0.70 / 0.90。这里换算成 0~255 亮度（值越小越黑）。
local HM_LEVEL_V = { [1] = 168, [2] = 122, [3] = 76, [4] = 25 }
local HM_FILL = {}
for _i = 1, 4 do
    HM_FILL[_i] = makeGray(HM_LEVEL_V[_i])
              or (_i <= 2 and (Blitbuffer.COLOR_GRAY_4 or Blitbuffer.COLOR_GRAY_3))
              or (Blitbuffer.COLOR_GRAY_1 or Blitbuffer.COLOR_GRAY_2)
              or BLACK
end

-- 无阅读的格子：GitHub 是浅灰实心、没有边框（182 个方框描边连起来像棋盘噪点）。
local C_EMPTY = makeGray(240) or Blitbuffer.COLOR_LIGHT_GRAY or WHITE
local C_HAIR  = makeGray(118) or Blitbuffer.COLOR_GRAY   or BLACK
local C_FAINT = makeGray(170) or Blitbuffer.COLOR_LIGHT_GRAY or BLACK
local C_PREV  = makeGray(190) or Blitbuffer.COLOR_LIGHT_GRAY or BLACK
local C_AXIS  = makeGray(140) or Blitbuffer.COLOR_GRAY   or BLACK
-- 文字色只用设备自带常量：renderText 对颜色对象类型敏感，
-- 自己造的 Color8 在 RGB32 机型上可能不吃。次要文字用系统深灰。
local C_TEXT  = BLACK
local C_DIM   = Blitbuffer.COLOR_DARK_GRAY or makeGray(120) or BLACK

-- ============================================================
-- 数据库：按天聚合阅读秒数 / 书目统计
-- ============================================================

local DB_TAG = "HEATMAP"

local function dbOpen()
    return StatsDb.open(DB_TAG)
end

local function dbQuery(conn, sql)
    return StatsDb.exec(conn, sql, DB_TAG)
end

-- 返回 { ["2026-09-19"] = seconds }
local function queryDailyRange(conn, start_ts, end_ts)
    if not conn then return {} end
    local sql = string.format([[
        SELECT strftime('%%Y-%%m-%%d', start_time, 'unixepoch', 'localtime') AS ds,
               sum(duration) AS dur
        FROM page_stat
        WHERE start_time >= %d AND start_time < %d
        GROUP BY ds;
    ]], start_ts, end_ts)
    local res = dbQuery(conn, sql)
    local daily = {}
    if res and type(res[1]) == "table" then
        for i = 1, #res[1] do
            local ds   = res[1][i]
            local secs = tonumber(res[2] and res[2][i]) or 0
            if ds and ds ~= "" then
                daily[ds] = (daily[ds] or 0) + secs
            end
        end
    end
    return daily
end

-- 书目小结：区间内读过的书数 + 换书次数。
-- 换书次数按天算：相邻两天读的书集合不同 → +1（跨天换书），
-- 同一天里读了 n 本 → +(n-1)（同日换书）；同一本书连着读不算。
-- 只用一条 GROUP BY 查询，不逐行扫 page_stat。
local function queryBookStats(conn, start_ts, end_ts)
    if not conn then return 0, 0 end
    local sql = string.format([[
        SELECT strftime('%%Y-%%m-%%d', start_time, 'unixepoch', 'localtime') AS ds,
               id_book
        FROM page_stat
        WHERE start_time >= %d AND start_time < %d
        GROUP BY ds, id_book
        ORDER BY ds, id_book;
    ]], start_ts, end_ts)
    local res = dbQuery(conn, sql)
    if not res or type(res[1]) ~= "table" then return 0, 0 end
    local books = {}
    local switches, cur_ds, cur_set, prev_set = 0, nil, nil, nil
    local function settle()
        if not cur_set then return end
        if prev_set then
            local same = true
            for b in pairs(cur_set) do if not prev_set[b] then same = false break end end
            if same then
                for b in pairs(prev_set) do if not cur_set[b] then same = false break end end
            end
            if not same then switches = switches + 1 end
        end
        local n = 0
        for _b in pairs(cur_set) do n = n + 1 end
        if n > 1 then switches = switches + (n - 1) end
        prev_set = cur_set
    end
    for i = 1, #res[1] do
        local ds = res[1][i]
        if ds and ds ~= "" then
            local bid = tostring(res[2] and res[2][i])
            books[bid] = true
            if ds ~= cur_ds then
                settle()
                cur_ds, cur_set = ds, {}
            end
            cur_set[bid] = true
        end
    end
    settle()
    local nb = 0
    for _k in pairs(books) do nb = nb + 1 end
    return nb, switches
end

-- ============================================================
-- 时间区间：以周对齐，offset = 0 表示「最近 N 周」
-- ============================================================

local function midnight(ts)
    local ok, t = pcall(os.date, "*t", ts or os.time())
    if not ok or type(t) ~= "table" then return os.time() end
    t.hour, t.min, t.sec = 0, 0, 0
    local ok2, r = pcall(os.time, t)
    return (ok2 and r) or os.time()
end

-- 0 = 周一 ... 6 = 周日
local function mondayIndex(ts)
    local wday = tonumber(os.date("%w", ts)) or 1  -- 0=周日, 1=周一 ... 6=周六
    return (wday == 0) and 6 or (wday - 1)
end

-- 返回 [start_ts, end_ts)，两端都是周一 00:00
local function periodRange(weeks, offset)
    offset = offset or 0
    local today  = midnight(os.time())
    -- 本周日 24:00 == 下周一 00:00
    local end_ts = today + (7 - mondayIndex(today)) * SECS_DAY
    end_ts = end_ts + offset * weeks * 7 * SECS_DAY
    local start_ts = end_ts - weeks * 7 * SECS_DAY
    return start_ts, end_ts
end

-- ============================================================
-- 分级：五分位（quintile）等分
-- ============================================================
-- 以前沿用 inkstain 的「p90 归一化后再按 25/50/75% 切」，问题是有记录的
-- 日子分布一偏（大多数天都在低位），p90 会被抬高，四档里两三档几乎没有
-- 天数，整片格子就挤在同一级灰上，看着像一块平板。
-- 现在改成：把「有记录的日子」按 20/40/60/80% 切四刀，四档天数大致相当，
-- 深浅才拉得开。0 天的格子仍是浅灰实心，不参与分档。
-- 返回：第 4 刀（最大档下限）与四刀阈值表，后者给图例标真实分钟数用。

local function computeLevels(day_list)
    local sorted = {}
    for _i, d in ipairs(day_list) do
        if d.seconds > 0 then sorted[#sorted + 1] = d.seconds end
    end
    table.sort(sorted)

    local n = #sorted
    local cuts = { 0, 0, 0, 0 }
    for i = 1, 4 do
        if n > 0 then
            local idx = math.floor(n * i * 0.2)
            if idx < 1 then idx = 1 end
            if idx > n then idx = n end
            cuts[i] = sorted[idx]
        end
    end
    -- 同值扎堆时会把某档压空，保证阈值单调不减，避免高档比低档还低
    for i = 2, 4 do
        if cuts[i] < cuts[i - 1] then cuts[i] = cuts[i - 1] end
    end

    for _i, d in ipairs(day_list) do
        if d.seconds <= 0 then
            d.level = 0
        elseif d.seconds <= cuts[1] then
            d.level = 1
        elseif d.seconds <= cuts[2] then
            d.level = 2
        elseif d.seconds <= cuts[3] then
            d.level = 3
        else
            d.level = 4
        end
    end
    return cuts[4], cuts
end

-- ============================================================
-- 文案格式化
-- ============================================================

local function fmtDuration(secs)
    secs = math.floor(tonumber(secs) or 0)
    if secs < 0 then secs = 0 end
    local h = math.floor(secs / 3600)
    local m = math.floor((secs % 3600) / 60)
    if h > 0 then return string.format(_("%d小时%d分"), h, m) end
    if m > 0 then return string.format(_("%d分钟"), m) end
    return string.format(_("%d秒"), secs)
end

-- 图例用的短写法：44分 / 1时 / 1.5时（每段自己带单位，外面不再统一拼「时」）
local function fmtShort(secs)
    if secs < 3600 then
        return string.format(_("%d分"), math.max(1, math.floor(secs / 60 + 0.5)))
    end
    local h = secs / 3600
    if h == math.floor(h) then
        return string.format(_("%d时"), h)
    end
    return string.format(_("%.1f时"), h)
end

local function bandsText(cuts)
    -- cuts 恒为 4 项、末项是最高一档的上界；它 <= 0 说明整段没有阅读记录，图例就不写档位。
    -- （这里不能改成 #cuts >= 3：那样恒真，没数据时会印出「≤0分」。）
    if not cuts or (cuts[4] or 0) <= 0 then return "" end
    local v = {}
    for i = 1, 3 do v[i] = fmtShort(cuts[i] or 0) end
    return string.format("≤%s    %s–%s    %s–%s    ＞%s", v[1], v[1], v[2], v[2], v[3], v[3])
end

local function fmtDate(ts)
    local ok, s = pcall(os.date, "%Y-%m-%d", ts)
    return (ok and s) or ""
end

-- ============================================================
-- 文本折行（中文逐字断行，超出行数用省略号收尾）
-- ============================================================

local function splitUtf8(s)
    local t = {}
    for ch in tostring(s):gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        t[#t + 1] = ch
    end
    return t
end

local function charWidth(ch, full_w)
    local b = ch:byte(1)
    if b and b < 128 then return math.floor(full_w * 0.55 + 0.5) end
    return full_w
end

local function wrapText(s, full_w, max_w, max_lines)
    local chars = splitUtf8(s)
    local lines, cur, cur_w = {}, {}, 0
    for i = 1, #chars do
        local ch = chars[i]
        local cw = charWidth(ch, full_w)
        if cur_w + cw > max_w and #cur > 0 then
            lines[#lines + 1] = table.concat(cur)
            if #lines >= max_lines - 1 then
                -- 已经用到最后一行：剩下的全塞进来。
                -- 只有真的放不下才截断加省略号，否则整句能读完就别画「…」。
                local rest, rest_w = "", 0
                for j = i, #chars do
                    rest = rest .. chars[j]
                    rest_w = rest_w + charWidth(chars[j], full_w)
                end
                if rest_w <= max_w then
                    lines[#lines + 1] = rest
                else
                    local rchars = splitUtf8(rest)
                    local keep, w2 = "", 0
                    for j = 1, #rchars do
                        local cw2 = charWidth(rchars[j], full_w)
                        if w2 + cw2 > max_w - full_w then break end
                        keep = keep .. rchars[j]
                        w2 = w2 + cw2
                    end
                    lines[#lines + 1] = keep .. "…"
                end
                return lines
            end
            cur, cur_w = {}, 0
        end
        cur[#cur + 1] = ch
        cur_w = cur_w + cw
    end
    if #cur > 0 then lines[#lines + 1] = table.concat(cur) end
    return lines
end

-- ============================================================
-- 画布控件：整页自己画（顶栏线、格子、折线、文字）
-- ============================================================

local HeatView = Widget:extend{ dimen = nil }

function HeatView:init()
    self.dimen  = Geom:new{ w = Screen:getWidth(), h = Screen:getHeight() }
    self.rects  = {}   -- { x, y, w, h, color }
    self.texts  = {}   -- { w = TextWidget, x, y, wsize = {w,h} }
    self.polys  = {}   -- { pts = {{x,y},...}, thick =, color =, dash_on =, dash_off = }
end

function HeatView:addRect(x, y, w, h, color)
    self.rects[#self.rects + 1] = { x = math.floor(x), y = math.floor(y),
        w = math.max(1, math.floor(w)), h = math.max(1, math.floor(h)), color = color }
end

-- 折线：Blitbuffer 没有 drawLine，按列算 y 画竖条（450*2 次 paintRect，一次性开销可忽略）
local function paintPoly(bb, ox, oy, pts, thick, color, dash_on, dash_off)
    local period = nil
    if dash_on then period = dash_on + (dash_off or dash_on) end
    for i = 1, #pts - 1 do
        local a, b = pts[i], pts[i + 1]
        local x0, y0, x1, y1 = a[1], a[2], b[1], b[2]
        if x1 < x0 then x0, y0, x1, y1 = x1, y1, x0, y0 end
        local dx = x1 - x0
        if dx < 1 then dx = 1 end
        local prev_y = y0
        for px = math.floor(x0), math.ceil(x1) do
            local t  = (px - x0) / dx
            local py = y0 + (y1 - y0) * t
            local skip = period and ((px % period) >= dash_on)
            if not skip then
                -- 只画当前列一个点的话，陡坡处相邻两列落差大于线宽，线会断成虚线点；
                -- 每列把它和上一列之间的竖直区间一起填掉，斜线才连得起来。
                local top, bot = prev_y, py
                if bot < top then top, bot = bot, top end
                bb:paintRect(ox + px, oy + math.floor(top), 1,
                    math.max(thick, math.floor(bot - top) + thick), color)
            end
            prev_y = py
        end
    end
end

-- 整页垂直居中：画完统一平移，比给每段预留余量靠谱（余量会随字号/内容变化）
function HeatView:centerVertical(top, bottom)
    local miny, maxy = nil, nil
    local function take(y0, y1)
        if not miny or y0 < miny then miny = y0 end
        if not maxy or y1 > maxy then maxy = y1 end
    end
    for _i = 1, #self.rects do
        local r = self.rects[_i]
        take(r.y, r.y + r.h)
    end
    for _i = 1, #self.polys do
        local pts = self.polys[_i].pts
        for j = 1, #pts do take(pts[j][2], pts[j][2]) end
    end
    for _i = 1, #self.texts do
        local t = self.texts[_i]
        take(t.y, t.y + t.wsize.h)
    end
    if not miny then return end
    local dy = math.floor(((bottom - maxy) - (miny - top)) / 2)
    if dy <= 0 then return end
    for _i = 1, #self.rects do self.rects[_i].y = self.rects[_i].y + dy end
    for _i = 1, #self.polys do
        local pts = self.polys[_i].pts
        for j = 1, #pts do pts[j][2] = pts[j][2] + dy end
    end
    for _i = 1, #self.texts do self.texts[_i].y = self.texts[_i].y + dy end
    return dy   -- 调用方要把命中区一起平移（否则画的和点的不在一处）
end

function HeatView:paintTo(bb, x, y)
    bb:paintRect(x, y, self.dimen.w, self.dimen.h, WHITE)
    for _i = 1, #self.rects do
        local r = self.rects[_i]
        bb:paintRect(x + r.x, y + r.y, r.w, r.h, r.color)
    end
    for _i = 1, #self.polys do
        local p = self.polys[_i]
        paintPoly(bb, x, y, p.pts, p.thick, p.color, p.dash_on, p.dash_off)
    end
    for _i = 1, #self.texts do
        local t = self.texts[_i]
        t.w:paintTo(bb, x + t.x, y + t.y)
    end
end

-- ============================================================
-- 窗口
-- ============================================================

local HeatmapWindow = InputContainer:extend{ modal = true, name = "heatmap_window" }

function HeatmapWindow:init()
    -- 必须给实例自己的表：直接用继承来的会改到 InputContainer 的类表（污染全局）
    self.ges_events = {}
    self.key_events = {}
    self._nav_zones = nil
    if self._offset == nil then self._offset = 0 end
    if self._weeks  == nil then self._weeks = WEEKS_FIXED end

    if Device:hasKeys() then
        local any_group = Device.input and Device.input.group and Device.input.group.Any
        if any_group then
            self.key_events.AnyKeyPressed = { { any_group } }
        end
    end
    if Device:isTouchDevice() then
        local function rng() return Screen:getSize() end
        self.ges_events.Swipe = { GestureRange:new { ges = "swipe", range = rng } }
        self.ges_events.Tap = { GestureRange:new { ges = "tap", range = rng } }
        self.ges_events.MultiSwipe = { GestureRange:new { ges = "multiswipe", range = rng } }
    end

    self:_build()
end

-- 翻页：整段位移（不重叠），不允许翻到未来
function HeatmapWindow:_switchTo(offset)
    if offset > 0 then offset = 0 end
    if offset == (self._offset or 0) then return end   -- 已经在最近一段，点是空操作
    UIManager:close(self)
    UIManager:show(HeatmapWindow:new { _offset = offset, _weeks = self._weeks }, "ui")
end

function HeatmapWindow:_prev() self:_switchTo((self._offset or 0) - 1) end
function HeatmapWindow:_next() self:_switchTo((self._offset or 0) + 1) end

function HeatmapWindow:_build()
    local SB = function(v) return Screen:scaleBySize(v) end

    local weeks  = self._weeks or 26
    local offset = self._offset or 0

    local W, H  = Screen:getWidth(), Screen:getHeight()
    local view  = HeatView:new()

    -- ---- 字体 ----
    -- 顶栏跟阅读报告 / 日历阅读统计一个规格：粗体 22，「<< 返回」+ 居中标题
    local face_hdr   = Font:getFace(FONT_BOLD, 22)
    local face_lab   = Font:getFace(FONT_REG, 14)
    local face_nav   = Font:getFace(FONT_REG, 16)
    local face_small = Font:getFace(FONT_REG, 14)
    local face_tiny  = Font:getFace(FONT_REG, 12)
    local face_quote = Font:getFace(FONT_REG, 16)

    -- ---- 版面常量（逻辑像素，全部经 scaleBySize）----
    local PAD      = SB(14)
    local HDR_H    = SB(50)
    local KPI_H    = SB(82)
    local NAV_H    = SB(40)
    local LEG_H    = SB(24)
    local CAP_H    = SB(22)
    local STATS_H  = SB(20)
    local QUOTE_H  = SB(64)
    local MONTH_H  = SB(14)
    local MONTH_GAP= SB(4)
    local GAP      = SB(2)
    local WD_W     = SB(16)
    local GAP_MIN, GAP_MAX = SB(9), SB(26)

    local inner_w = W - PAD * 2
    local avail_h = H - PAD * 2
    local avail_bottom = H - PAD

    -- ---- 取数 ----
    local start_ts, end_ts = periodRange(weeks, offset)
    -- 对照段 = 本段之前的等长区间。offset 越大越靠未来（_prev 是 offset-1），
    -- 所以「前 N 周」要取 offset - 1，写 +1 会取到未来、灰线恒为 0。
    local p_start, p_end   = periodRange(weeks, offset - 1)

    local conn = dbOpen()
    local daily, prev_daily, book_n, switch_n = {}, {}, 0, 0
    if conn then
        local ok1, r1 = pcall(queryDailyRange, conn, start_ts, end_ts)
        if ok1 and type(r1) == "table" then daily = r1 end
        local ok2, r2 = pcall(queryDailyRange, conn, p_start, p_end)
        if ok2 and type(r2) == "table" then prev_daily = r2 end
        local ok3, b3, s3 = pcall(queryBookStats, conn, start_ts, end_ts)
        if ok3 then book_n, switch_n = b3 or 0, s3 or 0 end
        pcall(function() conn:close() end)
    end

    -- ---- 构造天列表（起始日已对齐周一，故第 i 天就是第 i%7 行）----
    local today_ts = midnight(os.time())
    local day_list = {}
    local total_secs, active_days, max_day, elapsed = 0, 0, 0, 0
    for i = 0, weeks * 7 - 1 do
        local ts   = start_ts + i * SECS_DAY
        local secs = tonumber(daily[fmtDate(ts)]) or 0
        if secs < 0 then secs = 0 end
        local future = ts > today_ts
        day_list[#day_list + 1] = { ts = ts, seconds = secs, level = 0, future = future }
        total_secs  = total_secs + secs
        if secs > 0 then active_days = active_days + 1 end
        if secs > max_day then max_day = secs end
        -- 活跃率的分母：区间内已经过去的天数（未来的白格不算缺席），顺手在同一次遍历里数
        if not future then elapsed = elapsed + 1 end
    end
    local cuts = select(2, computeLevels(day_list))

    -- 连续阅读天数：从最后一个有阅读的日子往前数连续 >0 的天数；
    -- 未来格子跳过（尚未到来，不算中断）。
    -- 这是「当前状态」：必须确认最后阅读日就是今天或昨天，断更多天要归零；
    -- 翻到旧页（offset>0）时那个窗口的最后阅读日可能是几个月前，更不能当当前连续数显示。
    local cur_streak, last_read_ts = 0, nil
    do
        local i = #day_list
        while i > 0 and day_list[i].future do i = i - 1 end
        while i > 0 and (day_list[i].seconds or 0) <= 0 do i = i - 1 end
        if i > 0 then last_read_ts = day_list[i].ts end
        while i > 0 and (day_list[i].seconds or 0) > 0 do
            cur_streak = cur_streak + 1
            i = i - 1
        end
    end
    -- 只有当页且最后阅读日在今天 / 昨天，连续数才算当前有效；否则显示「—」。
    local days_since_read = last_read_ts and (today_ts - last_read_ts) or nil
    local streak_live = (offset == 0) and days_since_read
        and days_since_read >= 0 and days_since_read <= SECS_DAY

    -- ---- 每周汇总（本段 / 前 N 周）----
    local cur_wk, prev_wk = {}, {}
    for c = 1, weeks do
        local s1, s2 = 0, 0
        for i = (c - 1) * 7 + 1, math.min(c * 7, #day_list) do
            s1 = s1 + (day_list[i].seconds or 0)
        end
        local pw_start = p_start + (c - 1) * 7 * SECS_DAY
        for d = 0, 6 do
            s2 = s2 + (tonumber(prev_daily[fmtDate(pw_start + d * SECS_DAY)]) or 0)
        end
        cur_wk[c], prev_wk[c] = s1, s2
    end

    -- 峰值（本段最高的一周）：数值写在折线图题行，位置固定，不跟着峰点漂
    local peak_i, peak_v = 1, 0
    for c = 1, weeks do
        if cur_wk[c] > peak_v then peak_i, peak_v = c, cur_wk[c] end
    end

    -- 对照段有没有数据：全新装机 / 库刚建立时，前 26 周一片空白，
    -- 硬画一条贴基线的灰线会被读成「以前一本书没读」，不如直接不画、图注也去掉。
    local prev_total = 0
    for c = 1, weeks do prev_total = prev_total + (prev_wk[c] or 0) end

    -- ---- 网格几何：26 周固定 26 列单行 ----
    local cols    = weeks
    local cell    = math.floor((inner_w - WD_W - GAP * (cols - 1)) / cols)
    if cell < 4 then cell = 4 end
    local grid_w  = cell * cols + GAP * (cols - 1)   -- 星期标签在网格左侧外，不占块宽
    local grid_h  = MONTH_H + MONTH_GAP + cell * 7 + GAP * 6

    -- ---- 竖向分配：固定段之外，余量先给行距，剩下的全给折线（有上限）----
    local fixed_h = HDR_H + KPI_H + NAV_H + LEG_H + CAP_H + STATS_H + SB(10) + QUOTE_H
    local slack   = avail_h - fixed_h - grid_h
    local gapv    = math.floor(slack / 6)
    if gapv < GAP_MIN then gapv = GAP_MIN end
    if gapv > GAP_MAX then gapv = GAP_MAX end
    local chart_h = slack - gapv * 6
    local CHART_MIN, CHART_MAX = SB(70), SB(196)
    if chart_h < CHART_MIN then chart_h = CHART_MIN end
    if chart_h > CHART_MAX then chart_h = CHART_MAX end
    -- 顶部从 PAD 开始排，画完后整体按剩余高度下移一半（见文件末尾的 centerVertical）
    local y = PAD

    local grid_x0 = math.floor((W - grid_w) / 2)
    local grid_x1 = grid_x0 + grid_w

    -- widget 可选：已经建好的 TextWidget 直接传进来，省掉「先建一个量高、addText 里再建一个」
    local function addText(str, face, color, x, y2, anchor, widget)
        local w = widget or TextWidget:new{ text = str, face = face, fgcolor = color }
        local s = w:getSize()
        local px = x
        if anchor == "center" then
            px = x - s.w / 2
        elseif anchor == "right" then
            px = x - s.w
        end
        view.texts[#view.texts + 1] = { w = w, x = math.floor(px), y = math.floor(y2), wsize = s }
        return s
    end

    -- ================= 1. 顶栏（对齐阅读报告 / 日历阅读统计：<< 返回 + 居中标题）=================
    addText(_("<< 返回"), face_hdr, C_TEXT, PAD, y + SB(11))
    addText(_("阅读热力图"), face_hdr, C_TEXT, W / 2, y + SB(11), "center")
    view:addRect(0, y + HDR_H - 1, W, 1, C_HAIR)
    y = y + HDR_H + gapv

    -- ================= 2. 四个大数字 =================
    do
        local sep_w  = SB(23)
        local col_w  = math.floor((inner_w - 3 * sep_w) / 4)

        -- 活跃率 = 有阅读的天 / 区间内已经过去的天数（未来的白格不算缺席，elapsed 上面已数好）
        local rate = (elapsed > 0) and math.floor(active_days * 100 / elapsed + 0.5) or 0

        local streak_text = streak_live
            and string.format(_("%d天"), cur_streak) or _("—")
        local kpis = {
            { fmtDuration(total_secs), _("总时长") },
            { string.format("%d%%", rate), _("活跃率") },
            { streak_text, _("连续阅读") },
            { fmtDuration(max_day), _("单日最长") },
        }

        for i = 1, 4 do
            local v, lab = kpis[i][1], kpis[i][2]
            local kx = PAD + (i - 1) * (col_w + sep_w)
            -- 大数字放不下就缩字号（1264 宽和 758 宽差很多，不能写死 30）
            local sz = 30
            local fw = Font:getFace(FONT_BOLD, sz)
            local ws = TextWidget:new{ text = v, face = fw, fgcolor = C_TEXT }:getSize()
            while ws.w > col_w - SB(4) and sz > 13 do
                sz = sz - 1
                fw = Font:getFace(FONT_BOLD, sz)
                ws = TextWidget:new{ text = v, face = fw, fgcolor = C_TEXT }:getSize()
            end
            addText(v, fw, C_TEXT, kx + col_w / 2, y + SB(7), "center")
            addText(lab, face_lab, C_TEXT, kx + col_w / 2, y + SB(50), "center")
            if i < 4 then
                view:addRect(kx + col_w + sep_w / 2, y + SB(10), 1, SB(58), C_FAINT)
            end
        end
        view:addRect(0, y + KPI_H - 1, W, 1, C_HAIR)
        y = y + KPI_H + gapv
    end

    -- ================= 3. 区间导航 =================
    do
        -- 按钮做大一圈：原来 34×24 在墨水屏上手指点不稳
        local BW, BH = SB(48), SB(31)
        local BOX_TOP = SB(4)
        local function navBox(glyph, bx, cb)
            view:addRect(bx, y + BOX_TOP, BW, 1, C_DIM)                    -- 上边
            view:addRect(bx, y + BOX_TOP + BH - 1, BW, 1, C_DIM)          -- 下边
            view:addRect(bx, y + BOX_TOP, 1, BH, C_DIM)                   -- 左边
            view:addRect(bx + BW - 1, y + BOX_TOP, 1, BH, C_DIM)          -- 右边
            local gs = TextWidget:new{ text = glyph, face = face_hdr, fgcolor = C_TEXT }:getSize()
            addText(glyph, face_hdr, C_TEXT, bx + BW / 2,
                y + BOX_TOP + math.floor((BH - (gs and gs.h or BH)) / 2), "center")
            self._nav_zones = self._nav_zones or {}
            self._nav_zones[#self._nav_zones + 1] = {
                x = bx, y = y + BOX_TOP, w = BW, h = BH, cb = cb,
            }
        end
        navBox("<", PAD, function() self:_prev() end)
        navBox(">", W - PAD - BW, function() self:_next() end)

        local span_str = string.format(_("近%d周"), weeks)
        local range_str = string.format("%s ~ %s  ·  %s",
            fmtDate(start_ts), fmtDate(end_ts - SECS_DAY), span_str)
        addText(range_str, face_nav, C_TEXT, W / 2, y + SB(3) + SB(3), "center")
        y = y + NAV_H + gapv
    end

    -- ================= 4. 网格 =================
    do
        local function weekdayText(r, by)
            local t = ({ _("一"), "", _("三"), "", _("五"), "", "" })[r + 1]
            if t ~= "" then
                local tw = TextWidget:new{ text = t, face = face_tiny, fgcolor = C_TEXT }
                local th = tw:getSize().h
                addText(t, face_tiny, C_TEXT, grid_x0 - WD_W + SB(2),
                    by + MONTH_H + MONTH_GAP + r * (cell + GAP) + (cell - th) / 2, nil, tw)
            end
        end

        local by = y
        -- 月份标签：某列周一是新月且与上一个标签隔了至少 2 列才画
        local last_month, last_col = nil, -99
        for c = 0, cols - 1 do
            local d = day_list[c * 7 + 1]
            local ok_t, t = pcall(os.date, "*t", d.ts)
            if ok_t and type(t) == "table" and t.month ~= last_month then
                last_month = t.month
                if (c - last_col) >= 2 then
                    addText(tostring(t.month) .. _("月"), face_tiny, C_TEXT,
                        grid_x0 + c * (cell + GAP), by)
                    last_col = c
                end
            end
        end
        -- 星期标签：网格左侧一列「一 / 三 / 五」
        for r = 0, 6 do
            weekdayText(r, by)
        end
        -- 7 行 × cols 列的格子
        for r = 0, 6 do
            for c = 0, cols - 1 do
                local d = day_list[c * 7 + r + 1]
                if d and not d.future then
                    local col = (d.level > 0) and (HM_FILL[d.level] or HM_FILL[4]) or C_EMPTY
                    view:addRect(grid_x0 + c * (cell + GAP),
                        by + MONTH_H + MONTH_GAP + r * (cell + GAP),
                        cell, cell, col)
                end
            end
        end
        y = y + grid_h + gapv
    end

    -- ================= 图例（格子色阶 + 阈值）=================
    do
        local sw = SB(11)
        local lx = grid_x0
        addText(_("少"), face_small, C_TEXT, lx, y + SB(3))
        lx = lx + SB(16)
        for lvl = 0, 4 do
            local col = (lvl > 0) and (HM_FILL[lvl] or HM_FILL[4]) or C_EMPTY
            view:addRect(lx, y + SB(4), sw, sw, col)
            if lvl == 0 then
                -- 0 档是浅灰实心，图例里贴着白底几乎看不见，给个极淡描边
                view:addRect(lx, y + SB(4), sw, 1, C_FAINT)
                view:addRect(lx, y + SB(4) + sw - 1, sw, 1, C_FAINT)
                view:addRect(lx, y + SB(4), 1, sw, C_FAINT)
                view:addRect(lx + sw - 1, y + SB(4), 1, sw, C_FAINT)
            end
            lx = lx + sw + SB(2)
        end
        addText(_("多"), face_small, C_TEXT, lx + SB(3), y + SB(3))
        lx = lx + SB(26)
        addText(bandsText(cuts), face_small, C_DIM, lx, y + SB(3))

        -- 折线的两条色标不在这里：它们解释的是下面的折线，跟着图题走
        y = y + LEG_H + gapv
    end

    -- ================= 5. 折线 =================
    do
        local ttl = _("每周总时长")
        addText(ttl, face_lab, C_TEXT, grid_x0, y + SB(1))
        -- 两条线的图注跟着图题：它解释的是下面这张折线，不是上面格子的色阶
        local tw = TextWidget:new{ text = ttl, face = face_lab, fgcolor = C_TEXT }:getSize().w
        local lgx = grid_x0 + tw + SB(18)
        local lab_prev = string.format(_("前%d周"), weeks)
        local w_prev = TextWidget:new{ text = lab_prev, face = face_small, fgcolor = C_DIM }:getSize().w
        local lab_cur = _("本段")
        local w_cur = TextWidget:new{ text = lab_cur, face = face_small, fgcolor = C_TEXT }:getSize().w
        -- 对照段没数据就不画灰线、也不画它的图注，那这里就不该给它留宽度
        local need_w = SB(15) + w_cur
        if prev_total > 0 then need_w = need_w + SB(15) + w_prev + SB(16) end
        if lgx + need_w <= grid_x1 then
            if prev_total > 0 then
                view:addRect(lgx, y + SB(9), SB(11), SB(6), C_PREV)
                addText(lab_prev, face_small, C_DIM, lgx + SB(15), y + SB(4))
                lgx = lgx + SB(15) + w_prev + SB(16)
            end
            view:addRect(lgx, y + SB(9), SB(11), SB(6), BLACK)
            addText(lab_cur, face_small, C_TEXT, lgx + SB(15), y + SB(4))
            lgx = lgx + SB(15) + w_cur
        end
        -- 峰值跟在图注后面，位置由标题行决定，不跟着峰点跑
        if peak_v > 0 then
            local ptxt = string.format(_("峰值 %s"), fmtDuration(peak_v))
            local pw = TextWidget:new{ text = ptxt, face = face_small, fgcolor = C_DIM }:getSize().w
            if lgx + SB(20) + pw <= grid_x1 then
                addText(ptxt, face_small, C_DIM, lgx + SB(22), y + SB(4))
            end
        end
        local chart_y = y + CAP_H
        local plot_bottom = chart_y + chart_h - SB(21)
        local plot_w = grid_x1 - grid_x0

        if total_secs <= 0 then
            -- 一条全零的折线没有信息量，画出来只是几条贴着基线的直线，不如直接说清楚
            addText(_("这段时间还没有阅读记录"), face_lab, C_DIM,
                W / 2, chart_y + chart_h / 2 - SB(8), "center")
            y = chart_y + chart_h
        else

        local vmax = 1
        for i = 1, weeks do
            if cur_wk[i]  > vmax then vmax = cur_wk[i]  end
            if prev_wk[i] > vmax then vmax = prev_wk[i] end
        end

        local function pt(i, v)
            local x = grid_x0 + (i - 1) * (plot_w / math.max(1, weeks - 1))
            -- 峰值数值已经在图题行，这里不用再给文字留头顶空间，只留一点点余量
            local yy = plot_bottom - (v / vmax) * (plot_bottom - chart_y - SB(8))
            return { math.floor(x), math.floor(yy) }
        end

        local cur_pts = {}
        for i = 1, weeks do cur_pts[i] = pt(i, cur_wk[i]) end
        -- 前 N 周用浅线打底，本段压在上面；对照段整段没数据就不画那条贴基线的灰线
        if prev_total > 0 then
            local prev_pts = {}
            for i = 1, weeks do prev_pts[i] = pt(i, prev_wk[i]) end
            view.polys[#view.polys + 1] = { pts = prev_pts, thick = math.max(1, SB(0.8)), color = C_PREV }
        end
        view.polys[#view.polys + 1] = { pts = cur_pts,  thick = math.max(2, SB(1.2)), color = BLACK }

        -- 基线
        view:addRect(grid_x0, plot_bottom, plot_w, 1, C_AXIS)

        -- 本段周均虚线（给上面那片空白一个参照；数值标在图题右侧，不压在曲线上）
        local mean = total_secs / math.max(1, weeks)
        local mean_y = plot_bottom - (mean / vmax) * (plot_bottom - chart_y - SB(8))
        view.polys[#view.polys + 1] = {
            pts = { { grid_x0, math.floor(mean_y) }, { grid_x1, math.floor(mean_y) } },
            thick = 1, color = C_FAINT, dash_on = SB(3), dash_off = SB(3),
        }

        -- 月份刻度
        local last_month, last_col = nil, -99
        for i = 1, weeks do
            local ok_t, t = pcall(os.date, "*t", day_list[(i - 1) * 7 + 1].ts)
            if ok_t and type(t) == "table" and t.month ~= last_month then
                last_month = t.month
                if (i - last_col) >= 2 then
                    local mlab = tostring(t.month) .. _("月")
                    local tw = TextWidget:new{ text = mlab, face = face_small, fgcolor = C_TEXT }
                    local mw = tw:getSize().w
                    -- 最后一个刻度锚在 grid_x1，左对齐会贴到屏幕右缘；
                    -- 超界时右对齐到 grid_x1，留出跟网格一致的右边距。
                    local mx = cur_pts[i][1]
                    if mx + mw > grid_x1 then mx = grid_x1 - mw end
                    addText(mlab, face_small, C_TEXT, mx, plot_bottom + SB(3), nil, tw)
                    last_col = i
                end
            end
        end

        -- 峰值在曲线上打个点做指认（数值已经写进图题行，不再压在峰顶）
        if peak_v > 0 then
            local d = math.max(4, SB(2.5))
            local p = cur_pts[peak_i]
            view:addRect(p[1] - math.floor(d / 2), p[2] - math.floor(d / 2), d, d, BLACK)
        end

        y = chart_y + chart_h
        end
    end

    -- ================= 6. 书目小结 + 周均 =================
    do
        y = y + SB(10)
        local s
        if book_n > 0 then
            s = string.format(_("读书 %d 本 · 换书 %d 次 · 日均 %s"),
                book_n, switch_n, fmtDuration(total_secs / math.max(1, active_days)))
        else
            s = string.format(_("这 %d 周还没有记录"), weeks)
        end
        addText(s, face_small, C_DIM, grid_x0, y)
        -- 周均挪到折线下面，和书目小结同一行，右边收着
        if total_secs > 0 then
            addText(string.format(_("周均 %s"), fmtDuration(total_secs / math.max(1, weeks))),
                face_small, C_DIM, grid_x1, y, "right")
        end
        y = y + STATS_H + gapv
    end

    -- ================= 7. 每日一句 =================
    do
        local daykey = tonumber(os.date("%Y%m%d")) or 1
        local q = Quotes.pick(daykey)
        if q then
            local qy = y + SB(3)
            -- 中文按字折行；引言字号 16，最多两行
            local full_w = SB(16)
            local lines = wrapText(q.text, full_w, grid_w - SB(96), 2)
            for i = 1, #lines do
                addText(lines[i], face_quote, C_TEXT, grid_x0, qy)
                qy = qy + SB(23)
            end
            local lastq = lines[#lines] or ""
            local lastw = TextWidget:new{ text = lastq, face = face_quote, fgcolor = C_TEXT }:getSize().w
            local credit = "—— " .. q.by
            local credit_w = TextWidget:new{ text = credit, face = face_small,
                fgcolor = C_DIM }:getSize().w
            if grid_x0 + lastw + SB(12) + credit_w < grid_x1 then
                addText(credit, face_small, C_DIM, grid_x0 + lastw + SB(12), qy - SB(16))
            else
                addText(credit, face_small, C_DIM, grid_x1, qy - SB(5), "right")
            end
        end
    end

    -- 画完了才知道真实底边：把整页按剩余高度下移一半，否则余量全堆在底部、内容看着发飘
    -- 平移后 < / > 的命中区也得跟着走，不然点箭头会落到「其它位置」被当成关窗
    local dy = view:centerVertical(PAD, avail_bottom)
    if dy and dy > 0 and self._nav_zones then
        for _i = 1, #self._nav_zones do
            self._nav_zones[_i].y = self._nav_zones[_i].y + dy
        end
    end

    self[1] = view
end

-- 点 < / > 翻页；点其它位置仍然关窗（保持原来的「点一下退出」手感）。
-- 命中区用布局阶段算好的绝对坐标，再向外扩 8px，好点。
function HeatmapWindow:onTap(arg1, arg2)
    local ges = (arg2 and arg2.pos) and arg2 or arg1
    if ges and ges.pos and self._nav_zones then
        local pad = Screen:scaleBySize(8)
        for _i = 1, #self._nav_zones do
            local z = self._nav_zones[_i]
            if ges.pos.x >= z.x - pad and ges.pos.x <= z.x + z.w + pad
               and ges.pos.y >= z.y - pad and ges.pos.y <= z.y + z.h + pad then
                if z.cb then z.cb() end
                return true
            end
        end
    end
    UIManager:close(self)
    return true
end
function HeatmapWindow:onSwipe(_a, _g) self:onClose() end
function HeatmapWindow:onClose() UIManager:close(self); return true end
HeatmapWindow.onAnyKeyPressed = HeatmapWindow.onClose
HeatmapWindow.onMultiSwipe    = HeatmapWindow.onClose

function HeatmapWindow:onShow()
    UIManager:setDirty(self, function() return "ui", Screen:getSize() end)
    return true
end

function HeatmapWindow:onCloseWidget()
    UIManager:setDirty(nil, function() return "ui", Screen:getSize() end)
end

local function showHeatmap()
    local ok, err = pcall(function()
        UIManager:show(HeatmapWindow:new {}, "ui")
    end)
    if not ok then
        logger.err("READINGSTATS: showHeatmap failed: " .. tostring(err))
        pcall(function()
            local Notification = require("ui/widget/notification")
            Notification:notify(_("阅读热力图") .. "：" .. _("执行失败"))
        end)
    end
end

local _M = {}
_M.show = showHeatmap
-- 供离线单元测试使用（不参与菜单与渲染）
_M._test = {
    WEEKS_FIXED   = WEEKS_FIXED,
    periodRange   = periodRange,
    computeLevels = computeLevels,
    mondayIndex   = mondayIndex,
    midnight      = midnight,
    bandsText     = bandsText,
    wrapText      = wrapText,
}
return _M
