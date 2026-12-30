import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/core.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import 'catalog.dart';
import 'network.dart';

final extensionHostProvider = Provider<ExtensionHost>((ref) {
  // 让同一容器中的导航、仪表盘与配置任务共享插件状态。
  final host = ExtensionHost(ref);
  ref.onDispose(host.dispose);
  ref.listen(currentProfileIdProvider, (_, next) {
    // 订阅切换时不复用旧出口与统计。
    host.reset();
  });
  ref.listen(coreStatusProvider, (_, next) {
    // 内核退出后清理临时路由。
    if (next != CoreStatus.connected) host.reset();
  });
  return host;
});

class ExtensionHost extends ChangeNotifier {
  ExtensionHost(this.ref);
  final Ref ref;
  ExtensionCatalog catalog = const ExtensionCatalog();
  NetworkSurvey? survey;
  final alternateSamples = <String, Sample>{};
  bool previewError = false;
  bool saving = false;
  bool scanning = false;
  bool loadError = false;
  bool applyError = false;
  int? _owner;
  Map<String, String> _routes = const {};
  int _generation = 0;
  bool _closed = false;
  bool get connected => ref.read(coreStatusProvider) == CoreStatus.connected;
  bool get relay => catalog.active(Capability.relay) != null;

  Future<File> _registry() async {
    // 以应用数据目录为唯一安装位置。
    return File(
      p.join(
        await appPath.homeDirPath,
        'installed-plugins',
        'registry.v1.json',
      ),
    );
  }

  Future<void> restore() async {
    // 隔离损坏的注册文件，让主程序照常启动。
    try {
      catalog = await ExtensionCatalog.load(await _registry());
      loadError = false;
    } catch (_) {
      loadError = true;
      catalog = const ExtensionCatalog();
    }
    if (!_closed) notifyListeners();
  }

  @override
  void dispose() {
    // 取消当前范围内的未完成诊断。
    _closed = true;
    _generation++;
    survey?.cancelled = true;
    super.dispose();
  }

  void reset() {
    // 丢弃当前会话的诊断与路由，不更改磁盘插件。
    _generation++;
    survey?.cancelled = true;
    survey = null;
    alternateSamples.clear();
    previewError = false;
    scanning = false;
    _owner = null;
    _routes = const {};
    if (!_closed) notifyListeners();
  }

  Future<bool> _reload() async {
    // 功能：通过现有队列重新应用配置，不直接管理 Core 进程。
    // 参数：无。
    // 返回值：[Future<bool>, Shape: 标量] 是否成功应用或等到下次启动再应用。
    if (!connected || ref.read(currentProfileIdProvider) == null) return true;
    alternateSamples.clear();
    ref.read(proxiesActionProvider.notifier).cancelDelayTests();
    ref.read(delayDataSourceProvider.notifier).value = {};
    return ref
        .read(setupActionProvider.notifier)
        .applyProfile(force: true, silence: true);
  }

  Future<void> commit(ExtensionCatalog next) async {
    // 功能：将安装和开关更改作为一次事务，应用失败时恢复先前快照。
    // 参数：next 为新的插件集合。
    // 返回值：[Future<void>, Shape: 标量] 保存失败或配置被拒绝时抛出异常。
    if (saving || loadError) throw StateError('Unavailable');
    saving = true;
    final before = catalog;
    final previousOwner = _owner;
    final previousRoutes = scanning ? const <String, String>{} : _routes;
    final apply = Capability.values.any((k) {
      // 安装未启用的包时不触发重载。
      return before.active(k) != next.active(k);
    });
    try {
      if (apply) reset();
      catalog = next;
      notifyListeners();
      if (apply && (!await _reload() || previewError)) {
        throw StateError('Rejected');
      }
      await next.save(await _registry());
      applyError = false;
    } catch (_) {
      catalog = before;
      if (apply) {
        _owner = previousOwner;
        _routes = previousRoutes;
        applyError = !await _reload();
      }
      rethrow;
    } finally {
      saving = false;
      if (!_closed) notifyListeners();
    }
    if (apply && relay && connected) unawaited(diagnose());
  }

