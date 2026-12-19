# 更新日志 / CHANGELOG

「轻量版阅读统计 · 阅读足迹」KOReader 插件从初始版本到最新版本的完整变更记录。

**同步规则**：每次项目产生新变更，新版本记录追加在文件最上方，历史记录完整保留，不删除旧条目。

---

## [v1.0.9] - 2026-12-19（四个页面注册为系统手势动作）

> 把四个子页面注册成 KOReader 的系统动作，可在「设置 → 手势管理器」里把任意手势绑到指定页面，一步直达，不必再先点「阅读足迹」再选子项。菜单结构保持不变。

### 新增

- **四个页面注册为系统动作**：阅读报告、阅读热力图、日历阅读统计、阅读分析，各注册一个 dispatcher action，标题统一为「阅读足迹: xxx」，在手势动作列表里挨在一起、便于识别。
  - 阅读报告 / 阅读热力图在 `main.lua` 新增（`reading_report_action` / `reading_heatmap_action`），并给 `ReaderUI` 与 `FileManager` 两个宿主都加了事件处理，触发前先落库。
  - 日历阅读统计 / 阅读分析原本已注册（`calendar_stats_action` / `reading_insights_popup`），这次只把标题统一成中文前缀。

### 使用说明

- **系统手势**：菜单 → 设置 → 手势管理器 → 点要改的手势 → 在「常规」分组里选「阅读足迹: xxx」。KOReader 的手势分两套：阅读中一套、书架（非阅读状态）一套，分开存储。想在哪用就在哪套里绑一次，两套都要用就各绑一遍。
- **bookshelf 插件快捷卡片**：bookshelf 主页 hero 区添加一个「操作」模块 → 选「系统操作…」→ 在「常规」分组里选「阅读足迹: xxx」→ 挑图标保存。之后在 bookshelf 上点那张卡片就直接进对应页面。开始菜单里也能直接选到这四个动作。

### 验证

- `check_lua` 三文件 OK；menu / render / 手势动作注册专项冒烟全 PASS。

---

## [v1.0.8] - 2026-12-08（热力图连续阅读归零 + 三处审计修复）

> 单独发版，把 12-06 v1.0.7 之后原地更新的增量和本轮审计修复固定成一个可识别的版本号。12-06 装过 v1.0.7 的用户请升到本版。

### 修复

- **连续阅读断更不归零**（`heatmap_view.lua`）：`cur_streak` 原来只从窗口内最后阅读日往前数，断更半个月仍显示旧连续数；翻到旧页（offset>0）时还会把几个月前的连续数摆到「当前状态」位置。现改为：只有当页且最后阅读日是今天 / 昨天才显示连续天数，否则显示「—」。这是 v1.0.2 已修过同类问题的回归。新增边界单测覆盖全空 / 今天未读昨天读了 / 未来格 / 断更 / 旧页。
- **折线最右侧月份刻度贴边**（`heatmap_view.lua`）：最后一个月刻度锚在 `grid_x1`、左对齐会顶到屏幕右缘；改为超界时右对齐到 `grid_x1`，留出与网格一致的右边距。

### 清理

- **删除 `gap_best` 死代码**（`heatmap_view.lua`）：`first_i / last_i / gap_run / gap_best` 那段空窗计算在 KPI 换成 `cur_streak` 后已无人使用，整段 15 行删除。

### 📱 实机验证（Kindle Voyage + Kobo · 2026-12-08）

