import 'package:flclash_plugin_api/flclash_plugin_api.dart';

const dlutTestSites = {
  'cloudflare': 'https://cp.cloudflare.com/generate_204',
  'gstatic': 'https://www.gstatic.com/generate_204',
};

final dlutCampusPlugin = DlutCampusPlugin();

class DlutCampusPlugin implements FlClashExtensionPlugin {
  @override
  String get id => 'edu.dlut.campus';

  @override
  List<PluginPatch> buildPatches({
    required List<PluginNode> nodes,
    required PluginSettings settings,
    required Map<String, String> routes,
    required String client,
  }) {
    // 功能：根据插件开关生成 VMess 兼容性和临时中转补丁。
    // 参数：nodes 为宿主解析的节点快照，settings 为模块开关，routes 为已验证中转摘要，client 为客户端标识。
    // 返回值：[List<PluginPatch>, Shape: (N,)] 仅返回带节点名称条件的临时补丁。
    final websocket = settings.active('websocket');
    final relay = settings.active('relay');
    final byKey = {for (final node in nodes) node.key: node};
    final patches = <PluginPatch>[];
    for (final node in nodes) {
      if (websocket != null &&
          node.customizable &&
          websocket.list('types').contains(node.type)) {
        patches.add(
          PluginPatch.replace(
            path: [
              'proxies',
              node.index.toString(),
              'ws-opts',
              'headers',
              'User-Agent',
            ],
            value: client,
            nodeName: node.name,
          ),
        );
      }
      final via = byKey[routes[node.key]];
      if (relay != null &&
          !node.chained &&
          via != null &&
          via != node &&
          !via.chained &&
          relay.list('targets').contains(node.type) &&
          relay.list('entrances').contains(via.type)) {
        patches.add(
          PluginPatch.replace(
            path: ['proxies', node.index.toString(), 'dialer-proxy'],
            value: via.name,
            nodeName: node.name,
          ),
        );
      }
    }
    return patches;
  }

  @override
  Future<PluginSample> probeSites({
    required PluginProbe probe,
    required String name,
    required Iterable<String> urls,
    required int timeout,
  }) async {
    // 功能：按插件声明的顺序尝试 HTTPS 测速站。
    // 参数：probe 为宿主延迟接口，name 为节点名，urls 为候选地址，timeout 为每站毫秒上限。
    // 返回值：[PluginSample, Shape: (delay, site)] 返回第一个成功结果或最后一次失败结果。
    PluginSample last = (delay: -2, site: '');
    for (final url in urls.toSet()) {
      final delay = await probe(name, url, timeout);
      last = (delay: delay, site: url);
      if (delay > 0) break;
    }
    return last;
  }

  @override
  PluginSurveyRunner createSurvey({
    required List<PluginNode> nodes,
    required PluginSettings settings,
    required PluginProbe probe,
    required PluginRouteApply apply,
    required void Function() progress,
  }) {
    // 功能：创建校园网诊断和中转检测任务。
    // 参数：nodes 为节点快照，settings 为模块配置，probe 为宿主延迟接口，apply 为临时配置回调，progress 为进度回调。
    // 返回值：[PluginSurveyRunner, Shape: 标量] 可取消的节点检测任务。
    return DlutNetworkSurvey(
      nodes: nodes,
      settings: settings,
      plugin: this,
      probe: probe,
      apply: apply,
      progress: progress,
    );
  }
}

class DlutNetworkSurvey implements PluginSurveyRunner {
  DlutNetworkSurvey({
    required this.nodes,
    required this.settings,
    required this.plugin,
    required this.probe,
    required this.apply,
    required this.progress,
  });

  @override
  final List<PluginNode> nodes;
  final PluginSettings settings;
  final DlutCampusPlugin plugin;
  final PluginProbe probe;
  final PluginRouteApply apply;
  final void Function() progress;

  @override
  final samples = <String, PluginSample>{};
  @override
  final routes = <String, String>{};
  @override
  final direct = <String>{};
  @override
  bool cancelled = false;

  Future<void> _test(List<PluginNode> list) async {
    // 功能：限制并行数量并保存每个节点的真实测速站点。
    // 参数：list 为本轮需要探测的节点。
    // 返回值：[Future<void>, Shape: 标量] 所有未取消的节点完成后返回。
    final diagnostics = settings.active('diagnostics');
    final urls = diagnostics?.list('sites') ?? const ['cloudflare'];
    final timeout = diagnostics?.integer('timeoutMs', 8000) ?? 8000;
    var index = 0;

    Future<void> worker() async {
      // 功能：从共享索引中领取节点并执行多站点复核。
      // 返回值：[Future<void>, Shape: 标量] 当前并发槽完成后返回。
      while (index < list.length && !cancelled) {
        final node = list[index++];
        final result = await plugin.probeSites(
          probe: probe,
          name: node.name,
          urls: [for (final key in urls) dlutTestSites[key]!],
          timeout: timeout,
        );
        if (cancelled) return;
        samples[node.name] = result;
        progress();
      }
    }

    await Future.wait([for (var i = 0; i < 4; i++) worker()]);
  }

  @override
  Future<void> run() async {
    // 功能：先验证直连，再为失败节点选择已验证入口并撤销失败路由。
    // 返回值：[Future<void>, Shape: 标量] 完成后保留已验证的中转摘要。
    await _test(nodes);
    if (cancelled) return;
    for (final node in nodes) {
      if (samples[node.name]!.delay > 0) direct.add(node.name);
    }
    final relay = settings.active('relay');
    if (relay == null) return;
    final candidates =
        [
          for (final node in nodes)
            if (!node.chained &&
                direct.contains(node.name) &&
                relay.list('entrances').contains(node.type))
              node,
        ]..sort((a, b) {
          // 优先尝试低延迟入口。
          return samples[a.name]!.delay.compareTo(samples[b.name]!.delay);
        });
    var pending = [
      for (final node in nodes)
        if (!node.chained &&
            !direct.contains(node.name) &&
            relay.list('targets').contains(node.type))
          node,
    ];
    for (final hop in candidates.take(relay.integer('attempts', 1))) {
      if (pending.isEmpty || cancelled) break;
      for (final node in pending) {
        routes[node.key] = hop.key;
      }
      await apply(Map.unmodifiable(routes));
      if (cancelled) return;
      await _test(pending);
      if (cancelled) return;
      pending = [
        for (final node in pending)
          if (samples[node.name]!.delay <= 0) node,
      ];
      for (final node in pending) {
        routes.remove(node.key);
      }
    }
    if (!cancelled && pending.isNotEmpty && candidates.isNotEmpty) {
      await apply(Map.unmodifiable(routes));
    }
  }
}
