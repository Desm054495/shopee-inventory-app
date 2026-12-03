import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:shared_preferences/shared_preferences.dart';

const Color ink = Color(0xFF192126);
const Color brand = Color(0xFF27685E);

/// CubeLV「蝦皮商品盤點台」手機資料介面
const String apiBase = 'https://app-api.cubelv.com';
const String pluginDir = '5c835331cc7f8de0ff031679';
const String memberId = '6a863eb1024ce0476d61dc';
const String mobileToken = 'cubelv-shunsyuan-2026';
final Uri mobileUri = Uri.parse('$apiBase/webhook/$memberId/$pluginDir/mobile');

/// 價格截圖自動上傳：走 Apps Script 佇列，盤點台再拉回來讀價
const String shotGasUrl = 'https://script.google.com/macros/s/AKfycbyZrNQfZbGXs9Svr5svnG6TznRR4OQPV4vJ5u5LAD_dXYvk-8x-NlUsdnWmfUxGNtbGyg/exec';
const String shotGasSecret = 'cubelv-shunsyuan-2026';

void main() => runApp(const ShopeeInventoryApp());

Future<Map<String, dynamic>> callMobile(Map<String, dynamic> body) async {
  final response = await http
      .post(
        mobileUri,
        headers: const {'Content-Type': 'application/json'},
        body: jsonEncode({...body, 'token': mobileToken}),
      )
      .timeout(const Duration(seconds: 120));
  final decoded = jsonDecode(utf8.decode(response.bodyBytes));
  if (decoded is! Map) throw StateError('雲端回應格式不對（${response.statusCode}）');
  return Map<String, dynamic>.from(decoded);
}

class ShopeeInventoryApp extends StatelessWidget {
  const ShopeeInventoryApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: '蝦皮商品盤點',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: brand, brightness: Brightness.light),
          scaffoldBackgroundColor: const Color(0xFFF5F7F6),
          appBarTheme: const AppBarTheme(backgroundColor: Colors.white, foregroundColor: ink, elevation: 0),
          useMaterial3: true,
        ),
        home: const InventoryHome(),
      );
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
    this.note = '',
    this.buyUrl = '',
    this.buyPrice = 0,
    this.buyPriceStatus = '未比價',
    this.buyPriceCheckedAt = 0,
    this.photos = const [],
    this.priceHistory = const [],
    this.lastCountedQty = -1,
    this.lastCountedAt = 0,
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
  String note;
  String buyUrl;
  double buyPrice;
  String buyPriceStatus;
  int buyPriceCheckedAt;
  List<String> photos;

  /// 價格變更歷史：新的一筆在最前面，最多 50 筆
  List<Map<String, dynamic>> priceHistory;
  int lastCountedQty;
  int lastCountedAt;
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
        note: '${map['note'] ?? ''}',
        buyUrl: '${map['buyUrl'] ?? ''}',
        buyPrice: _double(map['buyPrice']),
        buyPriceStatus: '${map['buyPriceStatus'] ?? '未比價'}',
        buyPriceCheckedAt: _int(map['buyPriceCheckedAt']),
        photos: _stringList(map['photos']),
        priceHistory: _historyList(map['priceHistory']),
        lastCountedQty: map['lastCountedQty'] == null ? -1 : _int(map['lastCountedQty']),
        lastCountedAt: _int(map['lastCountedAt']),
        id: '${map['id'] ?? ''}',
      );

  /// 雲端手機介面的 24 欄（跟盤點台後端一致）：
  /// [0]編號 [1]品名 [2]型號 [3]關鍵詞 [4]廠牌 [5]庫存區 [6]庫位 [7]系統庫存
  /// [8]成本 [9]售價 [10]最低售價 [11]蝦皮 [12]露天 [13]狀態 [14]條碼 [15]備註
  /// [16]購買網址 [17]通路價 [18]比價狀態 [19]比價時間 [20]照片 [21]價格紀錄
  /// [22]上次盤點數量 [23]上次盤點時間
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
        note: _cell(row, 15),
        buyUrl: _cell(row, 16),
        buyPrice: _double(_cell(row, 17)),
        buyPriceStatus: _cell(row, 18).isEmpty ? '未比價' : _cell(row, 18),
        buyPriceCheckedAt: _int(_cell(row, 19)),
        photos: _splitCell(_cell(row, 20)),
        priceHistory: _historyList(_cell(row, 21)),
        lastCountedQty: _cell(row, 22).isEmpty ? -1 : _int(_cell(row, 22)),
        lastCountedAt: _int(_cell(row, 23)),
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
        'note': note,
        'buyUrl': buyUrl,
        'buyPrice': buyPrice,
        'buyPriceStatus': buyPriceStatus,
        'buyPriceCheckedAt': buyPriceCheckedAt,
        'photos': photos,
        'priceHistory': priceHistory,
        'lastCountedQty': lastCountedQty,
        'lastCountedAt': lastCountedAt,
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
      ];

  String get priceText => price == 0 ? '未填' : price.toStringAsFixed(price % 1 == 0 ? 0 : 2);
}

