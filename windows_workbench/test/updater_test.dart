import 'package:flutter_test/flutter_test.dart';
import 'package:windows_product_workbench/updater.dart';

void main() {
  test('版本比較', () {
    expect(WorkbenchUpdater.compare('0.3.9', '0.3.8'), greaterThan(0));
    expect(WorkbenchUpdater.compare('workbench-v0.3.8', '0.3.8'), 0);
    expect(WorkbenchUpdater.compare('0.3.10', '0.3.9'), greaterThan(0));
    expect(WorkbenchUpdater.compare('0.3.9', '0.4.0'), lessThan(0));
  });

  test('更新有免安裝壓縮檔時優先用它，並讀得到檢查碼', () {
    const info = WorkbenchUpdateInfo(
      tag: 'workbench-v0.3.9',
      version: '0.3.9',
      name: 'v0.3.9',
      notes: '',
      htmlUrl: '',
      assets: [
        WorkbenchAsset(name: 'Windows-Workbench-Setup.exe', url: 'https://example.com/a.exe', size: 10),
        WorkbenchAsset(
          name: 'Windows-Workbench-Portable.zip',
          url: 'https://example.com/a.zip',
          size: 20,
          digest: 'sha256:ABCDEF0123',
        ),
      ],
    );
    expect(info.preferred?.name, 'Windows-Workbench-Portable.zip');
    expect(info.portable?.sha256, 'abcdef0123');
    expect(info.installer?.name, 'Windows-Workbench-Setup.exe');
  });

  test('沒有壓縮檔時退回安裝程式', () {
    const info = WorkbenchUpdateInfo(
      tag: 'workbench-v0.3.8',
      version: '0.3.8',
      name: 'v0.3.8',
      notes: '',
      htmlUrl: '',
      assets: [
        WorkbenchAsset(name: 'Windows.-Setup.exe', url: 'https://example.com/a.exe', size: 10),
      ],
    );
    expect(info.portable, isNull);
    expect(info.preferred?.name, 'Windows.-Setup.exe');
  });
}