- **双端部署**：Kobo（`K:`）与 Kindle Voyage（`N:`）各 8 个文件，逐一 SHA256 与本地一致（8/8 MATCH）。`_meta.lua`（1.0.8）、`main.lua`（`PLUGIN_VERSION` 1.0.8）、`heatmap_view.lua`（42,429 B）三处关键文件时间戳均为 `12-08 11:24`。
- **两机均重启加载新代码**：Kindle `19:18:19 initializing for device KindleVoyage`、Kobo `19:18:51 initializing for device Kobo_io`，均为 `Looking for plugins in directory: plugins` 之后的干净进程；两机 KOReader 同为 `v2026.07.2`。
- **屏幕尺寸**：Kindle Voyage 1072×1448；Kobo 1264×1680（300 dpi）——本次两处版面修复（月份刻度右对齐、峰值与标题底边对齐）在宽窄两个极端尺寸上都已由机主实机打开确认。
- **本插件零报错**：两机 `crash.log` 中 `readingstats` / `READINGSTATS` / `HeatmapWindow` 相关的 Traceback、`attempt to index`、`LUA ERROR` 均为 0；`gap_best` 死代码删除后无残留调用报错（设备端 `grep gap_best` = 0 命中），`streak_live` 归零逻辑已在两机生效。
- **与插件无关的既有报错**：仅 `failed to register crengine font`（Kindle 为 `/mnt/us/fonts/FZSKBXKK.ttf`、Kobo 为 `fonts/kobo/encrypted/*.ttf`），两机每次启动都有，属设备端字体文件问题，与本插件无因果关系。

### 关于 v1.0.7 的原地更新

- v1.0.7（12-06 发布）之后曾原地更新过几次但未升版本号：阅读报告趋势柱图铺满 + 峰值灰字对齐、菜单「阅读足迹」挪到内置「阅读统计」之前、周视图柱图间距调宽、热力图四大数字改为「总时长 / 活跃率 / 连续阅读 / 单日最长」及重渲截图。这些增量现在都收进 v1.0.8，以免 12-06 装过的用户无从得知。

---

## [v1.0.7] - 2026-12-06（热力图整页重做 + 审计修复）

> 本轮把「阅读热力图」从一张孤立小图重做成整页：顶栏 / 四个大数字 / 区间导航 / 网格 + 真实阈值图例 / 双线折线 / 书目小结 / 每日一句；设置项全部移除（跨度固定 26 周、阅读分析固定 8 行），菜单改为四项 + 「关于」。

### 新增

- 折线：每周总时长，本段 vs 前 26 周（周均虚线、峰值标注、峰点小方点）。
- 每日一句：`reading_quotes.lua` 26 条有出处的书目名言，按日期固定，一天一句。
- 「关于」弹窗：版本号、插件定位、四个子页面说明、作者与协议。

### 修复

- **B1 每日一句只有一半能出现**：`k * 1103515245` 达 2.2e16，超过双精度 2^53，低位被舍入成固定奇偶，26 条里只有 13 条可被抽到。改为先 `k % 100003` 降位再乘，实测 400 天 26/26 条均有命中（单条 15–16 次）。
- **B2 对照线取到未来**：`periodRange(weeks, offset + 1)` 取的是更靠未来的 26 周，灰线恒 0。改为 `offset - 1`（本段 2026-06-08~12-07，对照段 2025-12-08~2026-06-08）。
- **B3 书目小结的 `SB(10)` 未计入 `fixed_h`**：26 周看不出，换行或恢复 52 周会溢出，已补进固定高度。
- **B4 版本号不一致**：`_meta.lua` / `main.lua` 统一为 `1.0.7`，与本 CHANGELOG 对齐。
- 对照段整段无数据时不再画贴基线的灰线，图注也一并去掉（避免被读成「以前没读过书」）。
- **换书次数恒为 0**（`heatmap_view.lua` · `queryBookStats`）：原式 `组合数 − 天数` 在「一天只读一本」时恒等于 0，跨天换了多少本都不计。改为按天排序后比相邻两天的书集合（不同 +1），同一天读 n 本再 +（n−1）；`ORDER BY ds, id_book` 保证顺序，单测覆盖 6 种形态（连读 / 跨天换 / 同日多本 / 隔天回同一本 / 空结果）。

### 显示调整（真机反馈逐轮）

