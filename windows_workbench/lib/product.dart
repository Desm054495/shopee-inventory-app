import 'dart:convert';

/// Windows 商品作業台的商品資料模型，與手機版 App、盤點台後端共用同一套 25 欄。
///
/// 25 欄順序（跟後端 mobile export / import 一致）：
/// [0]編號 [1]品名 [2]型號 [3]關鍵詞 [4]廠牌 [5]庫存區 [6]庫位 [7]系統庫存
/// [8]採購價 [9]售價 [10]最低售價 [11]蝦皮 [12]露天 [13]狀態 [14]條碼 [15]備註
/// [16]購買網址 [17]通路價 [18]比價狀態 [19]比價時間 [20]照片 [21]價格紀錄
/// [22]上次盤點數量 [23]上次盤點時間 [24]條碼來源

int _int(dynamic value) {
  if (value == null) return 0;
  if (value is int) return value;
  if (value is double) return value.round();
  if (value is bool) return value ? 1 : 0;
  final text = '$value'.replaceAll(RegExp(r'[^0-9\-]'), '');
  if (text.isEmpty || text == '-') return 0;
  return int.tryParse(text) ?? 0;
}

double _double(dynamic value) {
  if (value == null) return 0;
  if (value is double) return value;
  if (value is int) return value.toDouble();
  if (value is bool) return value ? 1 : 0;
  final text = '$value'.replaceAll(RegExp(r'[^0-9.\-]'), '');
  if (text.isEmpty) return 0;
  return double.tryParse(text) ?? 0;
}

bool _bool(dynamic value) {
  if (value is bool) return value;
  final text = '$value'.trim().toLowerCase();
  return ['1', 'true', '是', 'y', 'yes'].contains(text);
}

List<String> _stringList(dynamic value) {
  if (value == null) return [];
  if (value is List) {
    return value.map((entry) => '$entry'.trim()).where((entry) => entry.isNotEmpty).toList();
  }
  final text = '$value'.trim();
  if (text.isEmpty) return [];
  if (text.startsWith('[')) {
    try {
      final decoded = jsonDecode(text);
      if (decoded is List) {
        return decoded.map((entry) => '$entry'.trim()).where((entry) => entry.isNotEmpty).toList();
      }
    } catch (_) {}
  }
  return text.split(RegExp(r'[|,，、;；/\s]+')).map((entry) => entry.trim()).where((entry) => entry.isNotEmpty).toList();
}

Map<String, String> _sourceMap(dynamic value) {
  if (value == null) return {};
  if (value is Map) {
    final out = <String, String>{};
    for (final entry in value.entries) {
      final key = '${entry.key}'.trim();
      final source = '${entry.value}'.trim();
      if (key.isNotEmpty && source.isNotEmpty) out[key] = source;
    }
    return out;
  }
  final text = '$value'.trim();
  if (text.isEmpty) return {};
  try {
    final decoded = jsonDecode(text);
    if (decoded is Map) return _sourceMap(decoded);
  } catch (_) {}
  return {};
}

List<Map<String, dynamic>> _historyList(dynamic value) {
  if (value == null) return [];
  if (value is List) {
    return value.whereType<Map>().map((entry) => Map<String, dynamic>.from(entry)).toList();
  }
  final text = '$value'.trim();
  if (text.isEmpty) return [];
  try {
    final decoded = jsonDecode(text);
    if (decoded is List) {
      return decoded.whereType<Map>().map((entry) => Map<String, dynamic>.from(entry)).toList();
    }
  } catch (_) {}
  return [];
}

String _cell(List<Object?> row, int index) => index < row.length ? '${row[index] ?? ''}' : '';

List<String> _splitCell(String text) {
  if (text.trim().isEmpty) return [];
  return text.split('|').map((entry) => entry.trim()).where((entry) => entry.isNotEmpty).toList();
}

