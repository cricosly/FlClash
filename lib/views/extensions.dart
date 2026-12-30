import 'package:cross_file/cross_file.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/extensions/catalog.dart';
import 'package:fl_clash/extensions/host.dart';
import 'package:fl_clash/extensions/network.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

String _label(BuildContext context, ClientExtension e) {
  // 按界面语言显示插件名称。
  return Localizations.localeOf(context).languageCode == 'zh'
      ? e.name
      : e.nameEn;
}

Future<void> _save(
  ExtensionHost host,
  ExtensionCatalog Function() update,
) async {
  // 功能：提交插件变更并提供可读的错误反馈。
  // 参数：host 为插件宿主，update 为目录更改。
  // 返回值：[Future<void>, Shape: 标量] 操作完成或已报告失败。
  final l = currentAppLocalizations;
  try {
    final next = update();
    await host.commit(next);
  } on StateError catch (e) {
    dialogs.showBanner(
      e.message == 'Capability conflict'
          ? l.extensionConflict
          : l.extensionError,
    );
  } catch (_) {
    dialogs.showBanner(l.extensionError);
  }
}

class ExtensionsView extends ConsumerStatefulWidget {
  const ExtensionsView({super.key});
  @override
  ConsumerState<ExtensionsView> createState() {
    // 创建独立的文件拖放状态。
    return _ExtensionsViewState();
  }
}

class _ExtensionsViewState extends ConsumerState<ExtensionsView> {
  bool _over = false;
  bool _picking = false;

  Future<void> _import([List<XFile>? dropped]) async {
    // 功能：选择或接收单个文件，先校验内容，更新同名插件前先确认。
    // 参数：dropped 为拖入的文件，省略时打开本地路径选择器。
    // 返回值：[Future<void>, Shape: 标量] 安装后立即显示新副本。
    if (_picking) return;
    final l = context.appLocalizations;
    final host = ref.read(extensionHostProvider);
    if (host.saving || host.loadError) return;
    setState(() {
      // 锁住重复选择并结束高亮。
      _over = false;
      _picking = true;
    });
    try {
      if (dropped != null && dropped.length != 1) throw const FormatException();
      final f = dropped?.single ?? (await picker.pickerFile())?.xFile;
      if (f == null) return;
      if (!f.name.toLowerCase().endsWith('.flplugin') ||
          await f.length() > maxExtensionBytes) {
        throw const FormatException();
      }
      final ext = ClientExtension.decode(await f.readAsBytes());
      if (!mounted) return;
      final old = host.catalog.items[ext.id];
      final label = _label(context, ext);
      final ok = await dialogs.showMessage(
        title: old == null ? l.importFile : l.update,
        message: TextSpan(
          text: '$label  v${ext.version}\n${ext.id}\n\n${l.extensionCopy}',
        ),
        confirmText: old == null ? l.import : l.update,
      );
      if (!mounted || ok != true) return;
      await _save(host, () {
        // 覆盖安装也从停用状态开始。
        return host.catalog.put(ext);
      });
    } catch (_) {
      if (mounted) dialogs.showBanner(l.extensionInvalid);
    } finally {
      if (mounted) {
        setState(() {
          // 无论成功还是取消都恢复选择器。
          _picking = false;
        });
      }
    }
  }

  Future<void> _remove(ClientExtension e) async {
    // 卸载前二次确认，只操作软件的安装副本。
    final l = context.appLocalizations;
    final host = ref.read(extensionHostProvider);
    final ok = await dialogs.showMessage(
      title: l.extensionUninstall,
      message: TextSpan(text: l.deleteTip(_label(context, e))),
      confirmText: l.extensionUninstall,
      destructive: true,
    );
    if (!mounted || ok != true) return;
    await _save(host, () {
      // 按稳定 ID 移除副本。
      return host.catalog.remove(e.id);
    });
  }

