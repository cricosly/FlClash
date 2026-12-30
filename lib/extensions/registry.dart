import 'package:dlut_campus_plugin/dlut_campus_plugin.dart';
import 'package:flclash_plugin_api/flclash_plugin_api.dart';

import 'catalog.dart';

final Map<String, FlClashExtensionPlugin> compiledExtensionPlugins = {
  dlutCampusPlugin.id: dlutCampusPlugin,
};

({FlClashExtensionPlugin plugin, PluginSettings settings})?
activeExtensionBinding(ExtensionCatalog catalog) {
  // 功能：将已安装插件绑定到构建期注册的实现。
  // 参数：catalog 为用户已安装的插件目录。
  // 返回值：[({FlClashExtensionPlugin, PluginSettings})?, Shape: 标量] 返回首个已启用实现及其模块设置。
  for (final extension in catalog.items.values) {
    if (!extension.enabled) continue;
    final plugin = compiledExtensionPlugins[extension.id];
    if (plugin == null) continue;
    final settings = PluginSettings({
      for (final entry in extension.modules.entries)
        entry.key.name: PluginModuleSettings(
          enabled: entry.value.enabled,
          values: entry.value.values,
        ),
    });
    return (plugin: plugin, settings: settings);
  }
  return null;
}