class StockItem {
  StockItem({
    required this.code,
    required this.name,
    this.model = '',
    this.keywords = '',
    this.brandName = '',
    this.stockZone = '',
    this.location = '',
    this.systemQty = 0,
    this.cost = 0,
    this.price = 0,
    this.minPrice = 0,
    this.shopeeListed = false,
    this.rutenListed = false,
    this.status = '正常',
    this.barcodes = const [],
    this.barcodeSources = const {},
    this.note = '',
    this.buyUrl = '',
    this.buyPrice = 0,
    this.buyPriceStatus = '未比價',
    this.buyPriceCheckedAt = 0,
    this.buyCurrency = '',
    this.buyPriceNote = '',
    this.photos = const [],
    this.photosLocal = const [],
    this.priceHistory = const [],
    this.lastCountedQty = -1,
    this.lastCountedAt = 0,
    this.priceCheckedAt = 0,
    this.priceCheckedBy = '',
    this.id = '',
  });

  final String code;
  String name;
  String model;
  String keywords;
  String brandName;
  String stockZone;
  String location;
  int systemQty;
  double cost;
  double price;
  double minPrice;
  bool shopeeListed;
  bool rutenListed;
  String status;
  List<String> barcodes;

  /// 這個條碼是哪一家進的貨：{ 條碼: 店家名稱 }
  Map<String, String> barcodeSources;

  String note;
  String buyUrl;
  double buyPrice;
  String buyPriceStatus;
  int buyPriceCheckedAt;
  String buyCurrency;
  String buyPriceNote;

  /// 已經在盤點台的照片網址
  List<String> photos;

  /// 還在本機、按上傳才會送上去的照片路徑（Windows 上就是選到的檔案路徑）
  List<String> photosLocal;

  /// 價格變更歷史：新的一筆在最前面
  List<Map<String, dynamic>> priceHistory;
  int lastCountedQty;
  int lastCountedAt;
  /// 按過「盤價完成」的時間（epoch 毫秒），0 表示還沒按過
  int priceCheckedAt;
  String priceCheckedBy;
  String id;

  factory StockItem.fromMap(Map<String, dynamic> map) => StockItem(
        code: '${map['code'] ?? ''}',
        name: '${map['name'] ?? ''}',
        model: '${map['model'] ?? ''}',
        keywords: '${map['keywords'] ?? ''}',
        brandName: '${map['brand'] ?? ''}',
        stockZone: '${map['stockZone'] ?? ''}',
        location: '${map['location'] ?? ''}',
        systemQty: _int(map['systemQty']),
        cost: _double(map['cost']),
        price: _double(map['price']),
        minPrice: _double(map['minPrice']),
        shopeeListed: _bool(map['shopeeListed']),
        rutenListed: _bool(map['rutenListed']),
        status: '${map['status'] ?? '正常'}',
        barcodes: _stringList(map['barcodes']),
        barcodeSources: _sourceMap(map['barcodeSources']),
        note: '${map['note'] ?? ''}',
        buyUrl: '${map['buyUrl'] ?? ''}',
        buyPrice: _double(map['buyPrice']),
        buyPriceStatus: '${map['buyPriceStatus'] ?? '未比價'}',
        buyPriceCheckedAt: _int(map['buyPriceCheckedAt']),
        buyCurrency: '${map['buyCurrency'] ?? ''}',
        buyPriceNote: '${map['buyPriceNote'] ?? ''}',
        photos: _stringList(map['photos']),
        photosLocal: _stringList(map['photosLocal']),
        priceHistory: _historyList(map['priceHistory']),
        lastCountedQty: map['lastCountedQty'] == null ? -1 : _int(map['lastCountedQty']),
        lastCountedAt: _int(map['lastCountedAt']),
        priceCheckedAt: _int(map['priceCheckedAt']),
        priceCheckedBy: '${map['priceCheckedBy'] ?? ''}',
        id: '${map['id'] ?? ''}',
      );

  /// 還沒上傳到盤點台的新商品（沒有雲端 id）
  bool get isLocalOnly => id.isEmpty;

