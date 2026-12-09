import 'package:flutter_test/flutter_test.dart';
import 'package:windows_product_workbench/product.dart';

void main() {
  test('匯入與匯出商品 CSV 保留繁體文字及欄位', () {
    final products = parseProductCsv('商品編號,品名,型號,條碼\nA-01,測試商品,M8,4712345678901');
    expect(products, hasLength(1));
    expect(products.single.get('型號'), 'M8');
    final restored = parseProductCsv(encodeProductCsv(products));
    expect(restored.single.name, '測試商品');
    expect(restored.single.code, 'A-01');
  });

  test('條碼對點會回報匹配與未匹配項目', () {
    final products = parseProductCsv('商品編號,品名,條碼\nA-01,測試商品,4712345678901');
    final rows = findBarcodeMatches('訂單 4712345678901，另有 5901234123457', products);
    expect(rows, hasLength(2));
    expect(rows.first, contains('A-01 測試商品'));
    expect(rows.last, contains('未匹配'));
  });
}
