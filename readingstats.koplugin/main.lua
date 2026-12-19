-- readingstats.koplugin/main.lua
-- KOReader 插件：把「日历阅读统计」与「阅读分析」整合进顶部菜单（菜单模式调用）。
-- 由 userpatch（单文件补丁）改造而来，不再依赖 gestures/patches 目录，直接作为 koplugin 加载。

local WidgetContainer = require("ui/widget/container/widgetcontainer")
local _               = require("gettext")
local logger          = require("logger")
local Dispatcher      = require("dispatcher")
local ReaderUI        = require("apps/reader/readerui")
local FileManager     = require("apps/filemanager/filemanager")
local CalendarStats   = require("calendar_stats")
local HeatmapView     = require("heatmap_view")
local ReadingInsights = require("reading_insights")
local ReadingStatsView = require("reading_stats_view")

local MENU_KEY = "reading_stats"
local PLUGIN_VERSION = "1.0.9"

-- 兜底执行：KOReader 里菜单回调/动态子菜单一旦抛错，会直接把整个阅读器打回系统
-- （touchmenu 的 onMenuSelect 没有 pcall）。这里兜住，失败时记日志并弹提示，
-- 不影响其他功能。注意：绝不能用 `_` 当循环变量，否则会遮蔽上面的 gettext。
local function safeCall(label, fn)
    local ok, err = pcall(fn)
    if not ok then
        logger.err("READINGSTATS: " .. label .. " failed: " .. tostring(err))
        pcall(function()
            local Notification = require("ui/widget/notification")
            Notification:notify(_("阅读足迹") .. "：" .. label .. " " .. _("执行失败"))
        end)
        return false, err
    end
    return true
end