  StockItem withPhotos({required List<String> photos, required List<String> photosLocal}) => StockItem(
        code: code,
        name: name,
        model: model,
        keywords: keywords,
        brandName: brandName,
        stockZone: stockZone,
        location: location,
        systemQty: systemQty,
        cost: cost,
        price: price,
        minPrice: minPrice,
        shopeeListed: shopeeListed,
        rutenListed: rutenListed,
        status: status,
        barcodes: barcodes,
        barcodeSources: barcodeSources,
        note: note,
        buyUrl: buyUrl,
        buyPrice: buyPrice,
        buyPriceStatus: buyPriceStatus,
        buyPriceCheckedAt: buyPriceCheckedAt,
        buyCurrency: buyCurrency,
        buyPriceNote: buyPriceNote,
        photos: photos,
        photosLocal: photosLocal,
        priceHistory: priceHistory,
        lastCountedQty: lastCountedQty,
        lastCountedAt: lastCountedAt,
        priceCheckedAt: priceCheckedAt,
        priceCheckedBy: priceCheckedBy,
        id: id,
      );

  factory StockItem.fromRow(List<Object?> row) => StockItem(
        code: _cell(row, 0).trim(),
        name: _cell(row, 1),
        model: _cell(row, 2),
        keywords: _cell(row, 3),
        brandName: _cell(row, 4),
        stockZone: _cell(row, 5),
        location: _cell(row, 6),
        systemQty: _int(_cell(row, 7)),
        cost: _double(_cell(row, 8)),
        price: _double(_cell(row, 9)),
        minPrice: _double(_cell(row, 10)),
        shopeeListed: _bool(_cell(row, 11)),
        rutenListed: _bool(_cell(row, 12)),
        status: _cell(row, 13).isEmpty ? '正常' : _cell(row, 13),
        barcodes: _splitCell(_cell(row, 14)),
        barcodeSources: _sourceMap(_cell(row, 24)),
        note: _cell(row, 15),
        buyUrl: _cell(row, 16),
        buyPrice: _double(_cell(row, 17)),
        buyPriceStatus: _cell(row, 18).isEmpty ? '未比價' : _cell(row, 18),
        buyPriceCheckedAt: _int(_cell(row, 19)),
        photos: _splitCell(_cell(row, 20)),
        priceHistory: _historyList(_cell(row, 21)),
        lastCountedQty: _cell(row, 22).isEmpty ? -1 : _int(_cell(row, 22)),
        lastCountedAt: _int(_cell(row, 23)),
        priceCheckedAt: _int(_cell(row, 25)),
        priceCheckedBy: _cell(row, 26),
      );

  Map<String, dynamic> toJson() => {
        'code': code,
        'name': name,
        'model': model,
        'keywords': keywords,
        'brand': brandName,
        'stockZone': stockZone,
        'location': location,
        'systemQty': systemQty,
        'cost': cost,
        'price': price,
        'minPrice': minPrice,
        'shopeeListed': shopeeListed,
        'rutenListed': rutenListed,
        'status': status,
        'barcodes': barcodes,
        'barcodeSources': barcodeSources,
        'note': note,
        'buyUrl': buyUrl,
        'buyPrice': buyPrice,
        'buyPriceStatus': buyPriceStatus,
        'buyPriceCheckedAt': buyPriceCheckedAt,
        'buyCurrency': buyCurrency,
        'buyPriceNote': buyPriceNote,
        'photos': photos,
        'photosLocal': photosLocal,
        'priceHistory': priceHistory,
        'lastCountedQty': lastCountedQty,
        'lastCountedAt': lastCountedAt,
        'priceCheckedAt': priceCheckedAt,
        'priceCheckedBy': priceCheckedBy,
        'id': id,
      };

  List<Object?> toRow() => [
        code,
        name,
        model,
        keywords,
        brandName,
        stockZone,
        location,
        systemQty,
        cost,
        price,
        minPrice,
        shopeeListed ? '是' : '否',
        rutenListed ? '是' : '否',
        status,
        barcodes.join('|'),
        note,
        buyUrl,
        buyPrice,
        buyPriceStatus,
        buyPriceCheckedAt,
        photos.join('|'),
        priceHistory.isEmpty ? '' : jsonEncode(priceHistory),
        lastCountedQty,
        lastCountedAt,
        barcodes.isEmpty || barcodeSources.isEmpty ? '' : jsonEncode(barcodeSources),
        priceCheckedAt,
        priceCheckedBy,
      ];