- 顶栏改为与阅读报告、日历阅读统计一致：`<< 返回`（粗体 22）+ 居中标题。
- 日期行 13→16；图例阈值、月份刻度、峰值、书目小结、周均 11→14；星期 11→12。
- 图例单位修正：44 是分钟却按最大档拼了「时」，出现「44时」「1.5时时」；改为每档自带单位（`≤44分 44分–1.5时 1.5时–2.6时 ＞2.6时`）。
- 峰值固定写在「每周总时长 ▮本段」之后，不再跟着峰点漂。
- 翻页按钮 34×24 → 48×31，箭头 20→22 并垂直居中。
- 名言上方装饰横线删除；折行函数不再给「正好两行」的句子补省略号。
- 清理无用代码：`_frameDimen`、`face_title`、`face_kpi`；52 周分支残留（`row_blocks` 多块循环、`（%d行）`、块间距、四处过期注释）整段删除。
- 其他内部整理：`bandsText` 少算一档；`addText` 去掉从未启用的白底衬参数；星期/月份标签只建一次 `TextWidget`；活跃率的天数在同一次遍历里数完；整页画完后按真实内容高度垂直居中（原来余量全堆在底部，内容偏上）。
- 修一处上一版引入的瑕疵：`prev_total == 0`（对照段无数据）时图注预留宽度仍按「前 26 周」会画出来算，可能把峰值文字挤掉；现已按实际是否画图注计算。
- 文档对齐：README 去掉「26/52 周切换」与「设置」菜单、补「关于」与整页结构说明、删掉 52 周截图；`_smoke` 的热力图场景改为「26周-有数据 / 26周-空库 / 长数据-有数据 / 长数据-空库」（周数固定 26 后，后两组只是喂更长的数据；mock 会一并返回对照段，灰线才被真正覆盖到）。
- **阅读报告 · 趋势柱图铺满**（`reading_stats_view.lua` · `buildChartCard`）：去掉柱图左侧那列数值轴（最高时长刻度），峰值改为「峰值xx小时」并到标题后面显示、用灰色弱化；柱状图从卡片左缘一路铺满到右缘。峰值与标题底边对齐。新增 `chart_peak` 专项冒烟验证峰值文本与铺满宽度。
- **菜单排序**（`main.lua` · `ensureInMenuOrder`）：「阅读足迹」从内置「阅读统计」（statistics）之后挪到之前一位。
- **周视图柱图间距**（`reading_stats_view.lua` · `buildChartCard`）：周视图只有 7 根柱，铺满整宽显得过宽；间距改为按卡片宽度 5% 取（`max(scaleBySize(5), chart_w*0.05)`），柱子收窄、间距拉开。月 / 年 / 总视图间距不变。
- **热力图四大数字**（`heatmap_view.lua`）：`最长空窗 / 最长一口气` 换成 `连续阅读 / 单日最长`。新增 `cur_streak`（从最后阅读日往前数连续天数，跳过未来格、今天未读不清零）；`单日最长` 仍是原来的 `max_day`，只改标签。README 同步；`cur_streak` 8 个边界用例单测通过。

---

## [v1.0.6] - 2026-12-01（Debug 审计回归）

> 本次 9 项：版本号升至 **`v1.0.6`**，全部为稳定性与显示修复，**不新增功能**、不改任何数据格式。
> 改动前对真机统计库副本做过口径核对（`page_stat` 42,669 行 / `sum(duration)` 1,100,527 秒 / 54 本 / 122 个阅读日，
> `book.pages == total_pages` 全量一致），只动四个文件，无表结构、无设置项、无数据格式变更；
> 书源、书架、进度、已下载章节、统计库原有数据全部不受影响。

### 📱 实机验证（Kindle Voyage · 2026-12-01 日志核对）