-- 在本机（重度魔改版 KOReader）上，自定义菜单项要"能渲染"必须同时做两件事：
--   1) 把键加进 ui/elements/*_menu_order 的分组列表；
--   2) 把项注进 menu_items。
-- 这正是本机 2-quick-settings / 2--ui-font / 2-title-navbar 等补丁的做法。
-- 只写 sorting_hint 在本机解析不到顶级按钮，会注入了却不显示。
local function ensureInMenuOrder()
    for _i, mod_name in ipairs({
        "ui/elements/filemanager_menu_order",
        "ui/elements/reader_menu_order",
    }) do
        pcall(function()
            local order = require(mod_name)
            local tools = order and order.tools
            if type(tools) ~= "table" then return end
            for _j, k in ipairs(tools) do
                if k == MENU_KEY then return end -- 已插入，避免重复
            end
            -- 优先放在内置 statistics（阅读统计）之前一位，找不到就放分组最前面
            local pos = 1
            for i, k in ipairs(tools) do
                if k == "statistics" then pos = i break end
            end
            table.insert(tools, pos, MENU_KEY)
            logger.dbg("READINGSTATS: inserted '" .. MENU_KEY .. "' into order of " .. mod_name .. " at pos " .. pos)
        end)
    end
end

local ReadingStats = WidgetContainer:extend{
    name = "readingstats",
}

-- KOReader 实例化插件时调用（self.ui 已被框架注入）
function ReadingStats:init()
    if self.ui and self.ui.menu then
        self.ui.menu:registerToMainMenu(self)
        logger.dbg("READINGSTATS: init() ok, registered to main menu")
    else
        logger.warn("READINGSTATS: ui.menu NOT available at init time!")
    end
end

function ReadingStats:addToMainMenu(menu_items)
    -- 调用前先把统计落库，保证弹窗里看到的是最新数据
    local function withStatsFlush(show_fn)
        return function()
            local ui = self.ui
            if ui and ui.statistics and ui.statistics.insertDB then
                pcall(function() ui.statistics:insertDB() end)
            end
            show_fn()
        end
    end

    -- 入口名「阅读足迹」，与内置 statistics 插件的「阅读统计」区分
    -- 注意：这里不再使用 sorting_hint（本机解析不到顶级按钮），改为配合 order 定位
    -- 设置项已全部去掉：跨度固定 26 周、阅读分析固定 8 行，四个子页面直接进
    menu_items[MENU_KEY] = {
        text = _("阅读足迹"),
        sub_item_table = {
            {
                text = _("阅读报告"),
                callback = withStatsFlush(function()
                    safeCall("阅读报告", function() ReadingStatsView.show(self.ui, "month", nil) end)
                end),
            },
            {
                text = _("日历阅读统计"),
                callback = withStatsFlush(function()
                    safeCall("日历阅读统计", function() CalendarStats.show() end)
                end),
            },
            {
                text = _("阅读热力图"),
                callback = withStatsFlush(function()
                    safeCall("阅读热力图", function() HeatmapView.show() end)
                end),
            },
            {
                text = _("阅读分析"),
                callback = withStatsFlush(function()
                    safeCall("阅读分析", function() ReadingInsights.show(self.ui) end)
                end),
            },
            {
                text = _("关于"),
                callback = function()
                    safeCall("关于", function()
                        local UIManager   = require("ui/uimanager")
                        local InfoMessage = require("ui/widget/infomessage")
                        UIManager:show(InfoMessage:new{
                            text = string.format([[
阅读足迹  v%s

KOReader 的阅读统计插件，四个子页面共用 statistics 数据库，
全部在本机计算，不联网、不上传。

· 阅读报告：周 / 月 / 年 / 全部，时长趋势与读书排行
· 日历阅读统计：按月看每天读了多久，点某天看书目
· 阅读热力图：近 26 周每天一格，配每周总时长折线与每日一句
· 阅读分析：阅读天数 / 页数、12 个月柱状、连续纪录、按月书单

作者 seaneasysaid · MIT 协议
github.com/seaneasysaid/readingstats.koplugin]], PLUGIN_VERSION),
                            timeout = nil,
                        })
                    end)
                end,
            },
        },
    }

    -- 把键插进菜单 order，保证本机能渲染出来
    ensureInMenuOrder()

    logger.dbg("READINGSTATS: addToMainMenu() ok; sub_item_table=",
        tostring(menu_items[MENU_KEY].sub_item_table ~= nil))
end

-- ============================================================
-- 手势直达：注册成系统「阅读统计动作」，可在手势插件里把任意手势绑到指定页面。
-- 日历阅读统计（calendar_stats_action）与阅读分析（reading_insights_popup）
-- 已在各自文件顶层注册；这里补上缺的「阅读报告」与「阅读热力图」，
-- 四个页面就都能在手势动作列表里选到。菜单结构不变。
-- ============================================================
local function flushStats(ui_self)
    if ui_self and ui_self.statistics and ui_self.statistics.insertDB then
        pcall(function() ui_self.statistics:insertDB() end)
    end
end

Dispatcher:registerAction("reading_report_action", {
    category = "none",
    event = "ShowReadingReport",
    title = _("阅读足迹: 阅读报告"),
    general = true,
})
Dispatcher:registerAction("reading_heatmap_action", {
    category = "none",
    event = "ShowReadingHeatmap",
    title = _("阅读足迹: 阅读热力图"),
    general = true,
})

function ReaderUI:onShowReadingReport()
    flushStats(self)
    safeCall("阅读报告", function() ReadingStatsView.show(self, "month", nil) end)
    return true
end
function FileManager:onShowReadingReport()
    flushStats(self)
    safeCall("阅读报告", function() ReadingStatsView.show(self, "month", nil) end)
    return true
end
function ReaderUI:onShowReadingHeatmap()
    flushStats(self)
    safeCall("阅读热力图", function() HeatmapView.show() end)
    return true
end
function FileManager:onShowReadingHeatmap()
    flushStats(self)
    safeCall("阅读热力图", function() HeatmapView.show() end)
    return true
end

return ReadingStats
