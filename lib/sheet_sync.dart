const List<String> stockMasterHeaders = [
  '商品編號', '品名', '型號', '關鍵詞', '廠牌', '庫存位置', '系統庫存',
  '採購價', '售價', '最低售價', '蝦皮上架', '露天上架', '狀態', '條碼', '備註',
];

class SheetRowMerge {
  const SheetRowMerge(this.values, this.conflictColumns);

  final List<Object?> values;
  final List<int> conflictColumns;

  bool get hasConflict => conflictColumns.isNotEmpty;
}

List<String> normalizeSheetRow(List<Object?> row) =>
    row.map((value) => '${value ?? ''}'.trim()).toList();

bool sameSheetRow(List<Object?> left, List<Object?> right) {
  final a = normalizeSheetRow(left);
  final b = normalizeSheetRow(right);
  while (a.length < stockMasterHeaders.length) a.add('');
  while (b.length < stockMasterHeaders.length) b.add('');
  return a.take(stockMasterHeaders.length).toList().toString() ==
      b.take(stockMasterHeaders.length).toList().toString();
}

void validateStockHeader(List<Object?>? row) {
  if (row == null || row.length < stockMasterHeaders.length) {
    throw StateError('商品主檔欄位不足，必須包含完整 15 欄。');
  }
  final actual = normalizeSheetRow(row);
  for (var i = 0; i < stockMasterHeaders.length; i++) {
    if (actual[i] != stockMasterHeaders[i]) {
      throw StateError(
        '第 ${i + 1} 欄應為「${stockMasterHeaders[i]}」，目前是「${actual[i]}」。',
      );
    }
  }
}

Map<String, int> uniqueCodeRows(List<List<Object?>> values) {
  final result = <String, int>{};
  for (var index = 1; index < values.length; index++) {
    final row = values[index];
    final code = row.isEmpty ? '' : '${row[0] ?? ''}'.trim();
    if (code.isEmpty) continue;
    if (result.containsKey(code)) {
      throw StateError('雲端商品編號「$code」重複，已停止同步以免更新錯誤商品。');
    }
    result[code] = index + 1;
  }
  return result;
}

SheetRowMerge mergeStockRows(
  List<Object?> baseline,
  List<Object?> local,
  List<Object?> cloud,
) {
  final merged = <Object?>[];
  final conflicts = <int>[];
  for (var index = 0; index < stockMasterHeaders.length; index++) {
    final baseValue = index < baseline.length ? baseline[index] : '';
    final localValue = index < local.length ? local[index] : '';
    final cloudValue = index < cloud.length ? cloud[index] : '';
    final baseText = '${baseValue ?? ''}'.trim();
    final localText = '${localValue ?? ''}'.trim();
    final cloudText = '${cloudValue ?? ''}'.trim();
    final localChanged = localText != baseText;
    final cloudChanged = cloudText != baseText;
    if (localChanged && cloudChanged && localText != cloudText) {
      conflicts.add(index);
      merged.add(localValue);
    } else {
      merged.add(localChanged ? localValue : cloudValue);
    }
  }
  return SheetRowMerge(merged, conflicts);
}

String quoteSheetTitle(String title) => "'${title.replaceAll("'", "''")}'";

String columnName(int column) {
  if (column < 1) throw ArgumentError.value(column, 'column');
  var current = column;
  var result = '';
  while (current > 0) {
    final remainder = (current - 1) % 26;
    result = String.fromCharCode(65 + remainder) + result;
    current = (current - 1) ~/ 26;
  }
  return result;
}

String stockRowRange(String title, int rowNumber) =>
    '${quoteSheetTitle(title)}!A$rowNumber:${columnName(stockMasterHeaders.length)}$rowNumber';