- **部署**：Kobo（`K:`）与 Kindle Voyage（`N:`）双端部署，7 个文件逐一 SHA256 一致；Kindle 侧 KOReader v2026.07.2 / 1072x1448，`20:55:46 Looking for plugins in directory: plugins` 确认全新进程加载新代码。
- **零崩溃**：整个进程 `attempt to index` / `Traceback` / `LUA ERROR` 全部 0 条；本插件新增的错误前缀 `READING-STATS-DB` 也 0 条。
- **第 1 项未触发兜底**：`20:55:58 RETURNING FALLBACK ARRAY` 只在首次构建出现一次，随即重算拿到真数据；全程没有 `still placeholder after one retry` 警告，说明占位符自调用循环没被激活。
- **缓存行为正常**：`20:55:57`–`20:56:04`（约 7 秒）重算 `YearRange` / `MonthlyReadingDays` / `MonthlyReadingHours` / `streaks` / `YearlyStats`，原因是统计库 mtime 刚被写入触发 `clearCacheIfRequired`；之后 8 次构建全部命中缓存，无重复计算。
- **与插件无关的既有报错**：唯一一条 ERROR 是 `failed to register crengine font: <mnt/us/fonts/FZSKBXKK.ttf>`，自 11/28 起每次启动都存在（设备端字体文件损坏），与本插件改动无因果关系。

### 🔬 自动化核对（9 项的验收证据）

- **语法与三维桩件全绿**：`check_lua.js` 六文件 OK；`menu_smoke` / `render_smoke` / `calendar_layout_smoke` 均 `FAIL=0 WARN=0 logger.err=0`。`VerticalSpan` 60 处按本机前端语义（`ui/widget/verticalspan.lua` 以 `width` 作高）保持原样，不作为 bug 处理。
- **新增阅读分析桩件**：`_smoke/insights_smoke.lua`（`render_smoke` 桩件 + `_smoke/driver.lua`）覆盖 无库 / 库在无行 / 有数据 三场景，断言 `UIManager:tickAfterNext` 队列必须收敛、`popup_frame:getSize()` 必须 > 0 → PASS（各 2 次 `UIManager:show`、tick 2 轮收敛）。
- **负向对照**：把第 1 项还原成无限自调用重跑桩件，立刻报 `[FAIL] 无库：跑 200 轮后队列还剩 1 个（无限循环）`、`UIManager:show` 计数 102 —— 缺陷真实存在，修复有效。

### 🧩 修复

