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

  test('多組條碼依來源店家配對，預設留一組空白', () {
    final item = StockItem(
      code: 'A-02',
      name: '兩家店進貨',
      barcodes: const ['111', '222'],
      barcodeSources: const {'111': '店家甲', '222': '店家乙'},
    );
    final entries = barcodeEntriesOf(item);
    expect(entries, hasLength(2));
    expect(entries[0].source, '店家甲');
    expect(entries[0].barcode, '111');
    expect(entries[1].source, '店家乙');
    expect(entries[1].barcode, '222');
    final empty = barcodeEntriesOf(StockItem(code: 'A-03', name: '沒有條碼'));
    expect(empty, hasLength(1));
    expect(empty.single.barcode, isEmpty);
  });

  test('條碼組收成清單時會去掉空白列、保留店家對照', () {
    final merged = mergeBarcodeEntries(const [
      BarcodeEntry(barcode: '4710001', source: '泉友五金'),
      BarcodeEntry(barcode: '', source: '沒填條碼的店'),
      BarcodeEntry(barcode: '4710002', source: '蝦皮賣場 A'),
      BarcodeEntry(barcode: '4710001', source: '泉友五金'),
    ]);
    expect(merged.barcodes, ['4710001', '4710002']);
    expect(merged.sources['4710001'], '泉友五金');
    expect(merged.sources['4710002'], '蝦皮賣場 A');
    expect(merged.sources.containsKey(''), isFalse);
  });
}
