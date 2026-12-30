# FlClash 编译期插件开发目录

本目录属于 FlClash 二次开发项目的一部分。插件源代码在构建时编译进应用，应用运行时通过独立的 .flplugin 清单管理安装、开关和用户设置。

## 目录

    FlClash-Plugins/
    ├── flclash_plugin_api/        宿主和插件共用的稳定 API
    └── DLUT校园网增强/
        ├── pubspec.yaml
        ├── lib/                   三个网络模块的实际实现
        ├── DLUT校园网增强.flplugin  用户导入的清单
        └── README.md

删除这个开发目录不会影响已经编译完成的 FlClash，因为插件实现已经被编译进程序。删除目录后，运行中的软件仍然可以使用已经导入的插件配置。重新编译或继续开发时需要保留它。

## 两层架构

FlClash 本体提供插件 API、编译期注册、生命周期、配置应用、权限边界和回滚。

DLUT校园网增强包包含三个功能模块的实际 Dart 实现：

- VMess WebSocket 直连兼容性补丁。
- 多 HTTPS 测速站连接诊断。
- 使用同一配置中已验证 Hysteria2 入口的智能中转。

DLUT校园网增强.flplugin 只保存名称、版本、模块参数和用户开关。它不承载 Dart 源代码。当前插件属于编译期插件，新增代码插件需要重新构建 FlClash。

## 新增编译期插件

1. 复制 DLUT校园网增强目录。
2. 为新包设置独立的 Dart 包名和插件 ID。
3. 使用 flclash_plugin_api 实现 FlClashExtensionPlugin。
4. 在 lib/extensions/registry.dart 注册插件实例。
5. 在宿主侧补充新模块的清单校验、界面翻译和测试。
6. 运行 flutter pub get、flutter analyze --no-fatal-infos 和对应测试。

已经编译出的应用不能通过普通 JSON 文件动态执行新的 Dart 代码。若后续需要不重新构建就安装新代码插件，需要另外设计 Wasm、动态库或其他受限运行时插件机制。
