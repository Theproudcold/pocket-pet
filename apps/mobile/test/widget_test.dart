import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_pet_mobile/main.dart';

void main() {
  testWidgets('方向 A 主屏客厅渲染完整且可展开决策信箱与照料抽屉', (WidgetTester tester) async {
    await tester.pumpWidget(const PocketPetApp());
    await tester.pump();

    expect(find.text('糯米'), findsOneWidget);
    expect(find.text('背屏在线'), findsOneWidget);
    expect(find.text('查看'), findsOneWidget);

    // 点击喂食按钮触发状态变更
    await tester.tap(find.text('喂食'));
    await tester.pump();
    expect(find.textContaining('喂食完成'), findsOneWidget);

    // 打开决策信箱抽屉并验证 Diff 预览卡片（呼吸动画持续运行，使用固定帧推进）
    await tester.tap(find.text('查看'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.text('决策信箱'), findsOneWidget);
    expect(find.text('长按 1s 批准'), findsOneWidget);
  });
}