StockItem? findProduct(List<StockItem> items, String input) {
  final key = input.trim().toLowerCase();
  if (key.isEmpty) return null;
  for (final item in items) {
    if (item.code.toLowerCase() == key || item.barcodes.any((barcode) => barcode.toLowerCase() == key)) return item;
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

/// 本次盤點跟下載當時比，哪一筆商品變了什麼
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
      final beforeBarcode = base.barcodes.join('、');
      final afterBarcode = item.barcodes.join('、');
      text('條碼', beforeBarcode.isEmpty ? '（沒有）' : beforeBarcode, afterBarcode.isEmpty ? '（沒有）' : afterBarcode);
      text('備註', base.note, item.note);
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

/// 編號結尾的 -2、-3 是規格序號；沒有後綴回 0。
int specSuffixOf(String code) {
  final match = RegExp(r'^(.+)-(\d+)$').firstMatch(code.trim());
  if (match == null) return 0;
  final suffix = int.tryParse(match.group(2)!) ?? 0;
  return suffix >= 1 ? suffix : 0;
}

/// 原編號：TAOHAD2859-2 回 TAOHAD2859。
String baseCodeOf(String code) {
  final match = RegExp(r'^(.+)-(\d+)$').firstMatch(code.trim());
  return match == null ? code.trim() : match.group(1)!;
}

/// 比對規格文字用：去掉空白、標點、大小寫差異。
String specKeyOf(String text) => text
    .toLowerCase()
    .replaceAll(RegExp(r'''[\s\-_/\\|,，、;；:：()（）\[\]【】{}<>《》"'“”‘’+*×~!?！？.。]'''), '');

/// 規格標示：型號；沒填型號時，後綴那筆寫「未填型號」。
String specLabelOf(StockItem item) {
  final model = item.model.trim();
  if (model.isNotEmpty) return model;
  if (specSuffixOf(item.code) > 0) return '未填型號';
  final name = item.name.trim();
  return name.isEmpty ? '未填型號' : name;
}

/// 同一個編號的規格收成一個品項。
class SpecGroup {
  SpecGroup(this.code, this.items);

  final String code;
  final List<StockItem> items;

  StockItem get bare => items.firstWhere(
        (item) => item.code.trim() == code,
        orElse: () => items.first,
      );

  int get totalQty => items.fold(0, (sum, item) => sum + item.systemQty);

  String get name {
    for (final item in items) {
      final name = item.name.trim();
      if (name.isEmpty) continue;
      if (name == item.model.trim() || name == item.code.trim()) continue;
      return name;
    }
    final fallback = bare.name.trim();
    return fallback.isEmpty ? code : fallback;
  }

  /// 每一列的規格文字；型號完全一樣的重複列標「同規格第 N 筆」。
  List<String> get labels {
    final seen = <String, int>{};
    return items.map((item) {
      final label = specLabelOf(item);
      final key = specKeyOf(label).isEmpty ? item.code : specKeyOf(label);
      final occurrence = (seen[key] ?? 0) + 1;
      seen[key] = occurrence;
      return occurrence > 1 ? '$label（同規格第 $occurrence 筆）' : label;
    }).toList();
  }
}

/// 只有「原編號那一筆真的存在」時，-2、-3 才當成它的規格；
/// NEW-20261202-01 這種沒有原編號的，各自是獨立商品。
List<SpecGroup> groupSpecs(List<StockItem> list) {
  final codes = list.map((item) => item.code.trim()).toSet();
  final buckets = <String, List<StockItem>>{};
  final order = <String>[];
  for (final item in list) {
    final code = item.code.trim();
    final base = baseCodeOf(code);
    final key = specSuffixOf(code) > 0 && codes.contains(base) ? base : (code.isEmpty ? item.id : code);
    final bucket = buckets.putIfAbsent(key, () {
      order.add(key);
      return <StockItem>[];
    });
    bucket.add(item);
  }
  return order.map((key) {
    final grouped = buckets[key]!
      ..sort((left, right) => specSuffixOf(left.code).compareTo(specSuffixOf(right.code)));
    return SpecGroup(key, grouped);
  }).toList();
}

class InventoryHome extends StatefulWidget {
  const InventoryHome({super.key});

  @override
  State<InventoryHome> createState() => _InventoryHomeState();
}

class _InventoryHomeState extends State<InventoryHome> {
  final TextEditingController _searchController = TextEditingController();
  List<StockItem> items = [];

  /// 下載當時的資料，用來算「本次盤點」改了哪些東西
  List<StockItem> baseline = [];
  String query = '';
  String notice = '請先下載最新商品資料；下載完就能掃碼、查商品、現場建檔。';
  String sourceName = '尚未下載';
  int? loadedAt;
  bool busy = false;
  bool ready = false;
  int _currentTab = 0;
  static const MethodChannel shotChannel = MethodChannel('cubelv/shots');
  bool shotEnabled = false;
  String shotStatus = '';

  @override
  void initState() {
    super.initState();
    _loadLocal();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadLocal() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('stock_items');
    final decoded = raw == null
        ? <StockItem>[]
        : (jsonDecode(raw) as List)
            .map((row) => StockItem.fromMap(Map<String, dynamic>.from(row)))
            .where((item) => item.code.isNotEmpty)
            .toList();
    final baselineRaw = prefs.getString('stock_baseline');
    final baselineDecoded = baselineRaw == null
        ? <StockItem>[]
        : (jsonDecode(baselineRaw) as List)
            .map((row) => StockItem.fromMap(Map<String, dynamic>.from(row)))
            .where((item) => item.code.isNotEmpty)
            .toList();
    final shotsOn = prefs.getBool('shot_enabled') ?? false;
    if (shotsOn) {
      try {
        await shotChannel.invokeMethod<String>('start', {
          'url': shotGasUrl,
          'secret': shotGasSecret,
          'operator': prefs.getString('shot_operator') ?? '',
        });
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      items = decoded;
      baseline = baselineDecoded;
      sourceName = prefs.getString('master_source') ?? (decoded.isEmpty ? '尚未下載' : 'CubeLV');
      loadedAt = prefs.getInt('master_loaded_at');
      ready = decoded.isNotEmpty;
      shotEnabled = shotsOn;
      notice = ready ? '已載入手機保存的 ${decoded.length.toLocaleString()} 筆商品；可離線查詢。' : '請先下載最新資料，下載完成後即可使用掃碼與建檔功能。';
    });
  }

  Future<void> _saveLocal() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('stock_items', jsonEncode(items.map((item) => item.toJson()).toList()));
  }

  Future<void> _download() async {
    if (ready) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('重新下載商品資料'),
          content: const Text('下載完成會取代手機上的商品資料。還沒上傳的修改會不見，確定要繼續嗎？'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('繼續下載')),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    setState(() {
      busy = true;
      notice = '正在從 CubeLV 下載商品資料…';
    });
    try {
      final result = await callMobile({'action': 'export'});
      if (result['ok'] != true) throw StateError('${result['error'] ?? '下載失敗'}');
      final rows = (result['rows'] as List?) ?? <dynamic>[];
      final downloaded = rows
          .map((row) => StockItem.fromRow((row as List).cast<Object?>()))
          .where((item) => item.code.isNotEmpty)
          .toList();
      if (downloaded.isEmpty) throw StateError('雲端沒有商品資料');
      final now = DateTime.now().millisecondsSinceEpoch;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('stock_items', jsonEncode(downloaded.map((item) => item.toJson()).toList()));
      await prefs.setString('stock_baseline', jsonEncode(downloaded.map((item) => item.toJson()).toList()));
      await prefs.setString('master_source', 'CubeLV');
      await prefs.setInt('master_loaded_at', now);
      if (!mounted) return;
      setState(() {
        items = downloaded;
        // 基準要另外拷一份，否則改本機資料會連基準一起改，比對永遠顯示沒變
        baseline = downloaded.map((item) => StockItem.fromMap(Map<String, dynamic>.from(item.toJson()))).toList();
        sourceName = 'CubeLV';
        loadedAt = now;
        ready = true;
        notice = '已下載 ${downloaded.length.toLocaleString()} 筆商品；可以開始掃碼。';
      });
    } catch (error) {
      if (mounted) setState(() => notice = '下載失敗，手機原有資料未更動：$error');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// 上傳前先在手機上看「本次盤點差異」，確認要套用的才寫回
  Future<void> _openPriceAudit() async {
    if (items.isEmpty) return;
    final diffs = computeItemDiffs(items, baseline);
    if (diffs.isEmpty) {
      setState(() => notice = '本次還沒有任何修改。掃到商品改完資料，再回來比對。');
      return;
    }
    final selectedCodes = await Navigator.push<Set<String>>(
      context,
      MaterialPageRoute(builder: (_) => PriceAuditPage(diffs: diffs)),
    );
    if (selectedCodes == null) return;
    if (selectedCodes.isEmpty) {
      if (mounted) setState(() => notice = '已取消，這次沒有上傳任何修改。');
      return;
    }
    await _uploadSelected(selectedCodes);
  }

  Future<void> _uploadSelected(Set<String> selectedCodes) async {
    setState(() {
      busy = true;
      notice = '正在上傳 ${selectedCodes.length} 筆修改，跟 CubeLV 比對…';
    });
    try {
      final baselineByCode = <String, StockItem>{for (final one in baseline) one.code.trim().toUpperCase(): one};
      final rows = items.map((item) {
        final key = item.code.trim().toUpperCase();
        final base = baselineByCode[key];
        if (base == null || selectedCodes.contains(item.code)) return item.toRow();
        return base.toRow();
      }).toList();
      final diff = await callMobile({'action': 'diff', 'rows': rows});
      if (diff['ok'] != true) throw StateError('${diff['error'] ?? '比對失敗'}');
      final changeCount = _int(diff['changeCount']);
      final missing = _int(diff['missing']);
      if (changeCount == 0 && missing == 0) {
        if (mounted) setState(() => notice = 'CubeLV 的資料跟手機一樣，沒有需要寫回的修改。');
        return;
      }
      final applied = await callMobile({'action': 'apply', 'rows': rows, 'createMissing': true});
      if (applied['ok'] != true) throw StateError('${applied['error'] ?? '寫回失敗'}');
      final nextBaseline = <String, StockItem>{};
      for (final item in items) {
        final key = item.code.trim().toUpperCase();
        final base = baselineByCode[key];
        final keep = base == null || selectedCodes.contains(item.code) ? item : base;
        nextBaseline[key] = StockItem.fromMap(Map<String, dynamic>.from(keep.toJson()));
      }
      baseline = nextBaseline.values.toList();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('stock_baseline', jsonEncode(baseline.map((one) => one.toJson()).toList()));
      if (mounted) {
        setState(() => notice = '已寫回 CubeLV：更新 ${applied['updated'] ?? 0} 筆、新增 ${applied['created'] ?? 0} 筆。');
      }
    } catch (error) {
      if (mounted) setState(() => notice = '上傳未完成，手機資料保留：$error');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _upsertLocal(StockItem item) {
    final index = items.indexWhere((entry) => entry.id.isNotEmpty ? entry.id == item.id : entry.code == item.code);
    setState(() {
      if (index >= 0) {
        items[index] = item;
      } else {
        items.insert(0, item);
      }
    });
    _saveLocal();
  }

  List<StockItem> get filteredItems {
    final search = query.trim().toLowerCase();
    final filtered = items.where((item) {
      if (search.isEmpty) return true;
      return [item.name, item.code, item.model, item.keywords, item.brandName, item.location, ...item.barcodes]
          .join(' ')
          .toLowerCase()
          .contains(search);
    }).toList();
    filtered.sort((left, right) => left.location.compareTo(right.location));
    return filtered;
  }

  /// 同一個編號的多個規格收成同一個品項；點哪個規格就開哪一筆。
  List<SpecGroup> get filteredGroups {
    final groups = groupSpecs(filteredItems);
    groups.sort((left, right) {
      final byLocation = left.items.first.location.compareTo(right.items.first.location);
      if (byLocation != 0) return byLocation;
      return left.code.compareTo(right.code);
    });
    return groups;
  }

  Future<void> _scanBarcode() async {
    final code = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => const BarcodeScanPage()));
    if (code != null && mounted) await _handleCode(code);
  }

  Future<void> _manualLookup() async {
    final controller = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('輸入條碼或商品編號'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: '掃描條碼或輸入商品編號'),
          onSubmitted: (text) => Navigator.pop(dialogContext, text.trim()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()), child: const Text('查詢')),
        ],
      ),
    );
    controller.dispose();
    if (value != null && value.trim().isNotEmpty && mounted) await _handleCode(value);
  }

  Future<void> _handleCode(String code) async {
    final item = findProduct(items, code);
    if (item != null) {
      setState(() => notice = '找到商品「${item.name}」。');
      await _showDetails(item);
      return;
    }
    final action = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('查無這組條碼'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('掃到的條碼'),
          const SizedBox(height: 4),
          SelectableText(code, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, fontFamily: 'monospace')),
          const SizedBox(height: 14),
          const Text('這個商品之前建過檔嗎？'),
          const SizedBox(height: 6),
          const Text('已經有這個商品、只是條碼沒綁到系統，選「已建檔」；真的沒建過，選「未建檔」現場拍照建檔。',
              style: TextStyle(fontSize: 12, color: Colors.black54)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('關掉')),
          OutlinedButton(onPressed: () => Navigator.pop(dialogContext, 'existing'), child: const Text('已建檔')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, 'new'), child: const Text('未建檔')),
        ],
      ),
    );
    if (!mounted) return;
    if (action == 'existing') {
      await _bindExisting(code);
    } else if (action == 'new') {
      await _createNew(code);
    }
  }

  Future<void> _bindExisting(String barcode) async {
    final controller = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('輸入商品編號'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('把條碼 $barcode 綁到哪一個商品？', style: const TextStyle(fontSize: 13)),
          const SizedBox(height: 10),
          TextField(
            controller: controller,
            autofocus: true,
            decoration: const InputDecoration(hintText: '例如 AMAHAD0631', border: OutlineInputBorder()),
            onSubmitted: (text) => Navigator.pop(dialogContext, text.trim()),
          ),
          const SizedBox(height: 6),
          const Text('也可以先到「商品」頁搜尋品名，記下編號再回來。', style: TextStyle(fontSize: 12, color: Colors.black54)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()), child: const Text('綁定')),
        ],
      ),
    );
    controller.dispose();
    if (code == null || code.isEmpty || !mounted) return;
    setState(() {
      busy = true;
      notice = '正在把條碼綁到 $code…';
    });
    try {
      final result = await callMobile({'action': 'bindBarcode', 'code': code, 'barcode': barcode});
      if (result['ok'] != true) throw StateError('${result['error'] ?? '綁定失敗'}');
      final map = result['item'];
      if (map is Map) {
        final updated = StockItem.fromMap(Map<String, dynamic>.from(map));
        _upsertLocal(updated);
        if (mounted) setState(() => notice = '已把 $barcode 綁到「${updated.name}」。');
      } else if (mounted) {
        setState(() => notice = '條碼已綁定。');
      }
    } catch (error) {
      if (mounted) setState(() => notice = '綁定失敗：$error');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _createNew(String barcode) async {
    final created = await Navigator.push<StockItem>(
      context,
      MaterialPageRoute(builder: (_) => NewItemPage(barcode: barcode, items: items)),
    );
    if (created == null || !mounted) return;
    _upsertLocal(created);
    setState(() => notice = '已建檔「${created.name}」（${created.code}），售價 ${created.priceText} 等於採購價。');
    await _showDetails(created);
  }

  Future<void> _showDetails(StockItem item) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => ItemDetails(item: item),
    );
    if (action == 'edit' && mounted) await _editItem(item);
  }

  Future<void> _editItem(StockItem item) async {
    final updated = await showModalBottomSheet<StockItem>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => ItemEditor(item: item),
    );
    if (updated == null) return;
    _upsertLocal(updated);
    if (mounted) setState(() => notice = '已將「${updated.name}」的修改保存在這支手機；按右上角上傳才會寫回 CubeLV。');
  }

  String get _loadedText {
    final time = loadedAt == null ? '時間不明' : DateTime.fromMillisecondsSinceEpoch(loadedAt!).toLocal().toString().substring(0, 16);
    return '$sourceName · ${items.length.toLocaleString()} 筆 · $time';
  }

  Future<void> _shotSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final operatorController = TextEditingController(text: prefs.getString('shot_operator') ?? '');
    var enabled = prefs.getBool('shot_enabled') ?? false;
    var status = shotStatus;
    try {
      final value = await shotChannel.invokeMethod<String>('status');
      if (value != null && value.isNotEmpty) status = value;
    } catch (_) {}
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheet) => Padding(
          padding: EdgeInsets.fromLTRB(18, 20, 18, MediaQuery.of(sheetContext).viewInsets.bottom + 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('價格截圖自動上傳', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            const Text('打開後，在蝦皮、淘寶截圖就會自動傳回盤點台的「價格截圖」區，掛在剛點開的那筆商品並讀價。App 可以放到背景，但不要關掉。'),
            const SizedBox(height: 14),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('自動上傳截圖'),
              subtitle: Text(status.isEmpty ? '尚未啟動' : status),
              value: enabled,
              onChanged: (value) async {
                final preferences = await SharedPreferences.getInstance();
                if (value) {
                  final result = await shotChannel.invokeMethod<String>('start', {
                    'url': shotGasUrl,
                    'secret': shotGasSecret,
                    'operator': operatorController.text.trim(),
                  });
                  await preferences.setBool('shot_enabled', true);
                  await preferences.setString('shot_operator', operatorController.text.trim());
                  setSheet(() {
                    enabled = true;
                    status = result == 'permission' ? '請允許讀取照片，允許後會自動啟動' : '已啟動，等新截圖';
                  });
                  if (mounted) setState(() => shotEnabled = true);
                } else {
                  await shotChannel.invokeMethod<String>('stop');
                  await preferences.setBool('shot_enabled', false);
                  setSheet(() {
                    enabled = false;
                    status = '已停止';
                  });
                  if (mounted) setState(() => shotEnabled = false);
                }
              },
            ),
            const SizedBox(height: 6),
            TextField(
              controller: operatorController,
              decoration: const InputDecoration(labelText: '操作人員（盤點紀錄會顯示）', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 10),
            const Text('提示：只會上傳檔名含 Screenshot 或截圖的相簿新照片，不會傳其他照片。', style: TextStyle(fontSize: 12, color: Colors.black54)),
          ]),
        ),
      ),
    );
    operatorController.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!ready) return _setupPage();
    return Scaffold(
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('蝦皮商品盤點', style: TextStyle(fontWeight: FontWeight.w700)),
          Text(_loadedText, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: Colors.black54)),
        ]),
        actions: [
          IconButton(
            key: const ValueKey('shot-settings-button'),
            onPressed: _shotSettings,
            icon: Icon(shotEnabled ? Icons.photo_camera_back : Icons.photo_camera_back_outlined),
            tooltip: '價格截圖自動上傳',
          ),
          IconButton(
            key: const ValueKey('upload-button'),
            onPressed: busy ? null : _openPriceAudit,
            icon: const Icon(Icons.fact_check_outlined),
            tooltip: '比對本次盤點差異',
          ),
          IconButton(
            key: const ValueKey('download-button'),
            onPressed: busy ? null : _download,
            icon: const Icon(Icons.download_for_offline_outlined),
            tooltip: '下載最新資料',
          ),
        ],
      ),
      body: SafeArea(child: IndexedStack(index: _currentTab, children: [_scanPage(), _productsPage()])),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _currentTab,
        onDestinationSelected: (index) => setState(() => _currentTab = index),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.qr_code_scanner), label: '掃碼'),
          NavigationDestination(icon: Icon(Icons.inventory_2_outlined), label: '商品'),
        ],
      ),
    );
  }

  Widget _setupPage() => Scaffold(
        appBar: AppBar(title: const Text('蝦皮商品盤點')),
        body: SafeArea(
          child: ListView(padding: const EdgeInsets.all(18), children: [
            const SizedBox(height: 24),
            const Icon(Icons.inventory_2_outlined, size: 56, color: brand),
            const SizedBox(height: 14),
            const Text('進貨價錢盤點', textAlign: TextAlign.center, style: TextStyle(fontSize: 23, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            const Text('先從 CubeLV 下載商品資料，之後掃到商品看採購價、當場改；改完先在手機比對本次差異，確認了才上傳。', textAlign: TextAlign.center),
            const SizedBox(height: 20),
            _noticeCard(),
            const SizedBox(height: 14),
            SizedBox(
              height: 54,
              child: FilledButton.icon(
                onPressed: busy ? null : _download,
                icon: const Icon(Icons.download),
                label: Text(busy ? '下載中…' : '下載最新資料'),
              ),
            ),
            if (busy) const Padding(padding: EdgeInsets.all(18), child: Center(child: CircularProgressIndicator())),
          ]),
        ),
      );

  Widget _scanPage() => ListView(padding: const EdgeInsets.all(16), children: [
        _noticeCard(),
        const SizedBox(height: 12),
        Card(child: Padding(padding: const EdgeInsets.all(18), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Icon(Icons.qr_code_scanner, size: 54, color: brand),
          const SizedBox(height: 10),
          const Text('進貨價錢盤點', textAlign: TextAlign.center, style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          Text('掃到商品看採購價，有變動當場改；本次改幾筆，按右上角比對就看得到。\n手機上有 ${items.length.toLocaleString()} 筆商品', textAlign: TextAlign.center, style: const TextStyle(color: Colors.black54, fontSize: 13)),
          const SizedBox(height: 16),
          SizedBox(height: 54, child: FilledButton.icon(onPressed: _scanBarcode, icon: const Icon(Icons.camera_alt_outlined), label: const Text('開啟相機掃碼'))),
          const SizedBox(height: 8),
          OutlinedButton.icon(key: const ValueKey('manual-lookup-button'), onPressed: _manualLookup, icon: const Icon(Icons.keyboard), label: const Text('手動輸入條碼或商品編號')),
        ]))),
        const SizedBox(height: 10),
        Card(
          child: ListTile(
            leading: const Icon(Icons.add_a_photo_outlined),
            title: const Text('掃到查無的條碼'),
            subtitle: const Text('會先問你「已建檔／未建檔」；未建檔就現場拍照、填品名和採購價，直接建一筆。'),
          ),
        ),
      ]);

  Widget _productsPage() => Column(children: [
        Padding(padding: const EdgeInsets.fromLTRB(14, 12, 14, 8), child: TextField(
          key: const ValueKey('product-search-field'),
          controller: _searchController,
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search),
            hintText: '搜尋品名、編號、條碼、型號、庫位',
            border: const OutlineInputBorder(),
            suffixIcon: query.isEmpty ? null : IconButton(onPressed: () { _searchController.clear(); setState(() => query = ''); }, icon: const Icon(Icons.close)),
          ),
          onChanged: (value) => setState(() => query = value),
        )),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4), child: Align(alignment: Alignment.centerLeft, child: Text('商品 ${filteredItems.length.toLocaleString()} 筆 · ${filteredGroups.length.toLocaleString()} 個品項', style: const TextStyle(color: Colors.black54)))),
        Expanded(child: Builder(builder: (context) {
          final groups = filteredGroups;
          return ListView.builder(
            itemCount: groups.length,
            itemBuilder: (context, index) {
              final group = groups[index];
              if (group.items.length > 1) return _specGroupCard(group);
              final item = group.items.first;
              return Card(margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4), child: ListTile(
                leading: item.photos.isEmpty
                    ? null
                    : ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.network(item.photos.first, width: 46, height: 46, fit: BoxFit.cover,
                            errorBuilder: (context, error, stack) => const Icon(Icons.image_not_supported_outlined)),
                      ),
                title: Text(item.name.isEmpty ? '(未填品名)' : item.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: Text('${item.code} · ${item.location.isEmpty ? '未填庫位' : item.location}${item.barcodes.isEmpty ? ' · 無條碼' : ' · 有條碼'}'),
                trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                  const Text('庫存', style: TextStyle(fontSize: 11, color: Colors.black54)),
                  Text('${item.systemQty}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                ]),
                onTap: () => _showDetails(item),
              ));
            },
          );
        })),
      ]);

  /// 同編號多規格：一個品項一張卡，規格一列一列排在下面，點哪個規格就開哪一筆。
  Widget _specGroupCard(SpecGroup group) {
    final labels = group.labels;
    final location = group.items.map((item) => item.location).firstWhere((value) => value.isNotEmpty, orElse: () => '');
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
          title: Text(group.name, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: Text('${group.code} · ${group.items.length} 個規格${location.isEmpty ? '' : ' · $location'}'),
          trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
            const Text('庫存合計', style: TextStyle(fontSize: 11, color: Colors.black54)),
            Text('${group.totalQty}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          ]),
          onTap: () => _showDetails(group.bare),
        ),
        const Divider(height: 1),
        for (var index = 0; index < group.items.length; index++)
          ListTile(
            dense: true,
            title: Text('規格：${labels[index]}', maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text('${group.items[index].code}${group.items[index].location.isEmpty ? '' : ' · ${group.items[index].location}'}'),
            trailing: Text('${group.items[index].systemQty}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
            onTap: () => _showDetails(group.items[index]),
          ),
      ]),
    );
  }

  Widget _noticeCard() => Card(
        color: const Color(0xFFE9F1EF),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.info_outline, size: 18, color: brand),
            const SizedBox(width: 8),
            Expanded(child: Text(notice)),
            if (busy) const Padding(padding: EdgeInsets.only(left: 8), child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))),
          ]),
        ),
      );
}