- **占位态自调用收敛**（`reading_insights.lua` · `ReadingInsightsPopup:getDataToBeDisplayed`，:2245）：原 `if everything.isPlaceholder then self:onGoToPrevYear(self, self.selected_year) end` 无条件触发 `onGoToPrevYear → buildAndShowTargetYear → UIManager:tickAfterNext(update) → init → getDataToBeDisplayed`，形成无出口重建环。改为 `_placeholder_retried` 一次性闸门：首次置位并重试，二次命中即 `logger.warn("READING-INSIGHTS-POPUP: still placeholder after one retry, rendering empty state")` 落空态；`else` 分支把该字段清回 `nil`，后续有数据时仍可正常刷新。
- **布局缓存分键**（`reading_insights.lua` · `buildLayout` / 新增 `layoutKey`、`getLayout`，:567 / :2192）：单槽 `cachedLayout` 被 `BookListPopup:init`（`max_widget_width = 4/5 屏宽 + scaleBySize(15) + border`）与 `ReadingInsightsPopup:update`（`5/6 屏宽 + Size.padding.large + scaleBySize(20)`）共用，后调用者永远命中前者的窄版树。改为 `layout_cache[layoutKey(max_widget_width, padding_h, column_gap)]`，键由三个几何参数拼接，两条布局各自命中、互不覆写。
- **`modal` 单向改写**（`reading_insights.lua` · `ReadingInsightsPopup:init` / `getDataToBeDisplayed`，:2164）：`popup_self.modal = false` 为单向赋值，`BookListPopup` 借用同一实例换树后不恢复，回到主视图即失去「点空白关闭」。改为 `init` 首行显式 `self.modal = true`，并删除该处改写。
- **年度块 `chart` 缺失容错**（`reading_insights.lua` · 年块组装，:2189-2196）：`if chart and year_header and yearly_row then` 令 `chart == nil`（该年无月度数据）时连 `year_header`（年份标题 + 右对齐年总时长）一起丢弃。改为 `if year_header and yearly_row then`，先组 `VerticalGroup:new{year_header, yearly_row}`，`chart` 存在再 `table.insert`。
- **模块加载期全局兜底**（`reading_insights.lua` · 文件头 `insightsCache` / `cache_timestamps`，:316 / :323）：`local insightsCache = G_reader_settings:readSetting("readingInsights_cache")` 在全局缺失时直接抛 `attempt to index a nil value`，整个模块加载失败、菜单项随之消失。改为 `(G_reader_settings and G_reader_settings:readSetting(...)) or {}`，`cache_timestamps` 同法处理并保留原默认时间戳表 `{ partialClear = 1262304000, ... }`。
- **月度累计柱高补齐基线**（`reading_insights.lua` · 月柱区块，:970）：`total_bar_height = bar_height + label_height` 与列实际占位 `label_height + bar_h + baseline_h`（`baseline_h = Size.line.medium`）差一个基线，上方「最长的书」卡片被柱图压住。改为 `bar_height + label_height + baseline_h`。
- **柱图基线宽度对齐**（`reading_stats_view.lua` · 柱状图基线段，:611）：基线 `LineWidget` 取 `chart_w`（按可用宽推导），柱区实宽为 `n * bar_w + (n - 1) * gap`（`bar_w` 经 `math.floor` 后更小），右端恒多出一截。新增 `local bars_w = n * bar_w + (n - 1) * gap` 并作为基线宽度。
- **热力图高度预算**（`heatmap_view.lua` · `cellByHeight`）：`fixed_h` 只计入 1 个 `SECTION_GAP`，而 `content` 中 `grid_cc` 上下各插一个 `VerticalSpan(SECTION_GAP)`；其中常数 `16 / 6 / 18` 与后文 `scaleBySize(16)/(6)/(18)` 重复硬编码。改为 `SECTION_GAP * 2 + 16 + 6 + 18`。
- **语句预处理补齐回退**（`stats_db.lua` · `M.withStatement`）：`M.exec` 在 `conn:exec` 失败时会按 `sql:gsub("page_stat","page_stat_data")` 重试，`M.withStatement` 无此回退；`reading_insights.lua` 9 处、`reading_stats_view.lua` 6 处查询全走后者，旧表结构库上 prepare 全失败、界面整屏空白。抽出 `tryPrepare(sql)`，失败且 SQL 不含 `page_stat_data` 时按同一规则替换重试一次，仍失败才 `logger.err` 并返回 `nil`。

### 🔧 追加修复（同批次第二轮，仍记在 v1.0.6）

> 装到设备后按实机尺寸与实机日志复核出六处问题：四处在排版与命中区，两处是实机日志暴露的（空结果被当失败、回退日志静默失效），都属显示与日志层面，不改数据。