  String get display => name.isEmpty ? code : name;
  String get priceText => price == 0 ? '未填' : price.toStringAsFixed(price % 1 == 0 ? 0 : 2);
}

/// 一組進貨來源條碼：來源店家和這家店的條碼。
class BarcodeEntry {
  const BarcodeEntry({required this.barcode, required this.source});
  final String barcode;
  final String source;
}

/// 把商品的條碼與來源店家整理成一組一組（店家＋條碼）；預設至少一組，沒有條碼時給一組空白。
List<BarcodeEntry> barcodeEntriesOf(StockItem item) {
  final entries = <BarcodeEntry>[];
  final seen = <String>{};
  for (final raw in item.barcodes) {
    final barcode = raw.trim();
    if (barcode.isEmpty || !seen.add(barcode)) continue;
    entries.add(BarcodeEntry(barcode: barcode, source: (item.barcodeSources[barcode] ?? '').trim()));
  }
  for (final entry in item.barcodeSources.entries) {
    final barcode = entry.key.trim();
    if (barcode.isEmpty || !seen.add(barcode)) continue;
    entries.add(BarcodeEntry(barcode: barcode, source: entry.value.trim()));
  }
  if (entries.isEmpty) entries.add(const BarcodeEntry(barcode: '', source: ''));
  return entries;
}

/// 把表單上每一組（來源店家、店家條碼）收成要儲存的條碼清單與來源對照。
({List<String> barcodes, Map<String, String> sources}) mergeBarcodeEntries(Iterable<BarcodeEntry> entries) {
  final barcodes = <String>[];
  final sources = <String, String>{};
  for (final entry in entries) {
    final barcode = entry.barcode.trim();
    if (barcode.isEmpty) continue;
    if (!barcodes.contains(barcode)) barcodes.add(barcode);
    final source = entry.source.trim();
    if (source.isNotEmpty) {
      sources[barcode] = source;
    } else {
      sources.remove(barcode);
    }
  }
  return (barcodes: barcodes, sources: sources);
}

/// 一張盤點單的即時摘要（雲端 mobile counts / countDetail 回傳）
class StockCountSheet {
  StockCountSheet({
    required this.id,
    required this.name,
    required this.season,
    required this.scope,
    required this.zoneFilter,
    required this.zoneLabel,
    required this.scopeText,
    required this.status,
    required this.reviewNote,
    required this.totalItems,
    required this.countedCount,
    required this.uncounted,
    required this.diffCount,
    required this.diffTotal,
    required this.percent,
    required this.startedAt,
    required this.submittedAt,
    required this.approvedAt,
    this.isCurrentSeason = false,
    this.progressMode = 'qty',
    Map<int, int>? levelCounts,
    this.auditedCount = 0,
    this.markedCount = 0,
    this.level4Count = 0,
  }): levelCounts = levelCounts ?? {0: 0, 1: 0, 2: 0, 3: 0, 4: 0};

  final String id;
  final String name;
  final String season;
  final String scope;
  final String zoneFilter;
  final String zoneLabel;
  final String scopeText;
  final String status;
  final String reviewNote;
  int totalItems;
  int countedCount;
  int uncounted;
  int diffCount;
  num diffTotal;
  num percent;
  final int startedAt;
  final int submittedAt;
  final int approvedAt;
  final bool isCurrentSeason;
  /// qty 看實盤數量；audit 是外店盤查區，看有沒有確認盤查過
  final String progressMode;
  /// 完成度分級件數（0～4 級）
  Map<int, int> levelCounts;
  /// 外店盤查區已盤查件數：資料補齊到第 4 級，或人工按過確認無誤／改過資料
  int auditedCount;
  /// 按過「已盤點」記下實盤數量的件數
  int markedCount;
  /// 資料補齊到第 4 級的件數
  int level4Count;

  bool get isAuditMode => progressMode == 'audit' || zoneFilter == 'external';

  int levelCount(int level) => levelCounts[level] ?? 0;

