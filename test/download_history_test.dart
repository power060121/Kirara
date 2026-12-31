import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xmedia_downloader/core/download_history.dart';

void main() {
  late Directory tmp;
  late HistoryStore store;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('xmedia_history_test');
    store = HistoryStore(baseDir: tmp.path);
  });

  tearDown(() async {
    if (tmp.existsSync()) await tmp.delete(recursive: true);
  });

  HistoryEntry entry(String id, {List<String> files = const ['a.jpg']}) => HistoryEntry(
        tweetId: id,
        tweetUrl: 'https://x.com/u/status/$id',
        authorHandle: 'u',
        text: 'hello $id',
        savedAt: DateTime(2026, 12, 31, 17, 30),
        directory: 'Download/XMediaDownloader',
        files: files,
      );

  test('空目录加载返回空列表', () async {
    expect(await store.load(), isEmpty);
  });

  test('save / load 往返保留全部字段', () async {
    await store.save([entry('100', files: ['1.jpg', '2.mp4'])]);
    final loaded = await store.load();
    expect(loaded, hasLength(1));
    final e = loaded.first;
    expect(e.tweetId, '100');
    expect(e.tweetUrl, 'https://x.com/u/status/100');
    expect(e.authorHandle, 'u');
    expect(e.text, 'hello 100');
    expect(e.directory, 'Download/XMediaDownloader');
    expect(e.files, ['1.jpg', '2.mp4']);
    expect(e.savedAt, DateTime(2026, 12, 31, 17, 30));
    expect(e.timeLabel, '2026-12-31 17:30');
  });

  test('upsert 最新在前且同一推文只保留一条', () async {
    await store.upsert(entry('1'));
    await store.upsert(entry('2'));
    var list = await store.upsert(entry('1', files: ['new.jpg']));
    expect(list.map((e) => e.tweetId).toList(), ['1', '2']);
    expect(list.first.files, ['new.jpg']);
    expect((await store.load()).length, 2);
  });

  test('remove 与 clear', () async {
    await store.save([entry('1'), entry('2')]);
    final afterRemove = await store.remove('1');
    expect(afterRemove.map((e) => e.tweetId).toList(), ['2']);
    expect((await store.load()).map((e) => e.tweetId).toList(), ['2']);
    await store.clear();
    expect(await store.load(), isEmpty);
  });

  test('损坏的 JSON 不抛异常，降级为空列表', () async {
    await File('${tmp.path}${Platform.pathSeparator}${HistoryStore.fileName}').writeAsString('{bad json');
    expect(await store.load(), isEmpty);
  });

  test('超出上限时截断到 maxEntries', () async {
    final many = List.generate(HistoryStore.maxEntries + 20, (i) => entry('t$i'));
    await store.save(many);
    expect((await store.load()).length, HistoryStore.maxEntries);
  });
}
