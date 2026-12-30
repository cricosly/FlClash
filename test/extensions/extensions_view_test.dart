import 'dart:convert';
import 'dart:io';

import 'package:cross_file/cross_file.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/extensions/catalog.dart';
import 'package:fl_clash/extensions/host.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/extensions.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';
import 'extensions_test.dart' show fixture;

final class _ChosenFile extends PlatformFile {
  @override
  XFile get xFile {
    // 模拟文件选择器返回的单个独立插件文件。
    return XFile.fromData(
      utf8.encode(fixture),
      name: 'chosen.flplugin',
      path: 'chosen.flplugin',
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    // 不允许读取选择器文件的其他属性。
    return super.noSuchMethod(invocation);
  }
}

class _Picker extends FilePickerPlatform {
  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    // 测试只返回指定文件，不打开原生选择窗口。
    return _ChosenFile();
  }
}

class _MemoryHost extends ExtensionHost {
  _MemoryHost(super.ref);

  @override
  Future<void> commit(ExtensionCatalog next) async {
    // 界面测试仅更新内存，不接触用户数据和内核。
    catalog = next;
    notifyListeners();
  }
}

void main() {
  // 验证选择文件和拖放两条安装路径。
  testWidgets('picker import and replacement both need confirmation', (
    tester,
  ) async {
    // 功能：模拟选择路径后取消、导入和同 ID 覆盖。
    // 参数：tester 为 Flutter 窗口测试驱动。
    // 返回值：[Future<void>, Shape: 标量] 未确认的文件不进入安装目录。
    final priorPicker = FilePickerPlatform.instance;
    final priorCache = AppPath.cacheDirectory;
    final priorDownloads = AppPath.downloadDirectory;
    addTearDown(() {
      // 还原文件选择器和目录配置。
      FilePickerPlatform.instance = priorPicker;
      AppPath.cacheDirectory = priorCache;
      AppPath.downloadDirectory = priorDownloads;
    });
    Future<Directory> local() async {
      // 测试文件只放在内存里。
      return Directory.systemTemp;
    }

    AppPath.cacheDirectory = local;
    AppPath.downloadDirectory = local;
    FilePickerPlatform.instance = _Picker();
    final container = ProviderContainer.test(
      overrides: [
        testViewSize(tester, const Size(900, 740)),
        extensionHostProvider.overrideWith(_MemoryHost.new),
        shownPageLabelProvider.overrideWithValue(PageLabel.extensions),
      ],
    );
    globalState.container = container;
    final host = container.read(extensionHostProvider);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(locale: Locale('zh'), child: ExtensionsView()),
      ),
    );
    await tester.pumpAndSettle();
    final l = currentAppLocalizations;
    Future<void> choose(String button) async {
      // 选择文件后点击确认框的指定操作。
      await tester.tap(find.text(l.extensionDrop));
      await tester.pumpAndSettle();
      await tester.tap(find.text(button).last);
      await tester.pumpAndSettle();
    }

    await choose(l.cancel);
    expect(host.catalog.items, isEmpty);
    await choose(l.import);
    final item = host.catalog.items.values.single;
    await host.commit(host.catalog.put(item.toggle(true)));
    await tester.pumpAndSettle();
    await choose(l.update);
    expect(host.catalog.items.values.single.enabled, isFalse);
  }, skip: !Platform.isWindows && !Platform.isLinux && !Platform.isMacOS);
  testWidgets('drop, confirm, toggle dashboard and uninstall', (tester) async {
    // 功能：模拟单文件的整个管理周期。
    // 参数：tester 提供受控窗口。
    // 返回值：[Future<void>, Shape: 标量] 所有操作均使用隔离的 Provider。
    const external = String.fromEnvironment('TEST_PLUGIN');
    final bytes = external.isEmpty
        ? utf8.encode(fixture)
        : File(external).readAsBytesSync();
    final bundle = ClientExtension.decode(bytes);
    final container = ProviderContainer.test(
      overrides: [
        testViewSize(tester, const Size(960, 760)),
        extensionHostProvider.overrideWith(_MemoryHost.new),
        shownPageLabelProvider.overrideWithValue(PageLabel.extensions),
      ],
    );
    globalState.container = container;
    final host = container.read(extensionHostProvider);
    Future<void> show(Widget child) async {
      // 渲染共享同一个插件容器的页面。
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: TestApp(locale: const Locale('zh'), child: child),
        ),
      );
      await tester.pumpAndSettle();
    }

    await show(const ExtensionsView());
    final l = currentAppLocalizations;
    expect(find.text(l.extensionDrop), findsOneWidget);
    final target = tester.widget<DropTarget>(find.byType(DropTarget));
    expect(target.enable, isTrue);
    target.onDragDone!(
      DropDoneDetails(
        files: [
          DropItemFile.fromData(
            bytes,
            path: 'sample.flplugin',
            name: 'sample.flplugin',
          ),
        ],
        localPosition: Offset.zero,
        globalPosition: Offset.zero,
      ),
    );
    await tester.pumpAndSettle();
    expect(host.catalog.items, isEmpty);
    await tester.tap(find.text(l.import));
    await tester.pumpAndSettle();
    expect(host.catalog.items[bundle.id]!.enabled, isFalse);
    expect(find.text(bundle.name), findsOneWidget);
    expect(find.text(l.extensionRelay), findsOneWidget);
    await show(
      const ExtensionDashboard(editing: false, child: SizedBox.expand()),
    );
    await tester.tap(find.text(bundle.name));
    await tester.pumpAndSettle();
    expect(host.catalog.items[bundle.id]!.enabled, isTrue);
    await show(const ExtensionsView());
    await tester.tap(find.text(l.extensionRelay));
    await tester.pumpAndSettle();
    expect(host.relay, isTrue);
    await tester.tap(find.byTooltip(l.extensionUninstall));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l.extensionUninstall).last);
    await tester.pumpAndSettle();
    expect(host.catalog.items, isEmpty);
    await show(
      const ExtensionDashboard(editing: false, child: SizedBox.expand()),
    );
    expect(find.text(bundle.name), findsNothing);
  }, skip: !Platform.isWindows && !Platform.isLinux && !Platform.isMacOS);
}