  factory StockCountSheet.fromMap(Map<String, dynamic> map) {
    final total = _int(map['totalItems'] ?? map['total']);
    final counted = _int(map['countedCount']);
    return StockCountSheet(
      id: '${map['id'] ?? ''}',
      name: '${map['name'] ?? '盤點單'}',
      season: '${map['season'] ?? ''}',
      scope: '${map['scope'] ?? ''}',
      zoneFilter: '${map['zoneFilter'] ?? ''}',
      zoneLabel: '${map['zoneLabel'] ?? ''}',
      scopeText: '${map['scopeText'] ?? ''}',
      status: '${map['status'] ?? '進行中'}',
      reviewNote: '${map['reviewNote'] ?? ''}',
      totalItems: total,
      countedCount: counted,
      uncounted: map['uncounted'] == null ? (total - counted).clamp(0, total) : _int(map['uncounted']),
      diffCount: _int(map['diffCount']),
      diffTotal: _num(map['diffTotal']),
      percent: map['percent'] == null
          ? (total > 0 ? (counted / total * 1000).round() / 10 : 0)
          : _num(map['percent']),
      startedAt: _int(map['startedAt']),
      submittedAt: _int(map['submittedAt']),
      approvedAt: _int(map['approvedAt']),
      isCurrentSeason: map['isCurrentSeason'] == true,
      progressMode: '${map['progressMode'] ?? ((map['zoneFilter'] ?? '') == 'external' ? 'audit' : 'qty')}',
      levelCounts: _toLevelCounts(map['levelCounts']),
      auditedCount: _int(map['auditedCount']),
      markedCount: _int(map['markedCount']),
      level4Count: _int(map['level4Count']),
    );
  }

  void applySummary(Map<String, dynamic> summary) {
    totalItems = _int(summary['total'] ?? summary['totalItems'] ?? totalItems);
    countedCount = _int(summary['countedCount'] ?? countedCount);
    uncounted = _int(summary['uncounted'] ?? uncounted);
    diffCount = _int(summary['diffCount'] ?? diffCount);
    diffTotal = _num(summary['diffTotal'] ?? diffTotal);
    percent = _num(summary['percent'] ?? percent);
    final levelsRaw = summary['levelCounts'];
    if (levelsRaw is Map) levelCounts = _toLevelCounts(levelsRaw);
    if (summary['auditedCount'] != null) auditedCount = _int(summary['auditedCount']);
    if (summary['markedCount'] != null) markedCount = _int(summary['markedCount']);
    if (summary['level4Count'] != null) level4Count = _int(summary['level4Count']);
  }
}

Map<int, int> _toLevelCounts(Object? raw) {
  final result = <int, int>{0: 0, 1: 0, 2: 0, 3: 0, 4: 0};
  if (raw is Map) {
    for (final entry in raw.entries) {
      final level = int.tryParse('${entry.key}');
      if (level == null || level < 0 || level > 4) continue;
      result[level] = _int(entry.value);
    }
  }
  return result;
}

/// 盤點單裡的一件商品：系統數量、實盤數量（沒盤是 null）與差異
class StockCountLine {
  StockCountLine({
    required this.id,
    required this.code,
    required this.name,
    required this.location,
    required this.stockZone,
    required this.zoneLabel,
    required this.systemQty,
    required this.countedQty,
    required this.diff,
    required this.barcodes,
    this.audited = false,
    this.auditAt = 0,
    this.auditBy = '',
    this.status = '',
    this.completionLevel = 0,
    this.completionLevelLabel = '',
    this.missingFields = const [],
    this.priceCheckedAt = 0,
    this.priceCheckedBy = '',
  });

  final String id;
  final String code;
  final String name;
  final String location;
  final String stockZone;
  final String zoneLabel;
  final int systemQty;
  int? countedQty;
  int? diff;
  final List<String> barcodes;
  bool audited;
  int auditAt;
  String auditBy;
  final String status;
  final int completionLevel;
  final String completionLevelLabel;
  final List<String> missingFields;
  final int priceCheckedAt;
  final String priceCheckedBy;

