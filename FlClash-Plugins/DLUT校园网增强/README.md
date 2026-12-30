# DLUT校园网增强

这是 FlClash 的第一个编译期插件。实现代码在 lib/src/dlut_campus_plugin.dart，清单在 DLUT校园网增强.flplugin。

## 模块

- websocket 为没有自定义 User-Agent 的 VMess WebSocket 节点追加 FlClash 客户端标识。
- diagnostics 按清单中的公共 HTTPS 测速站顺序复核失败节点。
- relay 仅为直连失败的目标尝试当前配置中已经验证成功的 Hysteria2 入口，并在再次失败时回收临时路由。

默认开启 WebSocket 兼容性和连接诊断，智能中转默认关闭。中转可能增加流量消耗。

插件实现只接收宿主提供的节点元数据、模块配置、测速接口和临时路由回调，不读取订阅 URL、账号或密码。当前版本只处理宿主预览文档中内联的代理节点。
