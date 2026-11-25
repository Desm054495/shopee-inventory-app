import 'package:flutter_test/flutter_test.dart';
import 'package:shopee_inventory_app/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('首開先要求下載最新商品資料', (tester) async {
    await tester.pumpWidget(const ShopeeInventoryApp());
    await tester.pumpAndSettle();

    expect(find.text('蝦皮商品盤點'), findsOneWidget);
    expect(find.text('先下載最新商品資料'), findsOneWidget);
    expect(find.text('下載最新資料'), findsOneWidget);
    expect(find.text('掃碼'), findsNothing);
  });

  test('可依商品編號或已綁定條碼查找商品', () {
    final item = StockItem(code: 'A-001', name: '測試商品', barcodes: ['4710001234567']);
    expect(findProduct([item], 'A-001'), same(item));
    expect(findProduct([item], '4710001234567'), same(item));
    expect(findProduct([item], 'not-found'), isNull);
  });

  test('雲端 20 欄資料列可解析出照片與條碼', () {
    final item = StockItem.fromRow([
      'AMAHAD0631', '六角扳手 8mm', 'H8-100', '', '波頓', 'A-3', 12, 45, 45, 0, '是', '否', '正常',
      '4710001234567|4710007654321', '', '', 0, '未比價', 0, 'https://cdn.example.com/a.jpg',
    ]);
    expect(item.barcodes.length, 2);
    expect(item.photos.single, 'https://cdn.example.com/a.jpg');
    expect(item.price, 45);
  });
}
