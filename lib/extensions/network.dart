import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dlut_campus_plugin/dlut_campus_plugin.dart';
import 'package:fl_clash/common/recipe.dart';
import 'package:fl_clash/common/yaml.dart';
import 'package:flclash_plugin_api/flclash_plugin_api.dart';

import 'catalog.dart';
import 'registry.dart';

typedef Probe = PluginProbe;
typedef Sample = PluginSample;
typedef Node = PluginNode;

List<Node> inspectDocument(String document) {
  // 功能：从宿主预览文档提取插件 API 需要的节点元数据。
  // 参数：document 为 Concord 预览的 YAML 文档。
  // 返回值：[List<Node>, Shape: (N,)] 返回节点位置、身份摘要和可修改状态。
  final root = loadPlainYaml(document);
  if (root is! Map || root['proxies'] is! List) return const [];
  final result = <Node>[];
  final seen = <String>{};
  for (final (i, raw) in (root['proxies'] as List).indexed) {
    if (raw is! Map || raw['name'] is! String || raw['type'] is! String) {
      continue;
    }
    final name = raw['name'] as String;
    if (!seen.add(name)) return const [];
    final ws = raw['ws-opts'];
    final headers = ws is Map ? ws['headers'] : null;
    bool hasAgent(Object? value) {
      // 功能：判断请求头映射中是否已经存在 User-Agent。
      // 参数：value 为待检查的请求头对象。
      // 返回值：[bool, Shape: 标量] 存在任意大小写形式的 User-Agent 时返回真。
      return value != null &&
          (value is! Map ||
              value.keys.any(
                (key) => key.toString().toLowerCase() == 'user-agent',
              ));
    }

    final type = raw['type'] as String;
    final key = sha256
        .convert(
          utf8.encode(
            jsonEncode([
              name,
              type,
              raw['server'],
              raw['port'],
              raw['network'],
            ]),
          ),
        )
        .toString();
    result.add(
      PluginNode(
        name: name,
        type: type,
        index: i,
        key: key,
        customizable:
            raw['network'] == 'ws' &&
            ws is Map &&
            !hasAgent(headers) &&
            !hasAgent(raw['ws-headers']),
        chained: raw['dialer-proxy'] != null && raw['dialer-proxy'] != '',
      ),
    );
  }
  return result;
}

bool sameEndpoints(List<Node> previous, List<Node> current) {
  // 功能：检查同一档案重新加载时节点和已有中转状态是否改变。
  // 参数：previous 为上次节点快照，current 为本次节点快照。
  // 返回值：[bool, Shape: 标量] 两份快照保持相同顺序和状态时返回真。
  if (previous.length != current.length) return false;
  for (final (i, node) in current.indexed) {
    if (node.key != previous[i].key || node.chained != previous[i].chained) {
      return false;
    }
  }
  return true;
}

List<PatchEntry> extensionPatch(
  List<Node> nodes,
  ExtensionCatalog catalog,
  Map<String, String> routes,
  String client,
) {
  // 功能：调用构建期插件并转换为宿主配方补丁。
  // 参数：nodes 为宿主节点快照，catalog 为安装目录，routes 为已验证中转摘要，client 为应用标识。
  // 返回值：[List<PatchEntry>, Shape: (K,)] 仅返回插件生成的条件补丁。
  final binding = activeExtensionBinding(catalog);
  if (binding == null) return const [];
  final changes = <PatchEntry>[];
  for (final patch in binding.plugin.buildPatches(
    nodes: nodes,
    settings: binding.settings,
    routes: routes,
    client: client,
  )) {
    changes.add(
      PatchEntry.replace(
        patch.path,
        patch.value,
        condition: PatchCondition.equals([
          'proxies',
          patch.path[1],
          'name',
        ], patch.nodeName),
      ),
    );
  }
  return changes;
}

Future<Sample> probeSites(
  Probe probe,
  String name,
  Iterable<String> urls,
  int timeout,
) async {
  // 功能：调用当前构建期插件的多站点测速实现。
  // 参数：probe 为宿主延迟接口，name 为节点名，urls 为候选地址，timeout 为每站毫秒上限。
  // 返回值：[Sample, Shape: (delay, site)] 返回插件选择的测速结果。
  return dlutCampusPlugin.probeSites(
    probe: probe,
    name: name,
    urls: urls,
    timeout: timeout,
  );
}

class NetworkSurvey {
  NetworkSurvey({
    required this.nodes,
    required this.catalog,
    required this.probe,
    required this.apply,
    required this.progress,
  }) : _runner = _runnerOf(
         nodes: nodes,
         catalog: catalog,
         probe: probe,
         apply: apply,
         progress: progress,
       );

  final List<Node> nodes;
  final ExtensionCatalog catalog;
  final Probe probe;
  final Future<void> Function(Map<String, String>) apply;
  final void Function() progress;
  final PluginSurveyRunner _runner;

  Map<String, Sample> get samples => _runner.samples;
  Map<String, String> get routes => _runner.routes;
  Set<String> get direct => _runner.direct;
  bool get cancelled => _runner.cancelled;

  set cancelled(bool value) {
    // 功能：向构建期插件转发取消状态。
    // 参数：value 为是否取消检测。
    _runner.cancelled = value;
  }

  Future<void> run() {
    // 功能：启动构建期插件提供的网络诊断任务。
    // 返回值：[Future<void>, Shape: 标量] 完成后保留检测结果和已验证路由。
    return _runner.run();
  }

  static PluginSurveyRunner _runnerOf({
    required List<Node> nodes,
    required ExtensionCatalog catalog,
    required Probe probe,
    required Future<void> Function(Map<String, String>) apply,
    required void Function() progress,
  }) {
    // 功能：为当前安装目录选择对应的编译期插件实现。
    // 参数：nodes、catalog、probe、apply、progress 分别为节点、开关和宿主回调。
    // 返回值：[PluginSurveyRunner, Shape: 标量] 返回插件任务或空任务。
    final binding = activeExtensionBinding(catalog);
    if (binding == null) return _EmptySurvey(nodes);
    return binding.plugin.createSurvey(
      nodes: nodes,
      settings: binding.settings,
      probe: probe,
      apply: apply,
      progress: progress,
    );
  }
}

class _EmptySurvey implements PluginSurveyRunner {
  _EmptySurvey(this.nodes);

  @override
  final List<Node> nodes;

  @override
  final samples = <String, Sample>{};

  @override
  final routes = <String, String>{};

  @override
  final direct = <String>{};

  @override
  bool cancelled = false;

  @override
  Future<void> run() async {
    // 功能：在没有构建期实现时安全结束任务。
    // 返回值：[Future<void>, Shape: 标量] 不修改配置并完成任务。
  }
}
