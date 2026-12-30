/// FlClash 编译期插件使用的最小宿主 API。
library;

typedef PluginSample = ({int delay, String site});
typedef PluginProbe =
    Future<int> Function(String name, String url, int timeout);
typedef PluginRouteApply = Future<void> Function(Map<String, String> routes);

class PluginNode {
  const PluginNode({
    required this.name,
    required this.type,
    required this.index,
    required this.customizable,
    required this.chained,
    required this.key,
  });

  final String name;
  final String type;
  final int index;
  final bool customizable;
  final bool chained;
  final String key;
}

class PluginModuleSettings {
  const PluginModuleSettings({required this.enabled, required this.values});

  final bool enabled;
  final Map<String, Object?> values;

  List<String> list(String field) {
    // 功能：读取插件模块中的字符串列表配置。
    // 参数：field 为模块声明中的字段名。
    // 返回值：[List<String>, Shape: (N,)] 返回不可变字符串列表。
    return List.unmodifiable((values[field] as List).cast<String>());
  }

  int integer(String field, int fallback) {
    // 功能：读取插件模块中的整数配置并在类型不符时使用默认值。
    // 参数：field 为字段名，fallback 为默认整数。
    // 返回值：[int, Shape: 标量] 模块配置中的整数值。
    final value = values[field];
    return value is int ? value : fallback;
  }
}

class PluginSettings {
  const PluginSettings(this.modules);

  final Map<String, PluginModuleSettings> modules;

  PluginModuleSettings? active(String kind) {
    // 功能：获取当前插件中已开启的模块配置。
    // 参数：kind 为宿主能力名称。
    // 返回值：[PluginModuleSettings?, Shape: 标量] 开启时返回配置，否则返回空值。
    final module = modules[kind];
    return module?.enabled == true ? module : null;
  }
}

class PluginPatch {
  const PluginPatch.replace({
    required this.path,
    required this.value,
    required this.nodeName,
  });

  final List<String> path;
  final Object? value;
  final String nodeName;
}

abstract interface class FlClashExtensionPlugin {
  String get id;

  List<PluginPatch> buildPatches({
    required List<PluginNode> nodes,
    required PluginSettings settings,
    required Map<String, String> routes,
    required String client,
  });

  Future<PluginSample> probeSites({
    required PluginProbe probe,
    required String name,
    required Iterable<String> urls,
    required int timeout,
  });

  PluginSurveyRunner createSurvey({
    required List<PluginNode> nodes,
    required PluginSettings settings,
    required PluginProbe probe,
    required PluginRouteApply apply,
    required void Function() progress,
  });
}

abstract interface class PluginSurveyRunner {
  List<PluginNode> get nodes;
  Map<String, PluginSample> get samples;
  Map<String, String> get routes;
  Set<String> get direct;
  bool get cancelled;
  set cancelled(bool value);

  Future<void> run();
}
