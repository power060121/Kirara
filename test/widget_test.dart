import 'package:flutter_test/flutter_test.dart';
import 'package:kirara/app.dart';

void main() {
  testWidgets('首页渲染与解析入口 smoke test', (WidgetTester tester) async {
    await tester.pumpWidget(const KiraraApp());
    expect(find.text('Kirara'), findsWidgets);
    expect(find.text('解析媒体'), findsOneWidget);
    expect(find.text('下载选中（0）'), findsOneWidget);
    expect(find.byTooltip('下载历史'), findsOneWidget);
    // 新增：右上角「下载任务」入口
    expect(find.byTooltip('下载任务'), findsOneWidget);
  });

  testWidgets('从首页可进入「下载任务」页，空状态提示可见', (WidgetTester tester) async {
    await tester.pumpWidget(const KiraraApp());
    await tester.pump();

    await tester.tap(find.byTooltip('下载任务'));
    await tester.pumpAndSettle();

    expect(find.text('下载任务'), findsOneWidget);
    expect(find.text('暂无下载任务'), findsOneWidget);

    // 返回首页
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('解析媒体'), findsOneWidget);
  });
}