/// 上傳前先看「本次盤點差異」：清單一次掃過所有變更，單品一筆一筆對照。
class PriceAuditPage extends StatefulWidget {
  const PriceAuditPage({super.key, required this.diffs});
  final List<ItemDiff> diffs;

  @override
  State<PriceAuditPage> createState() => _PriceAuditPageState();
}

class _PriceAuditPageState extends State<PriceAuditPage> {
  String mode = 'list';
  late final Set<String> selected;

  @override
  void initState() {
    super.initState();
    selected = widget.diffs.map((entry) => entry.code).toSet();
  }

  int get newCount => widget.diffs.where((entry) => entry.isNew).length;

  void toggle(String code) {
    setState(() {
      if (selected.contains(code)) {
        selected.remove(code);
      } else {
        selected.add(code);
      }
    });
  }

  Color deltaColor(FieldDiff field) {
    if (!field.isPrice) return Colors.black87;
    final before = double.tryParse(field.from.replaceAll(',', ''));
    final after = double.tryParse(field.to.replaceAll(',', ''));
    if (before == null || after == null || before == after) return Colors.black87;
    return after > before ? const Color(0xFFC62828) : const Color(0xFF2E7D32);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('本次盤點差異'),
          actions: [
            TextButton(
              onPressed: () => setState(() {
                if (selected.length == widget.diffs.length) {
                  selected.clear();
                } else {
                  selected
                    ..clear()
                    ..addAll(widget.diffs.map((entry) => entry.code));
                }
              }),
              child: Text(selected.length == widget.diffs.length ? '全部取消' : '全部選取'),
            ),
          ],
        ),
        body: SafeArea(
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
              child: Row(children: [
                Expanded(
                  child: Text(
                    '${widget.diffs.length} 筆有變更${newCount > 0 ? '（其中 $newCount 筆是新商品）' : ''} · 已選 ${selected.length} 筆',
                    style: const TextStyle(fontSize: 13, color: Colors.black54),
                  ),
                ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'list', label: Text('清單'), icon: Icon(Icons.list_alt)),
                  ButtonSegment(value: 'single', label: Text('單品'), icon: Icon(Icons.view_carousel_outlined)),
                ],
                selected: {mode},
                onSelectionChanged: (value) => setState(() => mode = value.first),
              ),
            ),
            const SizedBox(height: 6),
            Expanded(child: mode == 'list' ? _listView() : _singleView()),
            Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
              decoration: const BoxDecoration(color: Colors.white, border: Border(top: BorderSide(color: Color(0xFFE2E8E6)))),
              child: SizedBox(
                height: 52,
                child: FilledButton.icon(
                  onPressed: selected.isEmpty ? null : () => Navigator.pop(context, Set<String>.from(selected)),
                  icon: const Icon(Icons.cloud_upload_outlined),
                  label: Text('確認並上傳 ${selected.length} 筆'),
                ),
              ),
            ),
          ]),
        ),
      );

  Widget _listView() => ListView.builder(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
        itemCount: widget.diffs.length,
        itemBuilder: (context, index) {
          final diff = widget.diffs[index];
          final checked = selected.contains(diff.code);
          return Card(
            margin: const EdgeInsets.symmetric(vertical: 4),
            child: InkWell(
              onTap: () => toggle(diff.code),
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(4, 6, 12, 8),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Checkbox(value: checked, onChanged: (value) => toggle(diff.code)),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Expanded(
                          child: Text(
                            diff.item.name.isEmpty ? '（沒有品名）' : diff.item.name,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                        if (diff.isNew)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(color: const Color(0xFFE9F1EF), borderRadius: BorderRadius.circular(10)),
                            child: const Text('新建', style: TextStyle(fontSize: 11, color: brand)),
                          ),
                      ]),
                      Text('${diff.item.code} · ${diff.item.location.isEmpty ? '未填庫位' : diff.item.location}',
                          style: const TextStyle(fontSize: 12, color: Colors.black54)),
                      const SizedBox(height: 4),
                      ...diff.fields.map((field) => Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: RichText(
                              text: TextSpan(
                                style: const TextStyle(fontSize: 13, color: Colors.black87),
                                children: [
                                  TextSpan(text: '${field.label}　', style: const TextStyle(color: Colors.black54)),
                                  TextSpan(text: field.from),
                                  const TextSpan(text: '  →  '),
                                  TextSpan(text: field.to, style: TextStyle(fontWeight: FontWeight.w600, color: deltaColor(field))),
                                ],
                              ),
                            ),
                          )),
                    ]),
                  ),
                ]),
              ),
            ),
          );
        },
      );

  Widget _singleView() => ListView.builder(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
        itemCount: widget.diffs.length,
        itemBuilder: (context, index) {
          final diff = widget.diffs[index];
          final checked = selected.contains(diff.code);
          final item = diff.item;
          return Card(
            margin: const EdgeInsets.symmetric(vertical: 6),
            child: InkWell(
              onTap: () => toggle(diff.code),
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Checkbox(value: checked, onChanged: (value) => toggle(diff.code)),
                    if (item.photos.isNotEmpty)
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.network(item.photos.first, width: 48, height: 48, fit: BoxFit.cover,
                            errorBuilder: (context, error, stack) => const SizedBox(width: 48, height: 48, child: Icon(Icons.broken_image_outlined))),
                      ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(item.name.isEmpty ? '（沒有品名）' : item.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                        Text('${item.code}${diff.isNew ? ' · 新建' : ''}', style: const TextStyle(fontSize: 12, color: Colors.black54)),
                      ]),
                    ),
                  ]),
                  const SizedBox(height: 8),
                  if (diff.isNew)
                    const Text('新商品，會直接用上面的資料建檔上傳。', style: TextStyle(fontSize: 12, color: Colors.black54))
                  else ...[
                    Row(children: const [
                      SizedBox(width: 70, child: Text('欄位', style: TextStyle(fontSize: 11, color: Colors.black54))),
                      Expanded(flex: 4, child: Text('目前（下載當時）', style: TextStyle(fontSize: 11, color: Colors.black54))),
                      Expanded(flex: 4, child: Text('本次盤點', style: TextStyle(fontSize: 11, color: Colors.black54))),
                    ]),
                    const Divider(height: 8),
                    ...diff.fields.map((field) => Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            SizedBox(width: 70, child: Text(field.label, style: const TextStyle(fontSize: 13, color: Colors.black54))),
                            Expanded(flex: 4, child: Text(field.from, style: const TextStyle(fontSize: 13, color: Colors.black45))),
                            Expanded(
                              flex: 4,
                              child: Row(children: [
                                const Text('→ ', style: TextStyle(fontSize: 13, color: Colors.black38)),
                                Expanded(
                                  child: Text(field.to, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: deltaColor(field))),
                                ),
                              ]),
                            ),
                          ]),
                        )),
                  ],
                ]),
              ),
            ),
          );
        },
      );
}