- **热力图高度估算与实际占位脱节**（`heatmap_view.lua` · `cellByHeight`，:376）：`fixed_h` 里把标题下竖距、图例行高、图例下竖距、汇总结行高写死成裸 `2/16/6/18`，而内容里用的是同一批 `Screen:scaleBySize` 数值，scale≠1 的设备上整块高度被低估（Voyage 约 33px），一直靠 6% 余量兜着。改成 `TITLE_GAP_V` / `LEGEND_H` / `LEGEND_GAP` / `SUMMARY_H` 四个常量，两处共用。
- **导航命中区与按钮各算一遍坐标**（`reading_stats_view.lua` · `build`，:917）：命中区按 `screen_h - nav_h` 硬算，而真正决定摆位的是带 80px 下限的 `scroll_h`；小屏 + 大字号时按钮被顶出屏幕、命中区留在内容区，点正文底部会误触翻页。改为两者共用 `top_h + scroll_h`，并把下限降到 20px。
- **布局缓存 key 少算两个输入**（`reading_insights.lua` · `layoutKey`，:559）：只拼窗口宽度、内边距、列间距，而 `col_width` 还取决于 `Size.line.medium` 与 `scaleBySize(2)`；换字号但窗口宽度不变时会命中旧布局。key 补上这两项（仍用 `tostring`，不用会截断小数的 `%d`）。
- **空查询结果被当成 SQL 失败**（`stats_db.lua` · `exec`，:80）：`lua-ljsqlite3` 的 `resultset` 在「0 行」时返回 `nil, 0`（`common/lua-ljsqlite3/init.lua:623`，不是空表），而这里用 `type(res) ~= "table"` 判失败，于是**热力图翻到没有数据的页、日历翻到空月份都会被判成报错并返回 nil**。12-01 21:16 实机日志里的 `ERROR HEATMAP: exec 失败` 就是翻到 26 周热力图上一页（2025-12-08 ~ 2026-06-08，本来零行）触发的。现在 0 行按成功返回空表。
- **回退日志实际没打出来**（`stats_db.lua` · `exec` / `withStatement`，:87 / :116）：`local sql2` 写在 `if` 块里、打日志的代码在块外，出作用域后退化成全局 nil，`| 回退:` 永远为空——上一版「日志带出回退语句」等于没生效，是实机日志对照才发现的。已提到函数作用域，并把 pcall 的错误对象一并打出来，失败时能直接看到 `no such table` 之类的原文。

### ⚙️ 已知但本批不改

- **不改数据口径**（`page_stat` vs `page_stat_data`）：视图 `duration/(last_page-first_page+1)` 为整数除法，配合 `INNER JOIN book`，在「改过页数」或「`book` 行缺失」时理论上会丢数据；真机副本实测两表行数与 `sum(duration)` 完全相等，当前零影响，留作口径记录。
- **不改 `86400` 常量与 DST 运算**（`reading_stats_view.lua` · `weekStart` / `allow_next` / 日桶切分，:75 / :102 / :209）：设备时区为 `Asia/Shanghai`，无夏令时，不触发。
- **不动死代码**（`title_line2` 整链、`fonts.label`、`titleLine2`、`_build` 里的 `stats = stats` 死状态等）：属降噪范畴，不在修复批次里改结构。

仅涉及 `reading_insights.lua`、`reading_stats_view.lua`、`heatmap_view.lua`、`stats_db.lua` 四个文件；`main.lua`、`calendar_stats.lua`、`_meta.lua` 未动。第二轮只调整了热力图高度估算与报告页导航的摆放位置，菜单结构、手势与输入方式不变。

## [v1.0.5] - 2026-11-08 — 日历时长缩写与颜色档位调整

### ⚡ 优化
- 日历格子里每个日期下的时长改用 h / m 缩写：`2h30m`、`45m`、`2h`，整点不写 `0m`，不足 1 分钟显示 `<1m`。格子变窄时不再需要一路压小字号，600×800 小屏上从 9 号恢复到 14 号。格子上方四项统计、阅读详情、底部时长图例仍用中文。
- 日历格子的颜色档位整体放大一倍：1 小时内浅灰 / 2 小时内中灰 / 3 小时内深灰 / 3 小时以上最深；底部图例同步改为「浅1小时 / 中2小时 / 深3小时 / 更深4小时」。日期与时长文字转白字的阈值跟着从 1 小时改到 2 小时，保证深灰底上的对比度。

仅涉及 `calendar_stats.lua` 一个文件，布局与交互未变。

## [v1.0.4] - 2026-10-30 — 日历阅读统计重做（修 bug + 内部重构）

