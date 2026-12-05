import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'core/dev/ios_preview_shell.dart';
import 'core/network/system_proxy_resolver.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = ZhiMingHttpOverrides();
  unawaited(SystemProxyResolver.instance.refresh(force: true));
  runApp(
    ProviderScope(
      child: kIosPreviewEnabled
          ? IosPreviewShell(
              appBuilder: (platformOverride, mediaQueryTransform) => ZhiMingApp(
                platformOverride: platformOverride,
                mediaQueryTransform: mediaQueryTransform,
              ),
            )
          : const ZhiMingApp(),
    ),
  );
}