class ItemDetails extends StatelessWidget {
  const ItemDetails({super.key, required this.item});
  final StockItem item;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 24),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(item.name.isEmpty ? '（沒有品名）' : item.name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            if (item.photos.isNotEmpty) ...[
              const SizedBox(height: 10),
              SizedBox(
                height: 110,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: item.photos.length,
                  separatorBuilder: (context, index) => const SizedBox(width: 8),
                  itemBuilder: (context, index) => GestureDetector(
                    onTap: () => showDialog<void>(
                      context: context,
                      builder: (dialogContext) => Dialog(
                        child: InteractiveViewer(child: Image.network(item.photos[index], errorBuilder: (context, error, stack) => const Padding(padding: EdgeInsets.all(24), child: Icon(Icons.broken_image_outlined)))),
                      ),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.network(item.photos[index], width: 110, height: 110, fit: BoxFit.cover,
                          errorBuilder: (context, error, stack) => const SizedBox(width: 110, height: 110, child: Icon(Icons.broken_image_outlined))),
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            _detail('商品編號', item.code),
            _detail('型號', item.model),
            _detail('庫位', item.location),
            _detail('系統庫存', '${item.systemQty}'),
            _detail('條碼', item.barcodes.isEmpty ? '尚未綁定' : item.barcodes.join('、')),
            _detail('採購價', item.cost == 0 ? '未填' : item.cost.toStringAsFixed(item.cost % 1 == 0 ? 0 : 2)),
            _detail('售價', item.priceText),
            if (item.priceHistory.isNotEmpty)
              _detail('最近改價', () {
                final last = item.priceHistory.first;
                final at = DateTime.fromMillisecondsSinceEpoch(_int(last['at'])).toLocal().toString().substring(0, 16);
                return '$at　採購價 ${fmtMoney(_double(last['oldCost']))} → ${fmtMoney(_double(last['newCost']))}、'
                    '售價 ${fmtMoney(_double(last['oldPrice']))} → ${fmtMoney(_double(last['newPrice']))}';
              }()),
            _detail('狀態', item.status),
            if (item.note.isNotEmpty) _detail('備註', item.note),
            const SizedBox(height: 12),
            FilledButton.icon(onPressed: () => Navigator.pop(context, 'edit'), icon: const Icon(Icons.edit_outlined), label: const Text('查看／修改商品')),
          ]),
        ),
      );

  Widget _detail(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 82, child: Text(label, style: const TextStyle(color: Colors.black54))),
          Expanded(child: Text(value.isEmpty ? '未填' : value)),
        ]),
      );
}