### 🐛 修复
- 阅读分析部分分段留白丢失，间距恢复正常。
- 书单翻页弹窗高度补足更稳（修复一个潜在的崩溃隐患）。
- 月报起止日期显示完整年份（如 2026.01.01）。
- 日历阅读详情的书名字号不再被压小：格子有 6 行的月份（3/8/11 月）与其它月份统一字号，多出的书下滑查看。

### ♻️ 重构
- 内部抽出统一的数据读取层，日历 / 热力图 / 统计概览 / 阅读分析共用；数据库文件损坏时不再导致阅读分析打不开。
- 清理死代码与调试残留，整体净减约 90 行。

### 🛡️ 加固
- 数据读取层旧表名回退加守卫，避免 SQL 里已有新表名时被误改写；语句预处理增加异常兜底，坏查询不再中断视图数据读取。

## [v1.0.3] - 2026-10-29 — 日历阅读统计重做 + 字体跟随系统 UI 字体

### ✨ 新增
- 统计项固定成一行四项——今日时长 / 本周时长 / 本月时长 / 累计时长，原来的「统计项」设置（显示哪几项、字号 1~30）与页数统计（今日 / 本周 / 本月 / 累计）全部取消。
- 点日历里任意一天，下方显示「X月X日 阅读详情」：标题右侧是当天总时长，下面按阅读时长列出当天读过的每本书（名次、书名·作者、时长，每行下方一条按比例的长度条），书多时可上下滑动，不影响上面的日历。
- 日历底部右侧新增「本月阅读 X 天」，翻月跟着变（这个位置原来是「本月时长」）。
- 阅读热力图的上一段 / 下一段改为圆角方框，分居标题左右两侧、与网格左右边对齐。
- 阅读报告的「读书排行」在书名后显示作者，如「一人之下 · 米二」。

### ⚡ 优化
- 日历、热力图、阅读分析（含点进去的书籍排行）改用系统 UI 字体，标题用 UI 粗体；没改过 UI 字体的设备外观不变。
- 时长全部中文化：日历格子、图例、统计项都改成「小时 / 分钟」（原来是 30m / 1h30m），格子窄时自动退成「2时30分」。
- 日历格子加宽以适配中文，翻月按钮加宽。

- 已在 Kindle Voyage、Kobo Libra 2、Android（MuMu 模拟器）上实测。

## [v1.0.2] - 2026-09-30（小迭代）— 月份名称错位彻底修复
### ⚡ 优化
- 阅读分析弹窗的数据读取更稳健，减少异常情况下月份名称显示错乱或空白。
### 🐛 修复
- 彻底修复月度阅读弹窗的月份名称错位：此前仅首次计算时纠正，若设备已存有旧的错误数据，打开时仍显示错月；改为每次读取后按月份序号统一重算名称，并自动覆盖设备上已写坏的旧数据，重启后自动恢复正常。

## [v1.0.2] - 2026-09-30（小迭代）— 发布说明精简
### 📖 文档
- 发布说明精简为 4 条要点加一句说明，去掉冗余解释。

## [v1.0.2] - 2026-09-30（小迭代）— 实机体检修复两处缺陷
### 🐛 修复
- 修复月度阅读天数/时长弹窗的月份名称错位：5~11 月显示成相邻的下一个月、12 月显示空白。
- 修复停止阅读多天后，“当前连续阅读天数”仍显示旧值、不归零的问题。
- 已重新发布 GitHub Release 并部署到 Kobo、Kindle 两台设备。

## [v1.0.2] - 2026-09-30（小迭代）— 全量 Debug 与代码精简
### 🐛 修复
- 修复连续阅读天数在日期不连续时会静默显示为 0 的问题。
- 修复本地统计数据库损坏或打开异常时，阅读报告界面可能初始化失败。
- 修复日历与热力图在数据库文件缺失时会误建空库。
- 补充数据库语句执行失败时的错误提示，便于排查问题。
- 修复年度标题在部分情况下读取了错误的数据。
### ♻️ 重构
- 移除遗留的调试日志，清理未使用的代码与依赖，合并重复逻辑，使插件更轻量。
- 已重新发布 GitHub Release 并部署到 Kobo、Kindle 两台设备。

