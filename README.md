# FlClash · DLUT 校园网增强版

**仅提供 Windows x64 版本，仅供交流学习使用。**

这是基于 FlClash 0.9.7 的二次开发版本，仅针对大连理工大学（DLUT）校园网的连接问题。如果同一订阅中的节点在手机热点下可用，切换到校园网后却频繁超时，可以用本版新增的「DLUT校园网增强」插件诊断和改善连接。

## 下载

首次安装请下载 **Windows 安装程序和插件清单**。已安装本仓库 [v0.9.7-pre.5 预发布版](https://github.com/cricosly/FlClash/releases/tag/v0.9.7-pre.5) 的用户只需下载第 2 个。

| 文件 | 下载方式 |
| --- | --- |
| 1. Windows x64 安装程序 | 点击下载 [FlClash-0.9.7-pre.5-windows-amd64-setup.exe](https://github.com/cricosly/FlClash/releases/download/v0.9.7-pre.5/FlClash-0.9.7-pre.5-windows-amd64-setup.exe) |
| 2. 插件清单 v1.0.0 | 打开 [DLUT校园网增强.flplugin](https://github.com/cricosly/FlClash/blob/v0.9.7-pre.5/FlClash-Plugins/DLUT校园网增强/DLUT校园网增强.flplugin)，点击文件右上角的下载按钮（Download raw file） |

请保留 `.flplugin` 后缀，无需再下载 ZIP 或源码。上游原版未集成本插件，请使用上表中的安装程序。

## 首次使用

1. 运行 **`.exe` 安装程序**，按提示完成安装并打开 FlClash。
2. 在 **「配置」** 页点击「＋」，选择「链接」粘贴自己的订阅地址，或选择「文件」导入本地配置。选中要使用的配置。本项目不提供订阅和节点。
3. 打开侧边栏 **「插件」**，拖入 `DLUT校园网增强.flplugin`，或点击顶部区域选择文件。核对名称和版本后点击「导入」。
4. **导入后插件默认停用**。在「插件」页打开「DLUT校园网增强」总开关，初次使用建议保留三个模块的默认设置。
5. 在 **「仪表盘」** 启动内核，按需打开「系统代理」。进入 **「代理」** 页，点击右上角的闪电按钮测试延迟，再选择节点。
6. 如需逐个查看节点的测试结果，在 **「插件」** 页点击「重新检测当前配置」，完成后查看「最近一次检测」。

## 新增功能与实现

- **插件管理** 支持拖放导入、文件选择、更新、启停和卸载。插件代码随本版 FlClash 编译，`.flplugin` 只保存插件信息和模块参数。导入后应用会保存副本，可以删除下载的清单文件。
- **仪表盘快捷开关** 位于页面顶部，与「插件」页共用一个总开关。各模块可在「插件」页单独设置，关闭总开关后保留这些设置。

| DLUT 插件模块 | 总开关打开后的默认状态 | 工作方式 |
| --- | --- | --- |
| 直连兼容性增强 | 开启 | 为没有自定义 `User-Agent` 的 VMess WebSocket 节点补充 FlClash 客户端标识，保留已有的请求头。 |
| 智能连接诊断 | 开启 | 原测速站请求失败时，按顺序用 Cloudflare、Gstatic 复测，跳过原站，成功后标注响应站点。 |
| 智能中转 | 关闭 | 对直连失败的 AnyTLS、VMess 节点，最多尝试同一配置中两个已测通的 Hysteria2 入口。只保留复测成功的临时路由，可能增加流量消耗。 |

插件只对当前运行配置临时应用连接调整，保留原始订阅内容。直连兼容性增强和智能中转目前只处理配置中直接列出的节点。

## 如何判断效果

- **看到 `126 ms · cloudflare`** 表示该节点访问备用测速站 Cloudflare 用时 126 毫秒。`cloudflare` 是测速站名称，单凭这个标记无法判断是否使用了中转。
- **显示「超时」** 表示本次测速未能及时收到响应。可在「仪表盘」关闭增强，保持配置、节点和网络不变，再测一次并对比实际访问体验。
- **没有可用的 Hysteria2 入口时**，智能中转无法生效。直连兼容性增强和智能连接诊断仍可独立使用。

## 项目来源

基于上游 [concord-net/FlClash](https://github.com/concord-net/FlClash) 0.9.7（[基线提交 `3bd22c49`](https://github.com/concord-net/FlClash/commit/3bd22c49e67c1ae805a6278d102bd317435ad844)）继续开发，保留原有配置管理、规则分流和代理组等功能。本分支独立发布，沿用 [GPL-3.0 许可证](LICENSE)。

[插件源码](FlClash-Plugins/DLUT校园网增强) · [插件接口](FlClash-Plugins/flclash_plugin_api) · [宿主实现](lib/extensions)
