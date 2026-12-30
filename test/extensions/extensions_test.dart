import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/extensions/catalog.dart';
import 'package:fl_clash/extensions/network.dart';
import 'package:flutter_test/flutter_test.dart';

const fixture =
    r'''{"schema":1,"id":"edu.dlut.campus","version":"1.0.0","name":"测试插件","nameEn":"Test Extension","dashboard":true,"modules":[{"kind":"websocket","enabled":true,"types":["vmess"],"agent":"client"},{"kind":"diagnostics","enabled":true,"sites":["cloudflare","gstatic"],"timeoutMs":8000},{"kind":"relay","enabled":false,"targets":["anytls","vmess"],"entrances":["hysteria2"],"attempts":2}]}''';

const profile = '''
proxies:
  - {name: A, type: vmess, network: ws, ws-opts: {headers: {Host: example.org}}}
  - {name: B, type: anytls}
  - {name: Fast, type: hysteria2}
  - {name: Slow, type: hysteria2}
  - {name: C, type: vmess, network: ws, ws-opts: {headers: {user-Agent: configured}}}
  - {name: D, type: anytls, dialer-proxy: Slow}
  - {name: E, type: vmess, network: tcp}
  - {name: F, type: hysteria2, dialer-proxy: Fast}
''';

ClientExtension parse([String text = fixture]) {
  // 从内存解析测试包，不依赖插件开发目录。
  return ClientExtension.decode(utf8.encode(text));
}