/// 現場建檔：條碼已帶入，只要拍張照、填品名和採購價；售價自動等於採購價。
class NewItemPage extends StatefulWidget {
  const NewItemPage({super.key, required this.barcode, required this.items});
  final String barcode;
  final List<StockItem> items;

  @override
  State<NewItemPage> createState() => _NewItemPageState();
}

class _NewItemPageState extends State<NewItemPage> {
  final TextEditingController _name = TextEditingController();
  final TextEditingController _cost = TextEditingController();
  final TextEditingController _location = TextEditingController();
  final TextEditingController _model = TextEditingController();
  final TextEditingController _note = TextEditingController();
  final ImagePicker _picker = ImagePicker();
  final List<XFile> _photos = [];
  bool _saving = false;
  String _status = '';

  @override
  void dispose() {
    _name.dispose();
    _cost.dispose();
    _location.dispose();
    _model.dispose();
    _note.dispose();
    super.dispose();
  }

  String get _nextCode {
    final now = DateTime.now();
    final prefix = 'NEW-${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}-';
    final used = widget.items.map((item) => item.code.trim().toUpperCase()).toSet();
    var seq = 1;
    while (used.contains('$prefix${seq.toString().padLeft(2, '0')}'.toUpperCase())) {
      seq += 1;
    }
    return '$prefix${seq.toString().padLeft(2, '0')}';
  }

