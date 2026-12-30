import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/file.dart';

const maxExtensionBytes = 64 * 1024;

enum Capability { websocket, diagnostics, relay }

const testSites = {
  'cloudflare': 'https://cp.cloudflare.com/generate_204',
  'gstatic': 'https://www.gstatic.com/generate_204',
};

void _check(bool valid) {
  // 拒绝不支持的包字段，避免安装后静默忽略请求的功能。
  if (!valid) throw const FormatException('Invalid extension');
}

List<String> _choices(Object? raw, Iterable<String> options) {
  // 功能：读取非空且无重复的白名单选项。
  // 参数：raw 是包内数组，options 为宿主允许的取值。
  // 返回值：[List<String>, Shape: (N,)] 保持输入顺序的选项。
  _check(raw is List && raw.isNotEmpty && raw.every(options.contains));
  final values = (raw as List).cast<String>().toSet();
  _check(values.length == raw.length);
  return List.unmodifiable(values);
}

class ExtensionModule {
  const ExtensionModule._(this.kind, this.enabled, this.values);

  final Capability kind;
  final bool enabled;
  final Map<String, Object?> values;

  factory ExtensionModule.parse(Map<String, dynamic> data) {
    // 功能：校验单个模块的配置与权限边界。
    // 参数：data 是 JSON 描述对象。
    // 返回值：[ExtensionModule, Shape: 标量] 已验证的不可变模块配置。
    final kind = Capability.values.where((k) {
      // 仅允许宿主已实现的功能。
      return k.name == data['kind'];
    }).firstOrNull;
    _check(kind != null && data['enabled'] is bool);
    final extra = {...data}
      ..remove('kind')
      ..remove('enabled');
    switch (kind!) {
      case Capability.websocket:
        _check(extra.length == 2 && extra['agent'] == 'client');
        extra['types'] = _choices(extra['types'], const ['vmess', 'vless']);
      case Capability.diagnostics:
        _check(extra.length == 2);
        extra['sites'] = _choices(extra['sites'], testSites.keys);
        final timeout = extra['timeoutMs'];
        _check(timeout is int && timeout >= 1000 && timeout <= 8000);
      case Capability.relay:
        _check(extra.length == 3);
        extra['targets'] = _choices(extra['targets'], const [
          'vmess',
          'vless',
          'anytls',
          'trojan',
          'ss',
        ]);
        extra['entrances'] = _choices(extra['entrances'], const [
          'hysteria2',
          'tuic',
        ]);
        final attempts = extra['attempts'];
        _check(attempts is int && attempts > 0 && attempts <= 3);
    }
    return ExtensionModule._(
      kind,
      data['enabled'] as bool,
      Map.unmodifiable(extra),
    );
  }

  List<String> list(String field) {
    // 获取模块中的字符串选项。
    return List.unmodifiable((values[field] as List).cast<String>());
  }

  ExtensionModule withEnabled(bool value) {
    // 复制模块并更新开关。
    return ExtensionModule._(kind, value, values);
  }

  Map<String, Object?> toJson() {
    // 序列化模块参数和用户选项。
    return {'kind': kind.name, 'enabled': enabled, ...values};
  }
}

class ClientExtension {
  const ClientExtension._(
    this.id,
    this.name,
    this.nameEn,
    this.version,
    this.dashboard,
    this.modules,
    this.enabled,
  );
  final String id;
  final String name;
  final String nameEn;
  final String version;
  final bool dashboard;
  final Map<Capability, ExtensionModule> modules;
  final bool enabled;

  factory ClientExtension.decode(List<int> bytes) {
    // 功能：检查单文件插件的大小、版本、显示名称及模块定义。
    // 参数：bytes 是用户选择或拖入的 UTF-8 JSON 文件。
    // 返回值：[ClientExtension, Shape: 标量] 新导入插件默认停用。
    _check(bytes.isNotEmpty && bytes.length <= maxExtensionBytes);
    final d = jsonDecode(utf8.decode(bytes));
    _check(
      d is Map<String, dynamic> &&
          d.length == 7 &&
          d['schema'] is int &&
          d['schema'] == 1,
    );
    String field(String key) {
      // 限制显示文字及标识符，拒绝控制字符和双向排版覆盖字符。
      final v = d[key];
      _check(
        v is String &&
            v.trim().isNotEmpty &&
            v.length <= 60 &&
            !RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]').hasMatch(v),
      );
      return v as String;
    }

