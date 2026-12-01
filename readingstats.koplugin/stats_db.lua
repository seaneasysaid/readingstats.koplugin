--- stats_db.lua
--- KOReader 统计库（statistics.sqlite3）的统一访问层。
---
--- 日历阅读统计 / 阅读热力图 / 阅读报告 / 阅读分析 四个视图原本各自抄了一份
--- 「拼路径 → 判文件存在 → 打开 → 兜异常 → 跑语句 → 记日志」，
--- 四份写法还不一致（其中一处没兜 SQ3.open 的异常，库损坏时会直接抛错）。
--- 统一收到这里：以后 KOReader 若改了数据目录、或要调整错误处理，只改本文件。
---
--- 用法：
---   local StatsDb = require("stats_db")
---   local conn = StatsDb.open("CALENDAR")            -- 失败返回 nil，不抛异常
---   local rows = StatsDb.exec(conn, sql, "CALENDAR") -- 兼容旧表名，失败返回 nil

local DataStorage = require("datastorage")
local logger      = require("logger")

local M = {}

local _path      -- 惰性缓存：避免每次访问都拼一次路径字符串
local _lfs, _SQ3

local function lfs()
    if not _lfs then
        _lfs = require("libs/libkoreader-lfs")
    end
    return _lfs
end

local function sq3()
    if not _SQ3 then
        _SQ3 = require("lua-ljsqlite3/init")
    end
    return _SQ3
end

local function prefix(tag)
    return (tag and (tag .. ": ")) or "STATS_DB: "
end

--- 统计库的绝对路径（KOReader 的 settings 目录下）
function M.path()
    if not _path then
        _path = DataStorage:getSettingsDir() .. "/statistics.sqlite3"
    end
    return _path
end

--- 库文件的修改时间（秒）。库不存在返回 0，用于判断缓存是否过期。
function M.mtime()
    return lfs().attributes(M.path(), "modification") or 0
end

--- 打开统计库连接。
--- 文件不存在 → 返回 nil（这是新用户的正常状态，只记 debug，不吵日志）
--- 打开抛异常（库损坏）→ 兜住、记 error、返回 nil
function M.open(tag)
    local path = M.path()
    -- 先确认文件存在：sqlite 打开一个不存在的路径会顺手新建出空库文件
    if lfs().attributes(path, "mode") ~= "file" then
        logger.dbg(prefix(tag) .. "statistics.sqlite3 不存在: " .. path)
        return nil
    end
    local ok, conn = pcall(sq3().open, path)
    if not ok or not conn then
        logger.err(prefix(tag) .. "打开统计库失败: " .. path .. " " .. tostring(conn))
        return nil
    end
    return conn
end

--- 关闭连接（不抛异常，可重复调用）
function M.close(conn)
    if conn then
        pcall(function() conn:close() end)
    end
end

--- 执行一条 exec 语句并取回结果表，失败返回 nil。
--- 兼容旧版 KOReader 的表名：page_stat 查不到时自动回退到 page_stat_data。
function M.exec(conn, sql, tag)
    if not conn or not sql then return nil end
    -- sql2 必须在函数作用域声明：写在 if 块里的话，后面打日志时它已经出作用域，
    -- 日志会静默退化成全局 nil，"回退"信息永远打印不出来。
    local sql2
    local ok, res = pcall(function() return conn:exec(sql) end)
    -- lua-ljsqlite3 的 resultset 在「查询结果 0 行」时返回 nil, 0（不是空表），
    -- 见 common/lua-ljsqlite3/init.lua:623。这种是正常空结果，不能当 SQL 失败：
    -- 否则热力图翻到没数据的页、日历翻到空月份都会误报一条 error 并返回 nil。
    if ok and res == nil then return {} end
    if not ok or type(res) ~= "table" then
        -- 只回退「确实写的旧表名」的语句：SQL 里本来就是 page_stat_data 时不能替换，
        -- 否则 gsub 会把 page_stat_data 改成 page_stat_data_data（gsub 吃掉 page_stat 后
        -- 从剩下的 _data 继续扫描，拼出 _data_data，不是直觉以为的 page_stat_datadata）。
        if not sql:find("page_stat_data", 1, true) then
            sql2 = sql:gsub("page_stat", "page_stat_data")
        end
        if sql2 and sql2 ~= sql then
            ok, res = pcall(function() return conn:exec(sql2) end)
            if ok and res == nil then return {} end
        end
    end
    if not ok or type(res) ~= "table" then
        -- 回退时真正执行的是 sql2，只打 sql 会让人以为回退没生效；
        -- res 在 ok=false 时是 pcall 的错误对象，必须打出来才定位得了（老版本只打 SQL）。
        logger.err(prefix(tag) .. "exec 失败: " .. tostring(sql)
            .. (sql2 and (" | 回退: " .. tostring(sql2)) or "")
            .. " | 错误: " .. tostring(res))
        return nil
    end
    return res
end

--- prepare 一条语句交给 fn(stmt) 使用，语句必定关闭；出错记 error 并返回 nil。
--- ⚠️ 本模块的对外契约是「任何 API 都不抛异常」，所以 prepare 也要包 pcall：
--- 语法错的 SQL、或连接已失效时 conn:prepare 会直接抛，不能指望调用方外面套了 pcall。
function M.withStatement(conn, sql, fn, tag)
    if not conn then return nil end
    local sql2
    local function tryPrepare(s)
        local pok, stmt = pcall(function() return conn:prepare(s) end)
        if pok and stmt then return stmt end
        return nil, stmt
    end
    local stmt, perr = tryPrepare(sql)
    if not stmt then
        -- 与 exec 相同的表名回退：旧版 KOReader 的库没有 page_stat 视图，只有 page_stat_data 表。
        -- 以前只有 exec 回退，走 withStatement 的调用方（阅读分析 / 阅读报告）在旧库上会整屏 0。
        if not sql:find("page_stat_data", 1, true) then
            sql2 = sql:gsub("page_stat", "page_stat_data")
        end
        if sql2 and sql2 ~= sql then
            stmt, perr = tryPrepare(sql2)
        end
    end
    if not stmt then
        logger.err(prefix(tag) .. "SQL prepare 失败: " .. tostring(sql)
            .. (sql2 and (" | 回退: " .. tostring(sql2)) or "")
            .. " | 错误: " .. tostring(perr))
        return nil
    end
    local ok, result = pcall(fn, stmt)
    pcall(function() stmt:close() end)
    if ok then return result end
    logger.err(prefix(tag) .. "SQL 执行失败: " .. tostring(result)
        .. " | " .. tostring(sql)
        .. (sql2 and (" | 回退: " .. tostring(sql2)) or ""))
    return nil
end

--- 打开 → 跑 fn(conn) → 关闭；任一步失败都返回 fallback（不抛异常）。
function M.withDb(fallback, fn, tag)
    local conn = M.open(tag)
    if not conn then return fallback end
    local ok, result = pcall(fn, conn)
    M.close(conn)
    if ok then return result end
    logger.err(prefix(tag) .. "查询异常: " .. tostring(result))
    return fallback
end

return M
