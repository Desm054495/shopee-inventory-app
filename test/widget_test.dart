import 'dart:io';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:image_picker/image_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shopee_inventory_app/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('日誌儲存會限制筆數並遮住網址與敏感欄位', () async {
    expect(sanitizeLogText('https://example.test/private'), '[網址已隱去]');
    expect(sanitizeLogText('token=abc'), 'token=[已隱去]');
    SharedPreferences.setMockInitialValues({});
    for (var index = 0; index < appLogLimit + 2; index++) {
      await AppLog.record('info', '事件 $index', 'https://example.test/private?token=abc');
    }
    final entries = await AppLog.readAll();
    expect(entries.length, appLogLimit);
    expect(entries.first['event'], '事件 2');
    expect('${entries.last['detail']}', isNot(contains('https://')));
    expect('${entries.last['detail']}', isNot(contains('abc')));
    await AppLog.clear();
    expect(await AppLog.readAll(), isEmpty);
  });

  testWidgets('首開先要求下載最新商品資料', (tester) async {
    await tester.pumpWidget(const ShopeeInventoryApp());
    await tester.pumpAndSettle();

    expect(find.text('蝦皮商品盤點'), findsOneWidget);
    expect(find.text('進貨價錢盤點'), findsWidgets);
    expect(find.text('下載最新資料'), findsOneWidget);
    expect(find.text('掃碼'), findsNothing);
  });

  test('可依商品編號或已綁定條碼查找商品', () {
    final item = StockItem(code: 'A-001', name: '測試商品', barcodes: ['4710001234567']);
    expect(findProduct([item], 'A-001'), same(item));
    expect(findProduct([item], '4710001234567'), same(item));
    expect(findProduct([item], 'not-found'), isNull);
  });

  test('雲端 24 欄資料列可解析出庫位、照片與條碼', () {
    final item = StockItem.fromRow([
      'AMAHAD0631', '六角扳手 8mm', 'H8-100', '', '波頓', 'online', 'A-3', 12, 45, 99, 88,
      '是', '否', '正常', '4710001234567|4710007654321', '', 'https://item.example.com/a', 120, '已比價', 1700000000000,
      'https://cdn.example.com/a.jpg', '', -1, 0,
    ]);
    expect(item.stockZone, 'online');
    expect(item.location, 'A-3');
    expect(item.systemQty, 12);
    expect(item.cost, 45);
    expect(item.price, 99);
    expect(item.barcodes.length, 2);
    expect(item.photos.single, 'https://cdn.example.com/a.jpg');
    expect(item.buyUrl, 'https://item.example.com/a');
  });

  test('上傳的資料列跟下載的欄位順序一致', () {
    final item = StockItem(code: 'TAOHAD6003-2', name: '摺疊泡澡桶', model: '蒸氣灰', stockZone: 'online', location: 'A-5', systemQty: 3, cost: 120, price: 260);
    final row = item.toRow();
    expect(row.length, 25);
    expect(row[5], 'online');
    expect(row[6], 'A-5');
    expect(row[7], 3);
    expect(row[8], 120);
    expect(row[9], 260);
    final back = StockItem.fromRow(row);
    expect(back.location, 'A-5');
    expect(back.systemQty, 3);
    expect(back.cost, 120);
    expect(back.price, 260);
  });

  test('同一個編號的多個規格收成同一個品項', () {
    final items = [
      StockItem(code: 'TAOHAD2859', name: '摺疊泡澡桶', model: '太空兔'),
      StockItem(code: 'TAOHAD2859-2', name: '摺疊泡澡桶', model: '蒸氣灰'),
      StockItem(code: 'TAOHAD2859-3', name: '摺疊泡澡桶', model: '粉紅熊'),
      StockItem(code: 'NEW-20261202-01', name: '新品一'),
      StockItem(code: 'NEW-20261202-02', name: '新品二'),
    ];
    final groups = groupSpecs(items);
    expect(groups.length, 3);
    expect(groups.first.code, 'TAOHAD2859');
    expect(groups.first.items.length, 3);
    expect(groups.first.name, '摺疊泡澡桶');
    expect(groups.first.labels, ['太空兔', '蒸氣灰', '粉紅熊']);
    expect(groups[1].items.length, 1);
    expect(groups[2].items.length, 1);
  });

  test('同規格重複兩列標第 2 筆', () {
    final items = [
      StockItem(code: 'TAOHAD2861', name: '摺疊泡澡桶', model: '粉紅熊'),
      StockItem(code: 'TAOHAD2861-2', name: '摺疊泡澡桶', model: '粉紅熊'),
      StockItem(code: 'TAOHAD2861-3', name: '摺疊泡澡桶', model: '太空兔'),
    ];
    final group = groupSpecs(items).single;
    expect(group.labels, ['粉紅熊', '粉紅熊（同規格第 2 筆）', '太空兔']);
  });

  test('手機上還沒上傳的照片也算一筆待上傳', () {
    final base = StockItem(code: 'A1', name: '測試品', photos: const ['https://cdn.example.com/a.jpg']);
    final local = StockItem.fromMap({...base.toJson(), 'photosLocal': ['/data/user/0/app/files/photos/a.jpg']});
    final diffs = computeItemDiffs([local], [base]);
    expect(diffs.length, 1);
    final photo = diffs.single.fields.where((f) => f.label == '照片').toList();
    expect(photo.length, 1);
    expect(photo.single.to.contains('手機'), isTrue);
  });

  test('現場建的新商品只在手機上，上傳前算新商品', () {
    final local = StockItem(code: 'NEW-20261209-01', name: '現場建檔品', photosLocal: const ['/data/x.jpg']);
    final diffs = computeItemDiffs([local], const []);
    expect(diffs.length, 1);
    expect(diffs.single.isNew, isTrue);
  });

  test('照片先複製到手機 App 的資料夾，上傳完再刪掉', () async {
    final temp = await Directory.systemTemp.createTemp('photos');
    const channel = MethodChannel('cubelv/storage');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => call.method == 'appDir' ? '${temp.path}/photos' : null);
    final source = File('${temp.path}/shot.jpg')..writeAsBytesSync([1, 2, 3]);
    final saved = await stashPhotos([XFile(source.path)]);
    expect(saved.length, 1);
    expect(File(saved.single).existsSync(), isTrue);
    await removePhotoFiles(saved);
    expect(File(saved.single).existsSync(), isFalse);
  });
}