  Future<void> _takePhoto() async {
    try {
      final shot = await _picker.pickImage(source: ImageSource.camera, imageQuality: 70, maxWidth: 1600);
      if (shot != null && mounted) setState(() => _photos.add(shot));
    } catch (error) {
      if (mounted) setState(() => _status = '相機打不開：$error');
    }
  }

  Future<String?> _uploadPhoto(XFile photo) async {
    final bytes = await photo.readAsBytes();
    final prepare = await callMobile({
      'action': 'photoPrepare',
      'name': '商品照片-${DateTime.now().millisecondsSinceEpoch}.jpg',
      'contentType': 'image/jpeg',
      'size': bytes.length,
    });
    if (prepare['ok'] != true) throw StateError('${prepare['error'] ?? '照片上傳位址取得失敗'}');
    final put = await http.put(
      Uri.parse('${prepare['uploadUrl']}'),
      headers: {'Content-Type': '${prepare['contentType'] ?? 'image/jpeg'}'},
      body: bytes,
    );
    if (put.statusCode < 200 || put.statusCode >= 300) throw StateError('照片上傳失敗（${put.statusCode}）');
    final done = await callMobile({'action': 'photoComplete', 'fileId': '${prepare['fileId']}'});
    if (done['ok'] != true) throw StateError('${done['error'] ?? '照片存檔失敗'}');
    return '${done['downloadURL']}';
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) {
      setState(() => _status = '請填品名');
      return;
    }
    final cost = double.tryParse(_cost.text.trim()) ?? 0;
    setState(() {
      _saving = true;
      _status = _photos.isEmpty ? '正在建檔…' : '正在上傳照片並建檔…';
    });
    try {
      final urls = <String>[];
      for (final photo in _photos) {
        urls.add((await _uploadPhoto(photo)) ?? '');
      }
      final result = await callMobile({
        'action': 'createItem',
        'barcode': widget.barcode,
        'name': _name.text.trim(),
        'cost': cost,
        'location': _location.text.trim(),
        'model': _model.text.trim(),
        'note': _note.text.trim(),
        'photos': urls.where((one) => one.isNotEmpty).toList(),
      });
      if (result['ok'] != true) throw StateError('${result['error'] ?? '建檔失敗'}');
      final map = result['item'];
      final created = map is Map
          ? StockItem.fromMap({...Map<String, dynamic>.from(map), 'photos': urls.where((one) => one.isNotEmpty).toList()})
          : null;
      if (!mounted) return;
      Navigator.pop(context, created);
    } catch (error) {
      if (mounted) setState(() => _status = '建檔沒有成功：$error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cost = double.tryParse(_cost.text.trim()) ?? 0;
    return Scaffold(
      appBar: AppBar(title: const Text('現場建檔')),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Card(
            color: const Color(0xFFE9F1EF),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('掃到的條碼', style: TextStyle(fontSize: 12, color: Colors.black54)),
                SelectableText(widget.barcode, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, fontFamily: 'monospace')),
                const SizedBox(height: 6),
                Text('系統自動編號：$_nextCode', style: const TextStyle(fontSize: 12, color: Colors.black54)),
              ]),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _name,
            autofocus: true,
            decoration: const InputDecoration(labelText: '品名（必填）', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _cost,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (value) => setState(() {}),
            decoration: const InputDecoration(
              labelText: '採購價',
              border: OutlineInputBorder(),
              helperText: '售價會自動等於採購價',
            ),
          ),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: TextField(controller: _location, decoration: const InputDecoration(labelText: '庫位（選填）', border: OutlineInputBorder()))),
            const SizedBox(width: 10),
            Expanded(child: TextField(controller: _model, decoration: const InputDecoration(labelText: '型號（選填）', border: OutlineInputBorder()))),
          ]),
          const SizedBox(height: 10),
          TextField(controller: _note, decoration: const InputDecoration(labelText: '備註（選填）', border: OutlineInputBorder())),
          const SizedBox(height: 14),
          Row(children: [
            const Expanded(child: Text('商品照片', style: TextStyle(fontWeight: FontWeight.w600))),
            OutlinedButton.icon(onPressed: _saving ? null : _takePhoto, icon: const Icon(Icons.photo_camera_outlined), label: const Text('拍照')),
          ]),
          const SizedBox(height: 8),
          if (_photos.isEmpty)
            const Text('建議至少拍一張，之後在 CubeLV 商品頁就看得到。', style: TextStyle(fontSize: 12, color: Colors.black54))
          else
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final photo in _photos)
                Stack(clipBehavior: Clip.none, children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.file(File(photo.path), width: 88, height: 88, fit: BoxFit.cover,
                        errorBuilder: (context, error, stack) => const SizedBox(width: 88, height: 88, child: Icon(Icons.image_outlined))),
                  ),
                  Positioned(
                    right: -6,
                    top: -6,
                    child: IconButton(
                      onPressed: () => setState(() => _photos.remove(photo)),
                      icon: const Icon(Icons.cancel, size: 22, color: Colors.black54),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                    ),
                  ),
                ]),
            ]),
          const SizedBox(height: 18),
          if (cost > 0)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text('建檔後：售價 ${cost.toStringAsFixed(cost % 1 == 0 ? 0 : 2)}（等於採購價）', style: const TextStyle(fontWeight: FontWeight.w600, color: brand)),
            ),
          SizedBox(
            height: 54,
            child: FilledButton.icon(
              onPressed: _saving ? null : _save,
              icon: const Icon(Icons.save_outlined),
              label: Text(_saving ? '處理中…' : '建檔'),
            ),
          ),
          if (_status.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_status, style: const TextStyle(color: Colors.black54))),
        ]),
      ),
    );
  }
}