  Widget _module(ExtensionHost host, ClientExtension ext, ExtensionModule m) {
    // 功能：根据能力类型显示开关和影响说明。
    // 参数：host 为运行容器，ext 是插件，m 是模块。
    // 返回值：[Widget, Shape: 单行] 可独立控制的能力设置。
    final l = context.appLocalizations;
    final (title, hint) = switch (m.kind) {
      Capability.websocket => (l.extensionWs, l.extensionWsInfo),
      Capability.diagnostics => (l.extensionDiag, l.extensionDiagInfo),
      Capability.relay => (l.extensionRelay, l.extensionRelayInfo),
    };
    return ListItem.toggle(
      title: Text(title),
      subtitle: Text(hint),
      value: m.enabled,
      onChanged: host.saving
          ? null
          : (v) {
              // 模块开关独立于总开关。
              _save(host, () {
                // 保存指定能力的设置。
                return host.catalog.put(ext.toggle(v, m.kind));
              });
            },
    );
  }

  Widget _card(ExtensionHost host, ClientExtension e) {
    // 功能：呈现已安装插件和全部声明的能力。
    // 参数：host 是宿主，e 是安装副本。
    // 返回值：[Widget, Shape: 单组] 带版本、开关与卸载操作的设置组。
    final l = context.appLocalizations;
    return generateSection(
      title: e.id,
      actions: [
        IconButtonData(
          glyph: AppGlyphs.delete,
          tooltip: l.extensionUninstall,
          onPressed: () {
            // 应用期间不允许卸载。
            if (!host.saving) _remove(e);
          },
        ),
      ],
      items: [
        ListItem.toggle(
          leading: const GlyphIcon(AppGlyphs.puzzle),
          title: Text(_label(context, e)),
          subtitle: Text(
            'v${e.version}   ·   ${e.enabled ? l.enabled : l.disabled}',
          ),
          value: e.enabled,
          onChanged: host.saving
              ? null
              : (v) {
                  // 切换能力集。
                  _save(host, () {
                    // 创建新的安装状态。
                    return host.catalog.put(e.toggle(v));
                  });
                },
        ),
        for (final m in e.modules.values) _module(host, e, m),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    // 功能：将拖放区域、插件目录和检测报告组合成管理页。
    // 参数：context 为当前页面上下文。
    // 返回值：[Widget, Shape: 单页] 自适应窗口的插件管理页面。
    final host = ref.watch(extensionHostProvider);
    final l = context.appLocalizations;
    final ready =
        ref.watch(coreStatusProvider) == CoreStatus.connected &&
        ref.watch(currentProfileIdProvider) != null;
    final active = ref.watch(shownPageLabelProvider) == PageLabel.extensions;
    return ListenableBuilder(
      listenable: host,
      builder: (context, child) {
        // 功能：根据插件和诊断状态更新列表。
        // 参数：context 为当前上下文，child 为可选的缓存子树。
        // 返回值：[Widget, Shape: 单页] 最新安装与诊断信息。
        final job = host.survey;
        final busy = host.saving || _picking || host.loadError;
        final check =
            host.relay || host.catalog.active(Capability.diagnostics) != null;
        final entries = host.catalog.items.values;
        final body = SectionsView(
          children: [
            generateSection(
              items: [
                ListItem(
                  leading: GlyphIcon(
                    AppGlyphs.importFile,
                    color: _over ? context.colorScheme.primary : null,
                  ),
                  title: Text(
                    system.isDesktop ? l.extensionDrop : l.importFile,
                  ),
                  subtitle: Text(
                    host.loadError ? l.extensionRegistryError : l.extensionCopy,
                  ),
                  trailing: const GlyphIcon(AppGlyphs.addCircle),
                  onTap: busy
                      ? null
                      : () {
                          // 打开系统文件选择器。
                          _import();
                        },
                ),
              ],
            ),
            for (final e in entries) _card(host, e),
            if (check)
              generateSection(
                items: [
                  ListItem(
                    title: Text(
                      host.scanning ? l.testingDelay : l.extensionRun,
                    ),
                    subtitle: !ready
                        ? Text(l.extensionReady)
                        : host.applyError || host.previewError
                        ? Text(l.extensionError)
                        : null,
                    trailing: job == null
                        ? null
                        : Text('${job.samples.length} / ${job.nodes.length}'),
                    onTap: host.scanning || busy || !ready
                        ? null
                        : host.diagnose,
                  ),
                ],
              ),
            if (job != null) _Results(job),
          ],
        );
        return Scaffold(
          title: l.plugin,
          body: system.isDesktop
              ? DropTarget(
                  enable:
                      active &&
                      !busy &&
                      (ModalRoute.isCurrentOf(context) ?? true),
                  onDragEntered: (_) {
                    // 显示当前页面接受文件。
                    setState(() {
                      // 标识拖入状态。
                      _over = true;
                    });
                  },
                  onDragExited: (_) {
                    // 离开时复原颜色。
                    setState(() {
                      // 结束拖放反馈。
                      _over = false;
                    });
                  },
                  onDragDone: (d) {
                    // 使用与本地选择一致的校验路径。
                    _import(d.files);
                  },
                  child: body,
                )
              : body,
        );
      },
    );
  }
}

class _Results extends StatelessWidget {
  const _Results(this.job);
  final NetworkSurvey job;

  @override
  Widget build(BuildContext context) {
    // 展示每个已测试节点的延迟、站点与已选择的入口。
    final l = context.appLocalizations;
    final names = {for (final n in job.nodes) n.key: n.name};
    final good = job.samples.values.where(_success).length;
    return generateSection(
      title: '${l.extensionResults}   $good / ${job.nodes.length}',
      items: [
        for (final n in job.nodes)
          if (job.samples[n.name] case final result?)
            ListItem(
              title: Text(n.name, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                [
                  n.type,
                  if (names[job.routes[n.key]] case final hop?)
                    '${l.proxyChains} · $hop',
                  Uri.tryParse(result.site)?.host ?? '',
                ].join('  ·  '),
              ),
              trailing: Text(
                result.delay > 0
                    ? '${result.delay} ms'
                    : result.delay == -1
                    ? l.timeout
                    : l.error,
              ),
            ),
      ],
    );
  }

  bool _success(Sample sample) {
    // 只统计真正成功的请求。
    return sample.delay > 0;
  }
}

class ExtensionDashboard extends ConsumerWidget {
  const ExtensionDashboard({
    super.key,
    required this.child,
    required this.editing,
  });
  final Widget child;
  final bool editing;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 功能：从安装副本生成仪表盘开关，保持原仪表盘子树。
    // 参数：context 为当前上下文，ref 读取同一个宿主。
    // 返回值：[Widget, Shape: 单个布局] 无插件时原样展示仪表盘。
    final host = ref.watch(extensionHostProvider);
    return ListenableBuilder(
      listenable: host,
      child: child,
      builder: (context, content) {
        // 功能：按实际安装状态渲染快捷开关。
        // 参数：context 是视图上下文，content 是原仪表盘。
        // 返回值：[Widget, Shape: 单个布局] 带可选快捷入口的仪表盘。
        final entries = [
          for (final e in host.catalog.items.values)
            if (e.dashboard) e,
        ];
        if (entries.isEmpty || editing) return content!;
        return Column(
          children: [
            Padding(
              padding: EdgeInsetsDirectional.fromSTEB(
                16,
                context.contentTopPadding,
                16,
                0,
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 112),
                child: SingleChildScrollView(
                  child: generateGroup([
                    for (final e in entries)
                      ListItem.toggle(
                        title: Text(
                          _label(context, e),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        leading: const GlyphIcon(AppGlyphs.puzzle),
                        value: e.enabled,
                        onChanged: host.saving
                            ? null
                            : (v) {
                                // 总开关与插件页共用状态。
                                _save(host, () {
                                  // 通过宿主应用或撤销变更。
                                  return host.catalog.put(e.toggle(v));
                                });
                              },
                      ),
                  ]),
                ),
              ),
            ),
            Expanded(child: TopInsetScope(inset: 12, child: content!)),
          ],
        );
      },
    );
  }
}
