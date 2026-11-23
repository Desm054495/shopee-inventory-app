import 'package:flutter_test/flutter_test.dart';
import 'package:shopee_inventory_app/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('首開先要求下載商品總表，顯示兩項主要功能說明', (tester) async {
    await tester.pumpWidget(const ShopeeInventoryApp());
    await tester.pumpAndSettle();

    expect(find.text('蝦皮商品盤點'), findsOneWidget);
    expect(find.text('先下載商品總表'), findsOneWidget);
    expect(find.text('使用 Google 帳號登入'), findsOneWidget);
    expect(find.text('下載商品總表'), findsOneWidget);
    expect(find.textContaining('蝦皮商品盤點台'), findsOneWidget);
    expect(find.text('掃碼'), findsNothing);
    expect(find.text('商品'), findsNothing);
    expect(find.textContaining('商品總表'), findsWidgets);
  });

  test('可依商品編號或已綁定條碼查找商品', () {
    final item = StockItem(code: 'A-001', name: '測試商品', barcodes: ['4710001234567']);
    expect(findProduct([item], 'A-001'), same(item));
    expect(findProduct([item], '4710001234567'), same(item));
    expect(findProduct([item], 'not-found'), isNull);
  });
}