class ItemEditor extends StatefulWidget {
  const ItemEditor({super.key, required this.item});
  final StockItem item;

  @override
  State<ItemEditor> createState() => _ItemEditorState();
}

class _ItemEditorState extends State<ItemEditor> {
  late final Map<String, TextEditingController> fields;
  late String status;
  late bool shopee;
  late bool ruten;
  late List<String> barcodes;
  bool syncPrice = true;

  /// 進貨價錢盤點：改採購價時，售價按同比例跟著改
  void _applyCostSync() {
    if (!syncPrice) return;
    final newCost = double.tryParse(fields['採購價']!.text.trim()) ?? 0;
    final baseCost = widget.item.cost;
    final basePrice = widget.item.price;
    final double next;
    if (baseCost <= 0) {
      next = newCost;
    } else if (newCost == baseCost) {
      next = basePrice;
    } else {
      next = (basePrice * newCost / baseCost).roundToDouble();
    }
    fields['售價']!.text = fmtMoney(next);
    setState(() {});
  }

  double get _currentCost => double.tryParse(fields['採購價']?.text.trim() ?? '') ?? widget.item.cost;
  bool get _costChanged => fields['採購價'] != null && _currentCost != widget.item.cost;
  double get _costPercent {
    final base = widget.item.cost;
    if (base <= 0) return 0;
    return (_currentCost - base) / base * 100;
  }

  @override
  void initState() {
    super.initState();
    final item = widget.item;
    fields = {
      '品名': TextEditingController(text: item.name),
      '型號': TextEditingController(text: item.model),
      '庫存位置': TextEditingController(text: item.location),
      '系統庫存': TextEditingController(text: '${item.systemQty}'),
      '採購價': TextEditingController(text: '${item.cost}'),
      '售價': TextEditingController(text: '${item.price}'),
      '最低售價': TextEditingController(text: '${item.minPrice}'),
      '關鍵詞': TextEditingController(text: item.keywords),
      '廠牌': TextEditingController(text: item.brandName),
      '備註': TextEditingController(text: item.note),
    };
    status = item.status;
    shopee = item.shopeeListed;
    ruten = item.rutenListed;
    barcodes = [...item.barcodes];
  }