void main() {
  // 验证声明校验、独立安装、条件补丁和动态选路。
  final nodes = inspectDocument(profile);
  final ext = parse().toggle(true).toggle(true, Capability.relay);
  final enabled = const ExtensionCatalog().put(ext);

  test(
    'import starts disabled and survives source deletion and reboot',
    () async {
      // 删除临时开发文件后，只靠内部副本恢复安装状态和用户开关。
      final root = await Directory.systemTemp.createTemp('extension_test_');
      addTearDown(() async {
        // 清理本次创建的独立测试目录。
        await root.delete(recursive: true);
      });
      final file = File('${root.path}/data/installed-plugins/registry.v1.json');
      final src = File('${root.path}/source.flplugin');
      await src.writeAsString(fixture);
      final input = ClientExtension.decode(await src.readAsBytes());
      expect(input.enabled, isFalse);
      expect(input.modules[Capability.relay]!.enabled, isFalse);
      await enabled.save(file);
      await src.delete();
      expect(await file.readAsString(), isNot(contains('source.flplugin')));
      final restored = await ExtensionCatalog.load(file);
      expect(restored.active(Capability.relay), isNotNull);
      expect(restored.items[ext.id]!.toJson(), ext.toJson());
      await restored.remove(ext.id).save(file);
      expect((await ExtensionCatalog.load(file)).items, isEmpty);
      await file.writeAsString('[');
      await expectLater(ExtensionCatalog.load(file), throwsFormatException);
    },
  );
  test('rejects unknown content, oversized packages and unsafe settings', () {
    // 不允许在数据包中注入可执行内容、任意地址或异常路由。
    for (final bad in [
      fixture.replaceFirst('edu.dlut.campus', '../ext'),
      fixture.replaceFirst('"schema":1', '"schema":2'),
      fixture.replaceFirst('"schema":1', '"schema":1,"script":"run"'),
      fixture.replaceFirst('websocket', 'shell'),
      fixture.replaceFirst('cloudflare', 'arbitrary.example'),
      fixture.replaceFirst('gstatic', 'cloudflare'),
      fixture.replaceFirst('8000', '9000'),
      fixture.replaceFirst('hysteria2', 'anytls'),
      fixture.replaceFirst('"attempts":2', '"attempts":0'),
      fixture.replaceFirst('测试插件', '\u202e名称'),
    ]) {
      expect(() {
        // 应在安装前拒绝格式错误的包。
        parse(bad);
      }, throwsFormatException);
    }
    expect(() {
      // 超限文件不进入反序列化。
      ClientExtension.decode(List.filled(maxExtensionBytes + 1, 32));
    }, throwsFormatException);
  });
  test(
    'enforces exclusive active capabilities, supports multiple installs',
    () {
      // 允许多个包同时安装和独立卸载。
      final other = parse(fixture.replaceFirst('edu.dlut.campus', 'test.other'));
      expect(enabled.put(other).items, hasLength(2));
      expect(() {
        // 两个包不能同时接管相同能力。
        enabled.put(other.toggle(true));
      }, throwsStateError);
      expect(enabled.put(parse()).active(Capability.websocket), isNull);
    },
  );

  test('patch is conditional and preserves configured headers and chains', () {
    // 确认不改用户写入的标识、已中转节点和非 WebSocket 节点。
    final routes = {
      nodes[1].key: nodes[2].key,
      nodes[5].key: nodes[2].key,
      nodes[4].key: nodes[7].key,
    };
    final patch = extensionPatch(nodes, enabled, routes, 'Client/1');
    expect(patch, hasLength(2));
    expect(patch.first.toJson(), {
      'op': 'replace',
      'path': '/proxies/0/ws-opts/headers/User-Agent',
      'value': 'Client/1',
      'if': {'path': '/proxies/0/name', 'is': 'A'},
    });
    expect(patch.last.toJson()['path'], '/proxies/1/dialer-proxy');
    expect(patch.last.value, 'Fast');
    expect(
      extensionPatch(nodes, const ExtensionCatalog(), routes, 'x'),
      isEmpty,
    );
    final changed = inspectDocument(
      profile.replaceFirst('name: B', 'server: example.org, name: B'),
    );
    expect(extensionPatch(changed, enabled, routes, 'x'), hasLength(1));
    expect(
      inspectDocument(profile.replaceFirst('name: A', 'name: B')),
      isEmpty,
    );
    expect(inspectDocument('proxies: []'), isEmpty);
    expect(sameEndpoints(nodes, changed), isFalse);
    expect(sameEndpoints(nodes, inspectDocument(profile)), isTrue);
  });

  test('validates each relay and drops unverified routes', () async {
    // 首站失败时先换站，失败目标才试中转，并撤销验证失败的临时路由。
    final commits = <Map<String, String>>[];
    final job = NetworkSurvey(
      nodes: nodes,
      catalog: enabled,
      probe: (name, url, timeout) async {
        // 功能：模拟可复测的 HTTPS 结果与部分可用入口。
        // 参数：name 为节点，url 为站点，timeout 为毫秒上限。
        // 返回值：[Future<int>, Shape: 标量] 模拟延迟或失败码。
        expect(timeout, 8000);
        if (name == 'A') return url == testSites['gstatic'] ? 130 : -1;
        if (name == 'Fast') return 10;
        if (name == 'Slow') return 80;
        if (name == 'F') return 1;
        if (name == 'B' && commits.length == 2) return 72;
        return -1;
      },
      apply: (routes) async {
        // 记录每轮实际生效的路由。
        commits.add(routes);
      },
      progress: () {
        // 测试直接读取结果，无需界面刷新。
      },
    );
    await job.run();
    expect(job.samples['A']!.site, testSites['gstatic']);
    expect(job.direct, {'A', 'Fast', 'Slow', 'F'});
    expect(commits, hasLength(3));
    expect(
      commits.first.keys,
      unorderedEquals([nodes[1].key, nodes[4].key, nodes[6].key]),
    );
    expect(commits.first.values, everyElement(nodes[2].key));
    expect(commits[1].values, everyElement(nodes[3].key));
    expect(commits.last, {nodes[1].key: nodes[3].key});
    expect(job.routes, commits.last);
    expect(job.samples['B']!.delay, 72);
  });

  test('all timeouts and cancellation cannot create a relay', () async {
    // 没有入口或已切换配置时不得更新任何路由。
    for (final cancel in [true, false]) {
      late NetworkSurvey job;
      job = NetworkSurvey(
        nodes: nodes,
        catalog: enabled,
        probe: (name, url, timeout) async {
          // 模拟全量超时或首批测试取消。
          job.cancelled = cancel;
          return -1;
        },
        apply: (routes) async {
          // 禁止盲目写入无效的入口。
          fail('unexpected route');
        },
        progress: () {
          // 结果在任务结束后一并核对。
        },
      );
      await job.run();
      expect(job.routes, isEmpty);
      expect(job.samples, hasLength(cancel ? 0 : nodes.length));
    }
  });
}
