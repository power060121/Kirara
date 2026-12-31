import 'package:material_ui/material_ui.dart';

import '../core/update_checker.dart';
import '../services/platform_system.dart';

/// 检查更新结果 / 新版本提示对话框。
/// - Android 且提供了 [androidInstaller]：应用内下载 APK 并调起系统安装器；
/// - 其他平台：打开发布页由系统浏览器下载。
class UpdateDialog extends StatefulWidget {
  final AppRelease release;
  final String currentVersion;
  final bool isNewer;
  final String releasesPageUrl;
  final Future<String?> Function(void Function(double?) onProgress)? androidInstaller;

  const UpdateDialog({
    super.key,
    required this.release,
    required this.currentVersion,
    required this.isNewer,
    this.releasesPageUrl = '',
    this.androidInstaller,
  });

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  bool _downloading = false;
  double? _progress;
  String? _error;
  bool _installerLaunched = false;

  String get _downloadPage {
    if (widget.release.htmlUrl.isNotEmpty) return widget.release.htmlUrl;
    return widget.releasesPageUrl;
  }

  Future<void> _openBrowser() async {
    final url = _downloadPage;
    if (url.isEmpty) return;
    try {
      await PlatformSystem.openUrl(url);
    } catch (e) {
      if (mounted) setState(() => _error = '无法打开浏览器：$e');
    }
  }

  Future<void> _startInstall() async {
    final installer = widget.androidInstaller;
    if (installer == null) return;
    setState(() {
      _downloading = true;
      _progress = null;
      _error = null;
    });
    String? err;
    try {
      err = await installer((p) {
        if (mounted) setState(() => _progress = p);
      });
    } catch (e) {
      err = '下载更新失败：$e';
    }
    if (!mounted) return;
    setState(() {
      _downloading = false;
      _error = err;
      _installerLaunched = err == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final release = widget.release;
    final notes = release.notes.trim();
    final percent = _progress == null ? null : '${(_progress! * 100).clamp(0, 100).toStringAsFixed(0)}%';
    final canInstallInApp = widget.androidInstaller != null;

    return AlertDialog(
      title: Row(
        children: [
          Icon(
            _installerLaunched
                ? Icons.install_mobile
                : (widget.isNewer ? Icons.system_update : Icons.verified_outlined),
            color: theme.colorScheme.primary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _installerLaunched
                  ? '已调起系统安装器'
                  : (widget.isNewer ? '发现新版本 v${release.version}' : '当前已是最新版本'),
              style: theme.textTheme.titleMedium,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '当前版本 v${widget.currentVersion}'
                '${widget.isNewer ? '  →  最新版本 v${release.version}' : ''}',
                style: theme.textTheme.bodySmall,
              ),
              if (release.publishedAt != null) ...[
                const SizedBox(height: 4),
                Text(
                  '发布时间：${release.publishedAt!.toLocal().toString().split(' ').first}',
                  style: theme.textTheme.bodySmall,
                ),
              ],
              if (_installerLaunched) ...[
                const SizedBox(height: 12),
                Text(
                  '安装包已下载完成并交给系统安装器，请按系统提示完成覆盖安装。',
                  style: theme.textTheme.bodyMedium,
                ),
              ] else if (notes.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text('更新内容', style: theme.textTheme.titleSmall),
                const SizedBox(height: 6),
                Container(
                  constraints: const BoxConstraints(maxHeight: 220),
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: SingleChildScrollView(
                    child: SelectableText(notes, style: theme.textTheme.bodySmall),
                  ),
                ),
              ],
              if (_downloading) ...[
                const SizedBox(height: 14),
                LinearProgressIndicator(value: _progress),
                const SizedBox(height: 6),
                Text(
                  percent == null ? '正在下载安装包…' : '正在下载安装包… $percent',
                  style: theme.textTheme.bodySmall,
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _downloading ? null : () => Navigator.of(context).pop(),
          child: Text(_installerLaunched ? '完成' : '关闭'),
        ),
        if (widget.isNewer && !_installerLaunched && _downloadPage.isNotEmpty)
          TextButton(
            onPressed: _downloading ? null : _openBrowser,
            child: const Text('打开发布页'),
          ),
        if (widget.isNewer && !_installerLaunched)
          FilledButton(
            onPressed: _downloading ? null : (canInstallInApp ? _startInstall : _openBrowser),
            child: Text(
              _downloading
                  ? '下载中…'
                  : (_error != null
                      ? '重试'
                      : (canInstallInApp ? '立即更新' : '前往下载')),
            ),
          ),
      ],
    );
  }
}
