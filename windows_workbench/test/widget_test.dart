import 'package:flutter_test/flutter_test.dart';
import 'package:windows_product_workbench/product.dart';
import 'package:windows_product_workbench/updater.dart';

void main() {
  test('LF 與 Windows CRLF CSV 都能匯入並匯出繁體商品', () {
    for (final newline in ['\n', '\r\n']) {
      final products = parseProductCsv('商品編號,品名,型號,條碼${newline}A-01,測試商品,M8,4712345678901');
      expect(products, hasLength(1));
      expect(products.single.get('型號'), 'M8');
      final restored = parseProductCsv(encodeProductCsv(products));
      expect(restored.single.name, '測試商品');
      expect(restored.single.code, 'A-01');
    }
  });

  test('條碼對點會回報匹配與未匹配項目', () {
    final products = parseProductCsv('商品編號,品名,條碼\r\nA-01,測試商品,4712345678901');
    final rows = findBarcodeMatches('訂單 4712345678901，另有 5901234123457', products);
    expect(rows, hasLength(2));
    expect(rows.first, contains('A-01 測試商品'));
    expect(rows.last, contains('未匹配'));
  });

  test('版本比大小：新版會大於目前版本', () {
    expect(WorkbenchUpdater.normalize('workbench-v0.3.1'), '0.3.1');
    expect(WorkbenchUpdater.compare('0.3.1', '0.3.0'), greaterThan(0));
    expect(WorkbenchUpdater.compare('0.3.0', '0.3.0'), 0);
    expect(WorkbenchUpdater.compare('0.2.9', '0.3.0'), lessThan(0));
  });

  test('安裝檔優先選 exe', () {
    final info = WorkbenchUpdateInfo(
      tag: 'workbench-v0.3.1',
      version: '0.3.1',
      name: 'v0.3.1',
      notes: '',
      htmlUrl: 'https://example.com',
      assets: const [
        WorkbenchAsset(name: 'checksums.txt', url: 'https://example.com/c', size: 10),
        WorkbenchAsset(name: 'Windows商品作業台-Setup.exe', url: 'https://example.com/a.exe', size: 100),
      ],
    );
    expect(info.installer?.name, 'Windows商品作業台-Setup.exe');
  });
}