  factory StockCountLine.fromMap(Map<String, dynamic> map) => StockCountLine(
        id: '${map['id'] ?? ''}',
        code: '${map['code'] ?? ''}',
        name: '${map['name'] ?? ''}',
        location: '${map['location'] ?? ''}',
        stockZone: '${map['stockZone'] ?? ''}',
        zoneLabel: '${map['zoneLabel'] ?? ''}',
        systemQty: _int(map['systemQty']),
        countedQty: map['countedQty'] == null ? null : _int(map['countedQty']),
        diff: map['diff'] == null ? null : _int(map['diff']),
        barcodes: ((map['barcodes'] as List?) ?? const []).map((one) => '$one').toList(),
        audited: map['audited'] == true,
        auditAt: _int(map['auditAt']),
        auditBy: '${map['auditBy'] ?? ''}',
        status: '${map['status'] ?? ''}',
        completionLevel: _int(map['completionLevel']),
        completionLevelLabel: '${map['completionLevelLabel'] ?? ''}',
        missingFields: ((map['missingFields'] as List?) ?? const []).map((one) => '$one').toList(),
        priceCheckedAt: _int(map['priceCheckedAt']),
        priceCheckedBy: '${map['priceCheckedBy'] ?? ''}',
      );

  String get completionLevelBadge => completionLevelLabel.isEmpty ? '第$completionLevel級' : completionLevelLabel;
  String get missingText => missingFields.isEmpty ? '資料齊全' : '缺 ${missingFields.join('、')}';

  void applyCounted(int? qty) {
    countedQty = qty;
    diff = qty == null ? null : qty - systemQty;
  }

  void applyAudited(bool value, int at, String by) {
    audited = value;
    auditAt = at;
    auditBy = by;
  }
}

num _num(Object? value) {
  if (value is num) return value;
  return num.tryParse('${value ?? ''}'.trim()) ?? 0;
}

StockItem? findProduct(List<StockItem> items, String input) {
  final key = input.trim().toLowerCase();
  if (key.isEmpty) return null;
  for (final item in items) {
    if (item.code.toLowerCase() == key) return item;
    for (final barcode in item.barcodes) {
      if (barcode.toLowerCase() == key) return item;
    }
  }
  return null;
}

/// 一筆商品的一個欄位前後差異
class FieldDiff {
  FieldDiff(this.label, this.from, this.to, {this.isPrice = false});
  final String label;
  final String from;
  final String to;
  final bool isPrice;
}

/// 本次作業跟下載當時比，哪一筆商品變了什麼
class ItemDiff {
  ItemDiff({required this.item, this.base, required this.fields});
  final StockItem item;
  final StockItem? base;
  final List<FieldDiff> fields;
  bool selected = true;
  bool get isNew => base == null;
  String get code => item.code;
}

String fmtMoney(num value) => value == value.roundToDouble() ? value.toStringAsFixed(0) : value.toStringAsFixed(1);

/// 12/04 13:20（本機時間）
String fmtDateTime(int ms) {
  final date = DateTime.fromMillisecondsSinceEpoch(ms).toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${date.month}/${date.day} ${two(date.hour)}:${two(date.minute)}';
}

