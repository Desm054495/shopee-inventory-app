import 'package:flutter_test/flutter_test.dart';
import 'package:windows_product_workbench/product.dart';

void main() {
  test('25 欄往返：編號品名條碼照片來源都不會掉', () {
    final item = StockItem(
      code: 'A-01',
      name: '測試商品',
      model: 'M8',
      systemQty: 3,
      cost: 100,
      price: 199,
      barcodes: const ['4712345678901'],
      barcodeSources: const {'4712345678901': '某店家'},
      photos: const ['https://example.com/a.jpg'],
    );
    final back = StockItem.fromRow(item.toRow());
    expect(back.code, 'A-01');
    expect(back.name, '測試商品');
    expect(back.model, 'M8');
    expect(back.systemQty, 3);
    expect(back.cost, 100);
    expect(back.price, 199);
    expect(back.barcodes, ['4712345678901']);
    expect(back.barcodeSources['4712345678901'], '某店家');
    expect(back.photos, ['https://example.com/a.jpg']);
  });

  test('差異比對會抓到改價與新增照片', () {
    final base = StockItem(code: 'A-01', name: '測試商品', price: 100);
    final changed = StockItem(code: 'A-01', name: '測試商品', price: 120, photosLocal: const [r'C:\tmp\a.jpg']);
    final diffs = computeItemDiffs([changed], [base]);
    expect(diffs, hasLength(1));
    expect(diffs.single.fields.any((field) => field.label == '售價'), isTrue);
    expect(diffs.single.fields.any((field) => field.label == '照片'), isTrue);
  });

  test('選品資料卡六項填齊才算完成', () {
    final card = SelectionCard(code: 'NEW-20261215-01', name: '新品');
    expect(card.complete, isFalse);
    card
      ..category = '戶外'
      ..priceRange = '100~200'
      ..spec = 'M8'
      ..supplier = '某店家'
      ..url = 'https://example.com'
      ..sellingPoints = '好用';
    expect(card.complete, isTrue);
    expect(card.filledCount, 6);
  });
}
