import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../core/download_history.dart';

/// 下载历史页：查看已下载的推文、文件与保存目录，支持复制链接、再次解析、删除与清空。
/// 关闭时通过 `Navigator.pop(context, tweetUrl)` 把用户想重新解析的链接带回首页。
class HistoryPage extends StatefulWidget {
  final HistoryStore store;

  const HistoryPage({super.key, required this.store});

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  List<HistoryEntry> _entries = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final list = await widget.store.load();
    if (!mounted) return;
    setState(() {
      _entries = list;
      _loading = false;
    });
  }

  Future<void> _delete(HistoryEntry entry) async {
    final next = await widget.store.remove(entry.tweetId);
    if (!mounted) return;
    setState(() => _entries = next);
  }

  Future<void> _clearAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清空下载历史？'),
        content: const Text('只清除历史记录，不会删除已下载的媒体文件。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('清空')),
        ],
      ),
    );
    if (ok != true) return;
    await widget.store.clear();
    if (!mounted) return;
    setState(() => _entries = const []);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text('下载历史（${_entries.length}）'),
        actions: [
          if (_entries.isNotEmpty)
            IconButton(
              tooltip: '清空历史',
              onPressed: _clearAll,
              icon: const Icon(Icons.delete_sweep_outlined),
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _entries.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.history, size: 56, color: theme.colorScheme.outline),
                      const SizedBox(height: 10),
                      Text('还没有下载记录', style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.outline)),
                    ],
                  ),
                )
              : Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1040),
                    child: ListView.builder(
                      padding: const EdgeInsets.all(16),
                      itemCount: _entries.length,
                      itemBuilder: (_, i) => _buildEntry(_entries[i], theme),
                    ),
                  ),
                ),
    );
  }

  Widget _buildEntry(HistoryEntry entry, ThemeData theme) {
    final url = entry.tweetUrl.isNotEmpty
        ? entry.tweetUrl
        : 'https://x.com/i/status/${entry.tweetId}';
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '@${entry.authorHandle.isEmpty ? 'unknown' : entry.authorHandle} · ${entry.timeLabel}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.primary),
                  ),
                ),
                IconButton(
                  tooltip: '复制推文链接',
                  visualDensity: VisualDensity.compact,
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: url));
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('已复制推文链接')),
                    );
                  },
                  icon: const Icon(Icons.link, size: 20),
                ),
                IconButton(
                  tooltip: '删除这条记录',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _delete(entry),
                  icon: const Icon(Icons.delete_outline, size: 20),
                ),
              ],
            ),
            if (entry.text.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(entry.text, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final f in entry.files)
                  Chip(
                    visualDensity: VisualDensity.compact,
                    avatar: Icon(_fileIcon(f), size: 15),
                    label: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 200),
                      child: Text(f, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '保存目录：${entry.directory}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.outline),
                  ),
                ),
                TextButton.icon(
                  onPressed: () => Navigator.pop(context, url),
                  icon: const Icon(Icons.replay, size: 18),
                  label: const Text('再次解析'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  IconData _fileIcon(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.mp4') || lower.endsWith('.mov') || lower.endsWith('.webm')) return Icons.videocam_outlined;
    return Icons.image_outlined;
  }
}
