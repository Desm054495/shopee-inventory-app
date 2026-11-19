import 'package:flutter_test/flutter_test.dart';
import 'package:shopee_inventory_app/main.dart';

void main() {
  testWidgets('首頁顯示現場操作與資料來源入口', (tester) async {
    await tester.pumpWidget(const ShopeeInventoryApp());
    await tester.pumpAndSettle();
    expect(find.text('蝦皮商品盤點'), findsOneWidget);
    expect(find.text('掃描商品條碼'), findsOneWidget);
    expect(find.text('匯入 Excel／CSV'), findsOneWidget);
    expect(find.text('Google 試算表'), findsOneWidget);
  });
}
