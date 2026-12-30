import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/core.dart';
import 'package:fl_clash/extensions/catalog.dart';
import 'package:fl_clash/extensions/host.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart' hide profile;
import 'package:fl_clash/state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:riverpod/riverpod.dart';

import '../helpers/core_mocks.dart';
import '../helpers/test_profiles.dart';
import 'extensions_test.dart' show parse, profile;

void main() {
  // 使用独立的宿主容器和内核替身验证运行链路。
  TestWidgetsFlutterBinding.ensureInitialized();
  late CoreMocks mocks;
  late ProviderContainer container;
  late ExtensionHost host;
  final active = const ExtensionCatalog().put(parse().toggle(true));
  const base = Recipe(source: 'profile.yaml', hostEffects: false);

  setUp(() {
    // 禁止访问真实配置和数据库。
    mocks = coreMocks();
    container = ProviderContainer.test(
      overrides: [
        coreHandlerProvider.overrideWithValue(mocks.controller),
        profilesProvider.overrideWith(() {
          // 创建空白测试档案集。
          return TestProfiles([]);
        }),
        currentProfileIdProvider.overrideWithBuild((ref, notifier) {
          // 使用隔离的配置编号。
          return 11;
        }),
      ],
    );
    globalState.packageInfo = PackageInfo(
      appName: 'FlClash',
      packageName: 'test',
      version: '1.0.0',
      buildNumber: '1',
    );
    host = container.read(extensionHostProvider);
  });

  test(
    'inactive host adds no preview, enabled host adds a conditional patch',
    () async {
      // 对接 Concord 的真实 Recipe 序列化路径。
      expect(await host.decorate(base, 11, mocks.controller), same(base));
      verifyNever(() {
        // 无插件启动不应要求文档。
        return mocks.api.previewProfile(base, document: true);
      });
      host.catalog = active;
      when(() {
        // 仅模拟内核返回的文档。
        return mocks.api.previewProfile(base, document: true);
      }).thenAnswer((_) async {
        // 文档中含有自定义请求头与用户中转。
        return const ProfilePreview(digest: 'id', document: profile);
      });
      final recipe = await host.decorate(base, 11, mocks.controller);
      expect(recipe.hostEffects, isFalse);
      expect(recipe.patch.single.value, 'FlClash/1.0.0');
      expect(recipe.patch.single.condition!.value, 'A');
      host.catalog = const ExtensionCatalog();
      expect(await host.decorate(base, 11, mocks.controller), same(base));
    },
  );

  test('missing preview leaves the original recipe intact', () async {
    // 文档不可读时保持底层客户端的启动行为。
    host.catalog = active;
    expect(await host.decorate(base, 11, mocks.controller), same(base));
    expect(host.previewError, isTrue);
  });

  test('a successful retry is attributed to its own URL', () async {
    // 不能用备用站点的响应覆盖原测速站的超时。
    host.catalog = active;
    const url = 'https://primary.example.org/';
    container.read(patchClashConfigProvider.notifier).value =
        const PatchClashConfig(testUrl: url);
    when(() {
      // 只替换内核的单次测速接口。
      return mocks.api.testDelay(
        'Example',
        url: any(named: 'url'),
        timeout: any(named: 'timeout'),
        abort: any(named: 'abort'),
      );
    }).thenAnswer((call) async {
      // 模拟原站超时和首个备用站成功。
      final target = call.namedArguments[#url] as String;
      return DelayResult(
        name: 'Example',
        url: target,
        value: target == url ? -1 : 72,
      );
    });
    final action = container.read(proxiesActionProvider.notifier);
    const list = [Proxy(name: 'Example', type: 'vmess')];
    await action.delayTest(list);
    final data = container.read(delayDataSourceProvider);
    expect(data[url]?['Example'], -1);
    expect(data[testSites['cloudflare']]?['Example'], 72);
    expect(
      host.alternateSamples[delayTestKey(url, 'Example')]?.site,
      'cloudflare',
    );
    host.catalog = const ExtensionCatalog();
    await action.delayTest(list);
    expect(host.alternateSamples, isEmpty);
  });

  test('host restores installed copy and isolates corrupt registry', () async {
    // 应用重启只从独立目录恢复，遇到损坏文件时保留原件。
    final root = await Directory.systemTemp.createTemp('flclash_plugins_');
    final support = AppPath.supportDirectory;
    final cache = AppPath.cacheDirectory;
    final temp = AppPath.temporaryDirectory;
    final download = AppPath.downloadDirectory;
    addTearDown(() async {
      // 恢复目录工厂，清理本次测试创建的临时文件。
      AppPath.supportDirectory = support;
      AppPath.cacheDirectory = cache;
      AppPath.temporaryDirectory = temp;
      AppPath.downloadDirectory = download;
      await root.delete(recursive: true);
    });
    Future<Directory> current() async {
      // 仅允许本测试使用临时目录。
      return root;
    }

    AppPath.supportDirectory = current;
    AppPath.temporaryDirectory = current;
    AppPath.cacheDirectory = current;
    AppPath.downloadDirectory = current;
    await appPath.rebind();
    await host.commit(active);
    host.catalog = const ExtensionCatalog();
    await host.restore();
    expect(host.catalog.items.values.single.enabled, isTrue);
    final registry = File('${root.path}/installed-plugins/registry.v1.json');
    await registry.writeAsString('{bad');
    await host.restore();
    expect(host.loadError, isTrue);
    expect(host.catalog.items, isEmpty);
    await expectLater(host.commit(active), throwsStateError);
    expect(await registry.readAsString(), '{bad');
  });
}