    final id = field('id');
    final version = field('version');
    _check(RegExp(r'^[a-z][a-z0-9]*(?:[.-][a-z0-9]+)+$').hasMatch(id));
    _check(RegExp(r'^\d{1,6}\.\d{1,6}\.\d{1,6}$').hasMatch(version));
    final raw = d['modules'];
    _check(
      d['dashboard'] is bool &&
          raw is List &&
          raw.isNotEmpty &&
          raw.length <= Capability.values.length,
    );
    final modules = <Capability, ExtensionModule>{};
    for (final item in raw as List) {
      _check(item is Map<String, dynamic>);
      final m = ExtensionModule.parse(item as Map<String, dynamic>);
      _check(!modules.containsKey(m.kind));
      modules[m.kind] = m;
    }
    return ClientExtension._(
      id,
      field('name'),
      field('nameEn'),
      version,
      d['dashboard'] as bool,
      Map.unmodifiable(modules),
      false,
    );
  }

  ClientExtension toggle(bool value, [Capability? kind]) {
    // 功能：切换插件总开关或指定模块。
    // 参数：value 为目标状态，kind 为可选模块。
    // 返回值：[ClientExtension, Shape: 标量] 其余设置不变的插件快照。
    final next = kind == null
        ? modules
        : Map<Capability, ExtensionModule>.unmodifiable({
            ...modules,
            kind: modules[kind]!.withEnabled(value),
          });
    return ClientExtension._(
      id,
      name,
      nameEn,
      version,
      dashboard,
      next,
      kind == null ? value : enabled,
    );
  }

  Map<String, Object?> toJson() {
    // 保存完整插件副本，不保留导入文件路径。
    return {
      'schema': 1,
      'id': id,
      'name': name,
      'nameEn': nameEn,
      'version': version,
      'dashboard': dashboard,
      'modules': [for (final m in modules.values) m.toJson()],
    };
  }
}

class ExtensionCatalog {
  const ExtensionCatalog([this.items = const {}]);
  final Map<String, ClientExtension> items;

  ExtensionModule? active(Capability kind) {
    // 获取指定能力的唯一启用实例。
    for (final ext in items.values) {
      final m = ext.modules[kind];
      if (ext.enabled && m != null && m.enabled) return m;
    }
    return null;
  }

  ExtensionCatalog put(ClientExtension ext) {
    // 功能：安装、替换或切换插件，避免两个插件同时控制同一能力。
    // 参数：ext 是已经校验的插件副本。
    // 返回值：[ExtensionCatalog, Shape: (N,)] 无冲突的新插件集合。
    final copy = {...items, ext.id: ext};
    _check(copy.length <= 64);
    final occupied = <Capability>{};
    for (final e in copy.values) {
      if (!e.enabled) continue;
      for (final m in e.modules.values) {
        if (m.enabled && !occupied.add(m.kind)) {
          throw StateError('Capability conflict');
        }
      }
    }
    return ExtensionCatalog(Map.unmodifiable(copy));
  }

  ExtensionCatalog remove(String id) {
    // 只移除软件内部安装记录。
    return ExtensionCatalog(Map.unmodifiable({...items}..remove(id)));
  }

  Future<void> save(File file) async {
    // 原子写入独立安装目录，排除节点、凭据与临时测速结果。
    await file.writeAsStringAtomically(
      jsonEncode([
        for (final e in items.values)
          {'package': e.toJson(), 'enabled': e.enabled},
      ]),
    );
  }

  static Future<ExtensionCatalog> load(File file) async {
    // 功能：从软件自己的目录恢复安装状态，不访问开发文件夹。
    // 参数：file 为本地插件注册文件。
    // 返回值：[ExtensionCatalog, Shape: (N,)] 校验过的已安装插件。
    if (!await file.exists()) return const ExtensionCatalog();
    _check(await file.length() <= maxExtensionBytes * 65);
    final entries = jsonDecode(await file.readAsString());
    _check(entries is List && entries.length <= 64);
    var state = const ExtensionCatalog();
    for (final item in entries as List) {
      _check(item is Map && item['enabled'] is bool);
      final ext = ClientExtension.decode(
        utf8.encode(jsonEncode(item['package'])),
      );
      _check(!state.items.containsKey(ext.id));
      state = state.put(ext.toggle(item['enabled'] as bool));
    }
    return state;
  }
}
