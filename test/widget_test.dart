import 'package:flutter_test/flutter_test.dart';
import 'package:xmedia_downloader/app.dart';

void main() {
  testWidgets('首页渲染与解析入口 smoke test', (WidgetTester tester) async {
    await tester.pumpWidget(const XMediaApp());
    expect(find.text('XMedia Downloader'), findsWidgets);
    expect(find.text('解析媒体'), findsOneWidget);
    expect(find.text('下载选中（0）'), findsOneWidget);
    expect(find.byTooltip('下载历史'), findsOneWidget);
  });
}