## [v1.0.2] - 2026-09-25（小迭代）— 发布说明精简与工作区清理
### ♻️ 重构
- 清理工作区中冗余的脚本与重复文件（已备份至技能资产，可随时恢复）。
### 📖 文档
- 发布说明改为短版，仅列关键变更与影响文件说明。

## [v1.0.2] - 2026-09-23 — 新建版本
### ✨ 新增
- 发布 v1.0.2 版本。
### 🐛 修复
- 修复“读完本数”统计严重失真的问题（此前会把单章误判为整本已读完），统计结果更准确。
- 修复阅读分析长按菜单中的一处变量作用域问题，避免潜在异常。
### ♻️ 重构
- 清理设置菜单中未生效的死代码，恢复数据库错误日志。
- 已部署到 Kobo、Kindle 与模拟器，并发布 GitHub Release。

## [v1.0.1] - 2026-09-23（小迭代）— 顶栏整体下移
### ⚡ 优化
- 阅读报告顶栏整体下移间距，标题与返回键不再贴边，更容易点按。
- 已原地更新 GitHub Release。

## [v1.0.1] - 2026-09-23（小迭代）— 阅读报告界面打磨与性能优化
### ⚡ 优化
- 阅读报告界面多项打磨：关闭按钮调整为左上角“« 返回”、顶栏标题放大并真正居中、返回键点击有局部反色反馈。
- 优化阅读报告切换周期（周/月/年/总）的加载速度，减少等待。
- 已原地更新 GitHub Release 并部署到 Kobo、Kindle。

## [v1.0.1] - 2026-09-22 — 新建版本
### ✨ 新增
- 新增“阅读报告”全屏视图：支持周/月/年/总四个周期切换，包含总时长、阅读天数、读过本数等概览，时长柱状图，阅读时段偏好分布，以及阅读最多 Top10 排行。
- README 补充阅读报告视图的界面说明与截图。
- 已部署到 Kobo、Kindle，并发布 v1.0.1。

## [v1.0.0] - 2026-09-20（小迭代）— 文案微调与 Kobo 补齐
### ✨ 新增
- README 新增“项目推荐”板块，集中展示同作者相关插件。
### ⚡ 优化
- 热力图底部汇总文案由“有阅读 N 天”改为“阅读 N 天”，表述更通顺。
### 🐛 修复
- 补齐 Kobo 设备上落后的文件，使其与 Kindle、GitHub 版本完全一致。
- 已原地更新 GitHub Release。

## [v1.0.0] - 2026-09-19 — 热力图视图与首次发布
### ✨ 新增
- 新增 GitHub 风格阅读热力图：以灰阶格子展示每日阅读量，支持 26 周 / 52 周跨度切换（52 周自动分两行铺满屏幕）。
- 首次发布 v1.0.0 到 GitHub，含完整的界面说明、交互指引与示意图。
### 🐛 修复
- 修正提交者身份，使 GitHub 贡献者显示正确账号。
### 📖 文档
- 项目正式定名为“轻量版阅读统计 · 阅读足迹”，并补充 README 说明。

## [v1.0.0] - 2026-09-16 — 初始版本
### ✨ 新增
- 发布 KOReader 阅读统计插件“阅读足迹”初始版本：以菜单方式入口，提供日历阅读统计与阅读分析（含年度/月度书籍排行）两个核心视图，数据取自本地阅读统计库，不改写统计逻辑、即开即看。
### 🐛 修复
- 修复插件在深度定制版 Kindle 上菜单项不显示的问题（调整菜单注入方式）。
- 修复修改阅读分析每页行数时导致阅读器闪退的问题。
### 📖 文档
- 插件菜单名称由“阅读数据”改为“阅读足迹”，与内置“阅读统计”区分。
- 已部署到 Kobo、Kindle 两台设备。