  Future<Recipe> decorate(
    Recipe base,
    int? profileId,
    CoreController core,
  ) async {
    // 功能：只为启用了相应能力的配置追加临时补丁。
    // 参数：base 是原始配方，profileId 是当前档案编号，core 提供预览接口。
    // 返回值：[Future<Recipe>, Shape: 标量] 原配方或附带条件补丁的副本。
    previewError = false;
    if (profileId == null ||
        (catalog.active(Capability.websocket) == null && _routes.isEmpty)) {
      return base;
    }
    final List<Node> nodes;
    try {
      final document = (await core.previewProfile(
        base,
        document: true,
      )).document;
      if (document == null || document.isEmpty) {
        throw const FormatException();
      }
      nodes = await compute(inspectDocument, document);
    } catch (_) {
      // 解析未知配置失败时仍按原配方启动，不记录含订阅信息的异常原文。
      previewError = true;
      return base;
    }
    final prior = survey?.nodes;
    if (_owner == profileId && prior != null && !sameEndpoints(prior, nodes)) {
      // 同一订阅更新后撤销旧入口，让新的配置重新测量。
      reset();
    }
    final patch = extensionPatch(
      nodes,
      catalog,
      _owner == profileId ? _routes : const {},
      'FlClash/${globalState.packageInfo.version}',
    );
    if (_owner == profileId && _routes.isNotEmpty) {
      final appliedRoutes = patch.where((p) {
        // 入口不再存在时，禁止将直连结果当成中转成功。
        return p.path.last == 'dialer-proxy';
      }).length;
      if (appliedRoutes != _routes.length) {
        previewError = true;
        return base;
      }
    }
    if (patch.isEmpty) return base;
    return base.withPatch([
      ...base.patch,
      ...patch,
    ], hostEffects: base.hostEffects);
  }

  void applied(int? id) {
    // 仅在新会话加载配置后自动恢复用户已授权的中转检测。
    if (!relay || id == null || saving || scanning || _owner == id || _closed) {
      return;
    }
    unawaited(
      Future<void>(() async {
        // 等待配置队列完成，防止递归重新加载。
        if (!_closed &&
            !saving &&
            relay &&
            _owner != id &&
            ref.read(currentProfileIdProvider) == id) {
          await diagnose();
        }
      }),
    );
  }

  Future<void> diagnose() async {
    // 功能：测量当前订阅并按需临时路由失败节点，防止过期结果覆盖新配置。
    // 参数：无，读取活动配置、已批准的功能和内核连接。
    // 返回值：[Future<void>, Shape: 标量] 结果保存在内存，失败回退到无中转状态。
    final id = ref.read(currentProfileIdProvider);
    if (scanning ||
        saving ||
        id == null ||
        !connected ||
        (!relay && catalog.active(Capability.diagnostics) == null)) {
      return;
    }
    final gen = ++_generation;
    final core = ref.read(coreHandlerProvider);
    bool current() {
      // 核对配置和会话代际。
      return !_closed &&
          gen == _generation &&
          id == ref.read(currentProfileIdProvider) &&
          connected;
    }

    scanning = true;
    applyError = false;
    _owner = id;
    survey = null;
    notifyListeners();
    Future<void> route(Map<String, String> next) async {
      // 功能：将已选临时入口追加到当前配置。
      // 参数：next 为目标与中转的摘要映射。
      // 返回值：[Future<void>, Shape: 标量] 等待配置生效，过期任务停止写入。
      if (!current()) throw StateError('Expired');
      _routes = next;
      if (!await _reload() || !current() || previewError) {
        throw StateError('Reload');
      }
    }

    try {
      if (_routes.isNotEmpty) await route(const {});
      final applied = globalState.appliedConfig;
      if (applied is! AppliedRunning ||
          applied.built.inputs.$1.profileId != id) {
        throw StateError('Profile');
      }
      final text = (await core.previewProfile(
        applied.key.recipe,
        document: true,
      )).document;
      final nodes = await compute(inspectDocument, text ?? '');
      if (!current()) return;
      if (nodes.isEmpty) throw StateError('No nodes');
      final job = NetworkSurvey(
        nodes: nodes,
        catalog: catalog,
        probe: (name, url, timeout) async {
          // 功能：调用当前会话的真实延迟接口。
          // 参数：name 为节点，url 为测试站点，timeout 为毫秒上限。
          // 返回值：[Future<int>, Shape: 标量] 经过内核验证的延迟或失败码。
          if (!current()) throw StateError('Expired');
          return (await core.api.testDelay(
            name,
            url: url,
            timeout: timeout,
          )).value;
        },
        apply: route,
        progress: () {
          // 仅为当前任务更新进度。
          if (current()) notifyListeners();
        },
      );
      survey = job;
      notifyListeners();
      await job.run();
    } catch (_) {
      if (current()) {
        applyError = true;
        survey?.cancelled = true;
        survey = null;
        if (_routes.isNotEmpty) {
          _routes = const {};
          try {
            await _reload();
          } catch (_) {
            applyError = true;
          }
        }
      }
    } finally {
      if (gen == _generation && !_closed) {
        scanning = false;
        notifyListeners();
      }
    }
  }
}
