import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zhiming/core/network/system_proxy_resolver.dart';
import 'package:zhiming/core/platform/background_keep_alive.dart';
import 'package:zhiming/core/tasks/ai_task_center.dart';
import 'package:zhiming/core/tasks/ai_task_overlay.dart';

void main() {
  group('SystemProxyConfig parsing & routing', () {
    test('parses Windows Internet Settings registry single & per-protocol proxies with bypasses', () {
      final disabled = SystemProxyConfig.fromWindowsRegistry(
        enabled: false,
        proxyServer: '127.0.0.1:7890',
      );
      expect(disabled.hasAnyProxy, isFalse);
      expect(disabled.findProxyDirective(Uri.parse('https://api.example.com')), 'DIRECT');

      final single = SystemProxyConfig.fromWindowsRegistry(
        enabled: true,
        proxyServer: '127.0.0.1:7890',
        proxyOverride: '<local>;localhost;*.internal',
      );
      expect(single.hasAnyProxy, isTrue);
      expect(single.httpProxy, '127.0.0.1:7890');
      expect(single.httpsProxy, '127.0.0.1:7890');
      expect(
        single.findProxyDirective(Uri.parse('https://api.deepseek.com/v1')),
        'PROXY 127.0.0.1:7890; DIRECT',
      );
      expect(
        single.findProxyDirective(Uri.parse('wss://challenge.zhuque.com/ws')),
        'PROXY 127.0.0.1:7890; DIRECT',
      );
      expect(
        single.findProxyDirective(Uri.parse('http://localhost:8080/health')),
        'DIRECT',
      );
      expect(
        single.findProxyDirective(Uri.parse('https://svc.corp.internal')),
        'DIRECT',
      );

      final split = SystemProxyConfig.fromWindowsRegistry(
        enabled: true,
        proxyServer: 'http=127.0.0.1:7891;https=127.0.0.1:7892;socks=127.0.0.1:7893',
      );
      expect(
        split.findProxyDirective(Uri.parse('http://example.com')),
        'PROXY 127.0.0.1:7891; DIRECT',
      );
      expect(
        split.findProxyDirective(Uri.parse('https://example.com')),
        'PROXY 127.0.0.1:7892; DIRECT',
      );
    });

    test('parses iOS CFNetwork dictionary and environment fallbacks', () {
      final ios = SystemProxyConfig.fromIosSettings({
        'httpEnable': true,
        'httpProxy': '192.168.1.10',
        'httpPort': 7890,
        'httpsEnable': true,
        'httpsProxy': '192.168.1.10',
        'httpsPort': 7890,
        'exceptionsList': ['localhost', '*.local'],
      });
      expect(ios.hasAnyProxy, isTrue);
      expect(
        ios.findProxyDirective(Uri.parse('https://example.com')),
        'PROXY 192.168.1.10:7890; DIRECT',
      );
      expect(
        ios.findProxyDirective(Uri.parse('http://nas.local:5000')),
        'DIRECT',
      );

      final env = SystemProxyConfig.fromEnvironment({
        'HTTPS_PROXY': 'http://127.0.0.1:10809/',
        'NO_PROXY': '127.0.0.1,localhost',
      });
      expect(env.httpsProxy, '127.0.0.1:10809');
      expect(
        env.findProxyDirective(Uri.parse('https://api.openai.com')),
        'PROXY 127.0.0.1:10809; DIRECT',
      );
      expect(
        env.findProxyDirective(Uri.parse('http://127.0.0.1:3000')),
        'DIRECT',
      );
    });
  });

  group('AiTaskCenter & AiTaskOverlay', () {
    test('manages lifecycle, deduplicates active keys, supports cancellation, and releases keep-alive', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      final ka = BackgroundKeepAliveService.instance;
      ka.resetForTest();
      addTearDown(ka.resetForTest);

      final container = ProviderContainer();
      addTearDown(container.dispose);

      final notifier = container.read(aiTaskCenterProvider.notifier);
      final gate1 = Completer<void>();

      final id1 = notifier.startTask(
        key: 'outline_batch:n1:v1',
        title: '批量细纲',
        detail: '初始状态',
        novelId: 'n1',
        targetSection: 1,
        runner: (handle) async {
          handle.update(detail: '生成中…', progress: 0.5);
          await gate1.future;
        },
      );
      // Duplicate key returns same id while running
      final idDup = notifier.startTask(
        key: 'outline_batch:n1:v1',
        title: '重复',
        runner: (_) async {},
      );
      expect(idDup, id1);

      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(ka.activeCount, 1);
      final runningTask = container.read(aiTaskCenterProvider).single;
      expect(runningTask.isRunning, isTrue);
      expect(runningTask.detail, '生成中…');
      expect(runningTask.progress, 0.5);

      gate1.complete();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(ka.activeCount, 0);
      expect(container.read(aiTaskCenterProvider).single.status, AiTaskStatus.completed);

      // Cancellation releases keep-alive and transitions status
      final gate2 = Completer<void>();
      notifier.startTask(
        key: 'autowrite:n1',
        title: '自动撰写',
        runner: (handle) async {
          handle.cancelToken.whenCancel.then((_) {
            if (!gate2.isCompleted) gate2.complete();
          });
          await gate2.future;
        },
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(ka.activeCount, 1);
      notifier.cancelByKey('autowrite:n1');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(ka.activeCount, 0);
      expect(
        container
            .read(aiTaskCenterProvider)
            .where((t) => t.key == 'autowrite:n1')
            .single
            .status,
        AiTaskStatus.cancelled,
      );
    });

    testWidgets('AiTaskOverlay returns child when idle and renders floating pill while running', (
      tester,
    ) async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      BackgroundKeepAliveService.instance.resetForTest();
      addTearDown(BackgroundKeepAliveService.instance.resetForTest);

      final container = ProviderContainer();
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: AiTaskOverlay(
              child: Scaffold(body: Center(child: Text('主内容'))),
            ),
          ),
        ),
      );
      expect(find.text('主内容'), findsOneWidget);
      expect(find.byIcon(Icons.sync_rounded), findsNothing);

      final gate = Completer<void>();
      container.read(aiTaskCenterProvider.notifier).startTask(
            key: 'assistant:n1',
            title: '立项共创助手',
            detail: '生成卷纲中…',
            runner: (_) => gate.future,
          );
      await tester.pump();
      expect(find.textContaining('后台运行：立项共创助手 · 生成卷纲中…'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      gate.complete();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.textContaining('后台任务完成：立项共创助手'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle_outline_rounded), findsOneWidget);
    });
  });
}