List<ItemDiff> computeItemDiffs(List<StockItem> items, List<StockItem> baseline) {
  final byCode = <String, StockItem>{for (final entry in baseline) entry.code.trim().toUpperCase(): entry};
  final result = <ItemDiff>[];
  for (final item in items) {
    final base = byCode[item.code.trim().toUpperCase()];
    final fields = <FieldDiff>[];
    if (base != null) {
      void text(String label, String before, String after) {
        if (before.trim() == after.trim()) return;
        fields.add(FieldDiff(label, before.trim().isEmpty ? '（空）' : before, after.trim().isEmpty ? '（空）' : after));
      }

      void number(String label, num before, num after, {bool isPrice = false}) {
        if (before == after) return;
        fields.add(FieldDiff(label, fmtMoney(before), fmtMoney(after), isPrice: isPrice));
      }

      text('品名', base.name, item.name);
      text('型號', base.model, item.model);
      text('庫位', base.location, item.location);
      number('系統庫存', base.systemQty, item.systemQty);
      number('採購價', base.cost, item.cost, isPrice: true);
      number('售價', base.price, item.price, isPrice: true);
      number('最低售價', base.minPrice, item.minPrice, isPrice: true);
      text('狀態', base.status, item.status);
      if (base.priceCheckedAt != item.priceCheckedAt) {
        fields.add(FieldDiff('盤價完成', base.priceCheckedAt > 0 ? '已盤價完成' : '未盤價完成', item.priceCheckedAt > 0 ? '已盤價完成' : '未盤價完成'));
      }
      final beforeBarcode = base.barcodes.join('、');
      final afterBarcode = item.barcodes.join('、');
      text('條碼', beforeBarcode.isEmpty ? '（沒有）' : beforeBarcode, afterBarcode.isEmpty ? '（沒有）' : afterBarcode);
      text('備註', base.note, item.note);
      var samePhotos = base.photos.length == item.photos.length;
      if (samePhotos) {
        for (var index = 0; index < base.photos.length; index++) {
          if (base.photos[index] != item.photos[index]) {
            samePhotos = false;
            break;
          }
        }
      }
      final localCount = item.photosLocal.length;
      if (samePhotos && localCount > 0) samePhotos = false;
      if (!samePhotos) {
        final afterCount = item.photos.length + localCount;
        fields.add(FieldDiff(
          '照片',
          base.photos.isEmpty ? '（沒有）' : '${base.photos.length} 張',
          afterCount == 0 ? '（沒有）' : '$afterCount 張${localCount > 0 ? '（$localCount 張待上傳）' : ''}',
        ));
      }
    }
    if (base == null || fields.isNotEmpty) {
      result.add(ItemDiff(item: item, base: base, fields: fields));
    }
  }
  result.sort((left, right) {
    if (left.isNew != right.isNew) return left.isNew ? -1 : 1;
    return left.item.location.compareTo(right.item.location);
  });
  return result;
}

/// 一張選品資料卡：上傳的新商品要填的 6 項必填
class SelectionCard {
  SelectionCard({
    required this.code,
    required this.name,
    this.model = '',
    this.barcodes = const [],
    this.photos = const [],
    this.supplierSource = '',
    this.category = '',
    this.priceRange = '',
    this.spec = '',
    this.supplier = '',
    this.url = '',
    this.sellingPoints = '',
    this.doneAt = 0,
  });

  final String code;
  final String name;
  final String model;
  final List<String> barcodes;
  final List<String> photos;

  /// 商品檔條碼記的進貨店家，第一次打開先用它當供應商
  final String supplierSource;

  String category;
  String priceRange;
  String spec;
  String supplier;
  String url;
  String sellingPoints;
  int doneAt;

  factory SelectionCard.fromMap(Map<String, dynamic> map) => SelectionCard(
        code: '${map['code'] ?? ''}',
        name: '${map['name'] ?? ''}',
        model: '${map['model'] ?? ''}',
        barcodes: _stringList(map['barcodes']),
        photos: _stringList(map['photos']),
        supplierSource: '${map['supplierSource'] ?? ''}',
        category: '${map['cardCategory'] ?? ''}',
        priceRange: '${map['cardPriceRange'] ?? ''}',
        spec: '${map['cardSpec'] ?? ''}',
        supplier: '${map['cardSupplier'] ?? ''}',
        url: '${map['cardUrl'] ?? ''}',
        sellingPoints: '${map['cardSellingPoints'] ?? ''}',
        doneAt: _int(map['cardDoneAt']),
      );

  /// 6 項必填已經填了幾個
  int get filledCount => [category, priceRange, spec, supplier, url, sellingPoints]
      .where((value) => value.trim().isNotEmpty)
      .length;

  bool get complete => filledCount >= 6;
  bool get done => doneAt > 0;
}

String encodeAuditEntry(DateTime at, String actor, String action, String detail) =>
    jsonEncode({'at': at.toIso8601String(), 'actor': actor, 'action': action, 'detail': detail});
