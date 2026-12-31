import 'dart:io';

import 'package:flutter/services.dart';

/// 系统级能力：打开外部链接、调起 Android APK 安装器。
class PlatformSystem {
  static const MethodChannel _channel = MethodChannel('xmedia/system');

  /// 用系统浏览器打开链接（Android 走 Intent.ACTION_VIEW，桌面走系统默认程序）。
  static Future<void> openUrl(String url) async {
    final target = url.trim();
    if (target.isEmpty) return;
    if (Platform.isAndroid) {
      await _channel.invokeMethod<bool>('openUrl', {'url': target});
      return;
    }
    if (Platform.isWindows) {
      await Process.start('cmd', ['/c', 'start', '', target], runInShell: true);
      return;
    }
    if (Platform.isMacOS) {
      await Process.start('open', [target]);
      return;
    }
    await Process.start('xdg-open', [target]);
  }

  /// 调起系统安装器安装已下载的 APK；首次可能需要用户在系统设置中允许「安装未知应用」。
  static Future<void> installApk(String apkPath) async {
    if (!Platform.isAndroid) {
      throw UnsupportedError('仅 Android 支持应用内安装 APK');
    }
    await _channel.invokeMethod<bool>('installApk', {'path': apkPath});
  }
}