  @override
  void dispose() {
    for (final controller in fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.fromLTRB(16, 18, 16, MediaQuery.of(context).viewInsets.bottom + 18),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const Expanded(child: Text('修正商品資料', style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold))),
              IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close)),
            ]),
            if (widget.item.photos.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: SizedBox(
                  height: 84,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: widget.item.photos.length,
                    separatorBuilder: (context, index) => const SizedBox(width: 8),
                    itemBuilder: (context, index) => ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.network(widget.item.photos[index], width: 84, height: 84, fit: BoxFit.cover,
                          errorBuilder: (context, error, stack) => const SizedBox(width: 84, height: 84, child: Icon(Icons.broken_image_outlined))),
                    ),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: TextFormField(
                initialValue: widget.item.code,
                readOnly: true,
                decoration: const InputDecoration(labelText: '商品編號', border: OutlineInputBorder(), isDense: true),
              ),
            ),
            ...fields.entries.map((entry) => Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: TextField(
                    controller: entry.value,
                    keyboardType: ['系統庫存', '採購價', '售價', '最低售價'].contains(entry.key)
                        ? const TextInputType.numberWithOptions(decimal: true)
                        : TextInputType.text,
                    onChanged: entry.key == '採購價'
                        ? (value) {
                            _applyCostSync();
                          }
                        : null,
                    decoration: InputDecoration(labelText: entry.key, border: const OutlineInputBorder(), isDense: true),
                  ),
                )),
            SwitchListTile(
              title: const Text('改採購價時，售價按同比例跟著改'),
              subtitle: const Text('售價 = 原售價 ×（新採購價 ÷ 原採購價），會留下價格變更紀錄'),
              value: syncPrice,
              onChanged: (value) => setState(() {
                syncPrice = value;
                if (value) _applyCostSync();
              }),
              contentPadding: EdgeInsets.zero,
            ),
            if (_costChanged)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  '採購價 ${fmtMoney(widget.item.cost)} → ${fmtMoney(_currentCost)}'
                  '（${_costPercent >= 0 ? '+' : ''}${_costPercent.toStringAsFixed(0)}%），'
                  '售價 ${fmtMoney(widget.item.price)} → ${fields['售價']!.text}',
                  style: const TextStyle(fontSize: 12, color: brand, fontWeight: FontWeight.w600),
                ),
              ),
            DropdownButtonFormField<String>(
              initialValue: ['正常', '待確認', '已下架'].contains(status) ? status : '正常',
              decoration: const InputDecoration(labelText: '狀態', border: OutlineInputBorder()),
              items: const ['正常', '待確認', '已下架'].map((value) => DropdownMenuItem(value: value, child: Text(value))).toList(),
              onChanged: (value) => setState(() => status = value ?? status),
            ),
            SwitchListTile(title: const Text('蝦皮有上架'), value: shopee, onChanged: (value) => setState(() => shopee = value), contentPadding: EdgeInsets.zero),
            SwitchListTile(title: const Text('露天有上架'), value: ruten, onChanged: (value) => setState(() => ruten = value), contentPadding: EdgeInsets.zero),
            Row(children: [
              const Expanded(child: Text('已綁定條碼')),
              TextButton.icon(onPressed: _addBarcode, icon: const Icon(Icons.qr_code_scanner), label: const Text('掃碼新增')),
            ]),
            Wrap(spacing: 6, children: barcodes.map((barcode) => InputChip(label: Text(barcode), onDeleted: () => setState(() => barcodes.remove(barcode)))).toList()),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 52,
              child: FilledButton.icon(onPressed: _save, icon: const Icon(Icons.save), label: const Text('儲存到本機')),
            ),
          ]),
        ),
      );

  Future<void> _addBarcode() async {
    final code = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => const BarcodeScanPage()));
    if (code != null && code.isNotEmpty && mounted) {
      setState(() {
        if (!barcodes.contains(code)) barcodes.add(code);
      });
    }
  }

  void _save() {
    final item = widget.item;
    final newCost = double.tryParse(fields['採購價']!.text.trim()) ?? 0;
    final newPrice = double.tryParse(fields['售價']!.text.trim()) ?? 0;
    final history = [...item.priceHistory];
    if (newCost != item.cost || newPrice != item.price) {
      history.insert(0, {
        'at': DateTime.now().millisecondsSinceEpoch,
        'oldCost': item.cost,
        'newCost': newCost,
        'oldPrice': item.price,
        'newPrice': newPrice,
        'note': '手機進貨價錢盤點',
      });
    }
    final changed = StockItem(
      id: item.id,
      code: item.code,
      name: fields['品名']!.text.trim(),
      model: fields['型號']!.text.trim(),
      keywords: fields['關鍵詞']!.text.trim(),
      brandName: fields['廠牌']!.text.trim(),
      location: fields['庫存位置']!.text.trim(),
      systemQty: int.tryParse(fields['系統庫存']!.text) ?? 0,
      cost: newCost,
      price: newPrice,
      minPrice: double.tryParse(fields['最低售價']!.text) ?? 0,
      shopeeListed: shopee,
      rutenListed: ruten,
      status: status,
      barcodes: barcodes,
      note: fields['備註']!.text.trim(),
      buyUrl: item.buyUrl,
      buyPrice: item.buyPrice,
      buyPriceStatus: item.buyPriceStatus,
      buyPriceCheckedAt: item.buyPriceCheckedAt,
      photos: item.photos,
      priceHistory: history.take(50).toList(),
    );
    Navigator.pop(context, changed);
  }
}

class BarcodeScanPage extends StatefulWidget {
  const BarcodeScanPage({super.key});

  @override
  State<BarcodeScanPage> createState() => _BarcodeScanPageState();
}

class _BarcodeScanPageState extends State<BarcodeScanPage> {
  bool done = false;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('掃描商品條碼')),
        body: Stack(children: [
          MobileScanner(onDetect: (capture) {
            if (done) return;
            final value = capture.barcodes.firstOrNull?.rawValue;
            if (value != null && value.isNotEmpty) {
              done = true;
              Navigator.pop(context, value);
            }
          }),
          Center(child: Container(width: 280, height: 180, decoration: BoxDecoration(border: Border.all(color: Colors.white, width: 3), borderRadius: BorderRadius.circular(20)))),
          Positioned(bottom: 40, left: 20, right: 20, child: FilledButton.tonal(onPressed: _manualInput, child: const Text('手動輸入條碼／商品編號'))),
        ]),
      );

  Future<void> _manualInput() async {
    final controller = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('手動輸入條碼／商品編號'),
        content: TextField(controller: controller, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()), child: const Text('確認')),
        ],
      ),
    );
    controller.dispose();
    if (text != null && text.isNotEmpty && mounted) Navigator.pop(context, text);
  }
}

String _cell(List<Object?> row, int index) => index < row.length ? '${row[index] ?? ''}' : '';
int _int(Object? value) => int.tryParse('$value') ?? double.tryParse('$value')?.round() ?? 0;
double _double(Object? value) => double.tryParse('$value') ?? 0;
bool _bool(Object? value) => const ['true', '是', '1', 'yes', 'y'].contains('$value'.trim().toLowerCase());
List<String> _stringList(Object? value) => value is List ? value.map((one) => '$one').where((one) => one.isNotEmpty).toList() : <String>[];
List<Map<String, dynamic>> _historyList(Object? value) {
  dynamic raw = value;
  if (raw is String) {
    if (raw.trim().isEmpty) return <Map<String, dynamic>>[];
    try {
      raw = jsonDecode(raw);
    } catch (_) {
      return <Map<String, dynamic>>[];
    }
  }
  if (raw is! List) return <Map<String, dynamic>>[];
  return raw.whereType<Map>().map((one) => Map<String, dynamic>.from(one)).toList();
}
List<String> _splitCell(String value) => value.trim().isEmpty
    ? <String>[]
    : value.split(RegExp(r'[|,，、;；\s]+')).map((one) => one.trim()).where((one) => one.isNotEmpty).toList();

extension _ReadableNumber on int {
  String toLocaleString() {
    final digits = toString();
    final buffer = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(',');
      buffer.write(digits[i]);
    }
    return buffer.toString();
  }
}
