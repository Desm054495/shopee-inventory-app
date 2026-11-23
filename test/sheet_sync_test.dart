import 'package:flutter_test/flutter_test.dart';
import 'package:shopee_inventory_app/sheet_sync.dart';

void main() {
  test('validates the exact 15-column master header', () {
    validateStockHeader(stockMasterHeaders);
    expect(() => validateStockHeader(['商品編號', '品名']), throwsStateError);
    final wrong = [...stockMasterHeaders]..[13] = '網址';
    expect(() => validateStockHeader(wrong), throwsStateError);
  });

  test('finds duplicate product codes instead of writing to ambiguous rows', () {
    final rows = <List<Object?>>[
      stockMasterHeaders,
      ['A-1', ...List.filled(14, '')],
      ['A-1', ...List.filled(14, '')],
    ];
    expect(() => uniqueCodeRows(rows), throwsStateError);
  });

  test('merges independent edits from phone and cloud without losing either', () {
    final baseline = ['A-1', 'Name', '', '', '', 'A-1', 2, 0, 10, 0, '是', '否', '正常', '111', ''];
    final local = [...baseline]..[6] = 4;
    final cloud = [...baseline]..[5] = 'B-2';

    final result = mergeStockRows(baseline, local, cloud);
    expect(result.hasConflict, isFalse);
    expect(result.values[6], 4);
    expect(result.values[5], 'B-2');
  });

  test('flags same-field concurrent edits and keeps the phone value for review', () {
    final baseline = ['A-1', 'Name', '', '', '', '', 2, 0, 10, 0, '是', '否', '正常', '', ''];
    final local = [...baseline]..[6] = 4;
    final cloud = [...baseline]..[6] = 5;

    final result = mergeStockRows(baseline, local, cloud);
    expect(result.hasConflict, isTrue);
    expect(result.conflictColumns, [6]);
    expect(result.values[6], 4);
  });

  test('does not report conflict when both sides independently set the same value', () {
    final baseline = ['A-1', 'Name', '', '', '', '', 2, 0, 10, 0, '是', '否', '正常', '', ''];
    final local = [...baseline]..[6] = 4;
    final cloud = [...baseline]..[6] = 4;

    final result = mergeStockRows(baseline, local, cloud);
    expect(result.hasConflict, isFalse);
    expect(result.values[6], 4);
  });

  test('quotes sheet titles and builds ranges beyond column Z', () {
    expect(quoteSheetTitle("店家's 商品"), "'店家''s 商品'");
    expect(columnName(15), 'O');
    expect(columnName(27), 'AA');
    expect(stockRowRange('商品主檔', 33), "'商品主檔'!A33:O33");
  });
}
