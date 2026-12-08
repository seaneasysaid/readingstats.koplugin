local _ = require("gettext")
-- 注意：不要在 _meta.lua 里写 name 字段，PluginLoader 会打 deprecation 警告并忽略它；
-- 插件的内部名取自目录名 / 类里的 name 字段。
-- version 只用于「关于」里显示，和 main.lua 的 PLUGIN_VERSION 两处保持一致。
return {
    fullname = _("阅读足迹"),
    version = "1.0.8",
    description = _([[轻量版阅读统计：阅读报告、日历阅读统计、阅读热力图与阅读分析，全部数据在本机计算。]]),
}
