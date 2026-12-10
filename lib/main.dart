import 'dart:async';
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

/// 這支 App 的版本，發新版時一起改（「檢查更新」會拿它跟盤點台的最新版本比）
const String appVersion = '0.15.0';
const String appBuild = '15';
const String appLogStorageKey = 'app_runtime_logs_v1';
const int appLogLimit = 300;
final MethodChannel updateChannel = MethodChannel('cubelv/update');

/// 手機上放商品照片的地方（App 自己的空間，重開 App 還在）
final MethodChannel storageChannel = MethodChannel('cubelv/storage');

/// 上傳佇列的存檔位置：還沒傳到 CubeLV 的商品編號、已經傳上去的照片網址
const String syncQueueKey = 'sync_queue';
const String syncPhotoKey = 'sync_photo_urls';
const String syncBatchKey = 'sync_batch_id';
const String syncBatchItemsKey = 'sync_batch_codes';

/// 價格截圖自動上傳：走 Apps Script 佇列，盤點台再拉回來讀價
const String shotGasUrl = 'https://script.google.com/macros/s/AKfycbyZrNQfZbGXs9Svr5svnG6TznRR4OQPV4vJ5u5LAD_dXYvk-8x-NlUsdnWmfUxGNtbGyg/exec';
const String shotGasSecret = 'cubelv-shunsyuan-2026';

class AppLogObserver extends WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    unawaited(AppLog.record('info', 'App 狀態變更', state.name));
  }
}

void main() {
  runZonedGuarded(() {
    WidgetsFlutterBinding.ensureInitialized();
    WidgetsBinding.instance.addObserver(AppLogObserver());
    FlutterError.onError = (details) {
      FlutterError.presentError(details);
      unawaited(AppLog.record('error', 'Flutter 未處理錯誤',
          '${_safeLogText(details.exceptionAsString())}\n${_safeLogText(details.stack?.toString() ?? '')}'));
    };
    WidgetsBinding.instance.platformDispatcher.onError = (error, stack) {
      unawaited(AppLog.record('error', '未處理非同步錯誤',
          '${_safeLogText(error.toString())}\n${_safeLogText(stack.toString())}'));
      return false;
    };
    runApp(const ShopeeInventoryApp());
    unawaited(AppLog.record('info', 'App 啟動', '版本 $appVersion（$appBuild）'));
  }, (error, stack) {
    unawaited(AppLog.record('error', '未捕捉錯誤',
        '${_safeLogText(error.toString())}\n${_safeLogText(stack.toString())}'));
  });
}

final RegExp _logUrlPattern = RegExp(r'https?://\S+', caseSensitive: false);
final RegExp _logSecretPattern = RegExp(
  r'(token|secret|authorization|password|signature|uploadurl|downloadurl)\s*[:=]\s*([^\s,;]+)',
  caseSensitive: false,
);

String _safeLogText(String value) {
  var safe = value.replaceAll(_logUrlPattern, '[網址已隱去]').replaceAllMapped(_logSecretPattern, (match) => '${match.group(1)}=[已隱去]');
  if (safe.length > 2400) safe = '${safe.substring(0, 2400)}…';
  return safe;
}

String sanitizeLogText(String value) => _safeLogText(value);

String _actionName(Map<String, dynamic> body) {
  if (body['action'] == 'test') return '測試';
  final action = '${body['action'] ?? 'unknown'}';
  const labels = <String, String>{
    'export': '下載商品資料',
    'diff': '比對商品差異',
    'apply': '同步商品資料',
    'createItem': '新增商品',
    'bindBarcode': '綁定條碼',
    'photoPrepare': '準備商品照片',
    'photoComplete': '完成商品照片上傳',
    'itemStatus': '核對商品狀態',
    'uploadComplete': '完成批次上傳',
    'prefillCard': '預填選品資料卡',
    'appVersion': '檢查 App 版本',
    'listCards': '讀取選品資料卡',
    'test': '測試',
  };
  return labels[action] ?? '資料操作';
}

Future<Map<String, dynamic>> callMobile(Map<String, dynamic> body) async {
  final action = _actionName(body);
  final started = DateTime.now();
  try {
    await AppLog.record('info', '$action開始');
    final response = await http
        .post(
          mobileUri,
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode({...body, 'token': mobileToken}),
        )
        .timeout(const Duration(seconds: 120));
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map) throw StateError('雲端回應格式不對（HTTP ${response.statusCode}）');
    final result = Map<String, dynamic>.from(decoded);
    final ok = result['ok'] != false && response.statusCode >= 200 && response.statusCode < 300;
    final detail = 'HTTP ${response.statusCode} · ${DateTime.now().difference(started).inMilliseconds} 毫秒';
    await AppLog.record(ok ? 'info' : 'error', '$action${ok ? '完成' : '失敗'}',
        ok ? detail : '$detail · ${_safeLogText('${result['error'] ?? '伺服器回報失敗'}')}');
    return result;
  } catch (error, stack) {
    await AppLog.record('error', '$action失敗',
        '${DateTime.now().difference(started).inMilliseconds} 毫秒 · ${_safeLogText(error.toString())}\n${_safeLogText(stack.toString())}');
    rethrow;
  }
}

class AppLog {
  static Future<void> _pending = Future<void>.value();

  static Future<void> record(String level, String event, [String detail = '']) {
    final entry = <String, String>{
      'at': DateTime.now().toIso8601String(),
      'level': level,
      'event': _safeLogText(event),
      'detail': _safeLogText(detail),
    };
    _pending = _pending.then((_) async {
      try {
        final prefs = await SharedPreferences.getInstance();
        final entries = <Map<String, dynamic>>[];
        final raw = prefs.getString(appLogStorageKey);
        if (raw != null && raw.isNotEmpty) {
          try {
            final decoded = jsonDecode(raw);
            if (decoded is List) {
              entries.addAll(decoded.whereType<Map>().map((row) => Map<String, dynamic>.from(row)));
            }
          } catch (_) {}
        }
        entries.add(entry);
        if (entries.length > appLogLimit) entries.removeRange(0, entries.length - appLogLimit);
        await prefs.setString(appLogStorageKey, jsonEncode(entries));
      } catch (_) {
        // 日誌寫入失敗不可遮住 App 原本的錯誤或操作。
      }
    }).catchError((_) {});
    return _pending;
  }

  static Future<List<Map<String, dynamic>>> readAll() async {
    await _pending;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(appLogStorageKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> clear() async {
    await _pending;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(appLogStorageKey);
  }
}

class AppLogPage extends StatefulWidget {
  const AppLogPage({super.key});

  @override
  State<AppLogPage> createState() => _AppLogPageState();
}

class _AppLogPageState extends State<AppLogPage> {
  late Future<List<Map<String, dynamic>>> _entries = AppLog.readAll();

  void _refresh() => setState(() => _entries = AppLog.readAll());

  String _format(List<Map<String, dynamic>> entries) => entries.reversed.map((entry) {
        final at = DateTime.tryParse('${entry['at'] ?? ''}')?.toLocal();
        final time = at == null ? '${entry['at'] ?? ''}' : at.toString().split('.').first;
        final level = '${entry['level'] ?? 'info'}'.toUpperCase();
        final event = '${entry['event'] ?? ''}';
        final detail = '${entry['detail'] ?? ''}';
        return '[$time] [$level] $event${detail.isEmpty ? '' : '\n$detail'}';
      }).join('\n\n');

  Future<void> _copy(List<Map<String, dynamic>> entries) async {
    await Clipboard.setData(ClipboardData(text: _format(entries)));
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('日誌已複製')));
  }

  Future<void> _clear() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清除手機日誌？'),
        content: const Text('只會清除此手機上保存的運行與錯誤紀錄。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('清除')),
        ],
      ),
    );
    if (confirmed != true) return;
    await AppLog.clear();
    _refresh();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('運行與錯誤日誌'),
          actions: [
            IconButton(tooltip: '重新整理', onPressed: _refresh, icon: const Icon(Icons.refresh)),
            IconButton(tooltip: '複製日誌', onPressed: () async => _copy(await AppLog.readAll()), icon: const Icon(Icons.copy_all_outlined)),
            IconButton(tooltip: '清除日誌', onPressed: _clear, icon: const Icon(Icons.delete_outline)),
          ],
        ),
        body: FutureBuilder<List<Map<String, dynamic>>>(
          future: _entries,
          builder: (context, snapshot) {
            final entries = snapshot.data ?? const <Map<String, dynamic>>[];
            if (snapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
            if (entries.isEmpty) return const Center(child: Text('目前沒有日誌'));
            return ListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: entries.length,
              itemBuilder: (context, index) {
                final entry = entries[entries.length - 1 - index];
                final error = '${entry['level']}' == 'error';
                final at = DateTime.tryParse('${entry['at'] ?? ''}')?.toLocal();
                final time = at == null ? '${entry['at'] ?? ''}' : at.toString().split('.').first;
                return Card(
                  child: ListTile(
                    leading: Icon(error ? Icons.error_outline : Icons.article_outlined, color: error ? Colors.red : brand),
                    title: Text('${entry['event'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text('$time${'${entry['detail'] ?? ''}'.isEmpty ? '' : '\n${entry['detail']}'}'),
                    isThreeLine: '${entry['detail'] ?? ''}'.contains('\n'),
                    onTap: () => _copy([entry]),
                  ),
                );
              },
            );
          },
        ),
        bottomNavigationBar: const SafeArea(
          child: Padding(
            padding: EdgeInsets.all(10),
            child: Text('只保存在這支手機，最多保留 300 筆；複製日誌前會隱去網址與敏感欄位。',
                textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: Colors.black54)),
          ),
        ),
      );
}

/// 把手機上的一張商品照片上傳到盤點台，回傳可以放進商品 photos 的網址
Future<String?> uploadStockPhoto(XFile photo) async {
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

/// 手機上放商品照片的資料夾
Future<Directory> photoDir() async {
  final path = await storageChannel.invokeMethod<String>('appDir');
  if (path == null || path.isEmpty) throw StateError('手機儲存空間讀不到');
  final dir = Directory(path);
  if (!dir.existsSync()) dir.createSync(recursive: true);
  return dir;
}

/// 剛拍或剛選的照片先複製進 App 的資料夾，回傳存在手機上的路徑
Future<List<String>> stashPhotos(List<XFile> photos) async {
  if (photos.isEmpty) return [];
  final dir = await photoDir();
  final stamp = DateTime.now().millisecondsSinceEpoch;
  final paths = <String>[];
  for (var index = 0; index < photos.length; index++) {
    final source = photos[index];
    final dot = source.path.lastIndexOf('.');
    final ext = dot >= 0 && dot > source.path.length - 6 ? source.path.substring(dot + 1) : 'jpg';
    final target = File('${dir.path}/$stamp-$index.$ext');
    await File(source.path).copy(target.path);
    paths.add(target.path);
  }
  return paths;
}

/// 商品已經上傳到 CubeLV，手機上的照片檔就可以刪了
Future<void> removePhotoFiles(List<String> paths) async {
  for (final path in paths) {
    try {
      final file = File(path);
      if (file.existsSync()) file.deleteSync();
    } catch (_) {}
  }
}

/// 一筆商品同步結果與本次送上的照片數。
class _UploadOutcome {
  _UploadOutcome(this.item, this.uploadedPhotos);
  final StockItem item;
  final int uploadedPhotos;
}

/// 上傳進度：第幾筆、共幾筆、現在在做什麼
class UploadProgress {
  UploadProgress(this.done, this.total, this.label, this.step);
  final int done;
  final int total;
  final String label;
  final String step;

  double get percent => total == 0 ? 0 : done / total;
  int get percentText => (percent * 100).round();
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
    this.barcodeSources = const {},
    this.note = '',
    this.buyUrl = '',
    this.buyPrice = 0,
    this.buyPriceStatus = '未比價',
    this.buyPriceCheckedAt = 0,
    this.photos = const [],
    this.photosLocal = const [],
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

  /// 這個條碼是哪一家進的貨：{ 條碼: 店家名稱 }；同一個商品兩家以上進貨就兩組條碼各記一個來源
  Map<String, String> barcodeSources;

  String note;
  String buyUrl;
  double buyPrice;
  String buyPriceStatus;
  int buyPriceCheckedAt;
  /// 已經在 CubeLV 的照片網址
  List<String> photos;

  /// 還存在這支手機、按上傳才會送上去的照片路徑
  List<String> photosLocal;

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
        barcodeSources: _sourceMap(map['barcodeSources']),
        note: '${map['note'] ?? ''}',
        buyUrl: '${map['buyUrl'] ?? ''}',
        buyPrice: _double(map['buyPrice']),
        buyPriceStatus: '${map['buyPriceStatus'] ?? '未比價'}',
        buyPriceCheckedAt: _int(map['buyPriceCheckedAt']),
        photos: _stringList(map['photos']),
        photosLocal: _stringList(map['photosLocal']),
        priceHistory: _historyList(map['priceHistory']),
        lastCountedQty: map['lastCountedQty'] == null ? -1 : _int(map['lastCountedQty']),
        lastCountedAt: _int(map['lastCountedAt']),
        id: '${map['id'] ?? ''}',
      );

  /// 這筆是不是還沒上傳到 CubeLV 的新商品（只在手機上）
  bool get isLocalOnly => id.isEmpty;

  /// 照片換成新的網址與本機路徑，其他欄位照舊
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
        photos: photos,
        photosLocal: photosLocal,
        priceHistory: priceHistory,
        lastCountedQty: lastCountedQty,
        lastCountedAt: lastCountedAt,
        id: id,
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
        'photos': photos,
        'photosLocal': photosLocal,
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
        barcodes.isEmpty || barcodeSources.isEmpty ? '' : jsonEncode(barcodeSources),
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

/// 12/04 13:20（手機當地時間）
String fmtDateTime(int ms) {
  final date = DateTime.fromMillisecondsSinceEpoch(ms).toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${date.month}/${date.day} ${two(date.hour)}:${two(date.minute)}';
}

/// 一張選品資料卡：手機上傳的新商品要填的 6 項必填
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

  /// 6 項必填（品名和條碼商品檔本來就有，不算在內）已經填了幾個
  int get filledCount => [category, priceRange, spec, supplier, url, sellingPoints]
      .where((value) => value.trim().isNotEmpty)
      .length;

  bool get complete => filledCount >= 6;
  bool get done => doneAt > 0;
}

/// 比版本號：a 比 b 新回正數，一樣回 0
int compareVersions(String a, String b) {
  final left = a.split('.').map((part) => int.tryParse(part.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0).toList();
  final right = b.split('.').map((part) => int.tryParse(part.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0).toList();
  final length = left.length > right.length ? left.length : right.length;
  for (var index = 0; index < length; index += 1) {
    final l = index < left.length ? left[index] : 0;
    final r = index < right.length ? right[index] : 0;
    if (l != r) return l.compareTo(r);
  }
  return 0;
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
      final beforeBarcode = base.barcodes.join('、');
      final afterBarcode = item.barcodes.join('、');
      text('條碼', beforeBarcode.isEmpty ? '（沒有）' : beforeBarcode, afterBarcode.isEmpty ? '（沒有）' : afterBarcode);
      text('備註', base.note, item.note);
      // 商品照片：新增、刪除或換掉都要算一筆變更，這筆才勾得到、上傳得出去
      var samePhotos = base.photos.length == item.photos.length;
      if (samePhotos) {
        for (var index = 0; index < base.photos.length; index++) {
          if (base.photos[index] != item.photos[index]) {
            samePhotos = false;
            break;
          }
        }
      }
      // 這次新拍的照片還存在手機上、還沒上傳，也要算一筆變更
      final localCount = item.photosLocal.length;
      if (samePhotos && localCount > 0) samePhotos = false;
      if (!samePhotos) {
        final afterCount = item.photos.length + localCount;
        fields.add(FieldDiff(
          '照片',
          base.photos.isEmpty ? '（沒有）' : '${base.photos.length} 張',
          afterCount == 0 ? '（沒有）' : '$afterCount 張${localCount > 0 ? '（$localCount 張在手機）' : ''}',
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

  /// 這支手機現在對應的資料庫：平台名稱、商品庫資料夾、資料產生時間
  String sourcePlatform = 'CubeLV 盤點台';
  String sourceDatabase = '';
  int? loadedAt;
  int? sourceGeneratedAt;
  bool busy = false;
  bool ready = false;
  final ValueNotifier<UploadProgress?> _uploadProgress = ValueNotifier<UploadProgress?>(null);
  bool _pauseUploadRequested = false;

  /// 手機上還有幾筆沒上傳到 CubeLV（右上傳按鈕上的數字）
  int pendingCount = 0;
  int _currentTab = 0;
  static const MethodChannel shotChannel = MethodChannel('cubelv/shots');
  bool shotEnabled = false;
  String shotStatus = '';

  /// 選品資料卡分頁的資料
  List<SelectionCard> cards = [];
  bool cardsLoading = false;
  String cardsNotice = '';

  @override
  void initState() {
    super.initState();
    _loadLocal();
  }

  Future<void> _openLogs() async {
    await Navigator.push<void>(context, MaterialPageRoute(builder: (_) => const AppLogPage()));
  }

  @override
  void dispose() {
    _uploadProgress.dispose();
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
      } catch (error, stack) {
        await AppLog.record('error', '啟動截圖背景服務失敗', '${_safeLogText(error.toString())}\n${_safeLogText(stack.toString())}');
      }
    }
    if (!mounted) return;
    setState(() {
      items = decoded;
      baseline = baselineDecoded;
      sourceName = prefs.getString('master_source') ?? (decoded.isEmpty ? '尚未下載' : 'CubeLV');
      sourcePlatform = prefs.getString('master_platform') ?? 'CubeLV 盤點台';
      sourceDatabase = prefs.getString('master_database') ?? '';
      loadedAt = prefs.getInt('master_loaded_at');
      sourceGeneratedAt = prefs.getInt('master_generated_at');
      ready = decoded.isNotEmpty;
      pendingCount = computeItemDiffs(decoded, baselineDecoded).length;
      shotEnabled = shotsOn;
      final where = prefs.getString('master_database') ?? '';
      final when = prefs.getInt('master_loaded_at');
      notice = ready
          ? '已載入手機保存的 ${decoded.length.toLocaleString()} 筆商品${where.isEmpty ? '' : '（$where）'}'
              '${when == null ? '' : '，下載於 ${fmtDateTime(when)}'}；可離線查詢。'
          : '請先下載最新資料，下載完成後即可使用掃碼與建檔功能。';
    });
  }

  Future<void> _saveLocal() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('stock_items', jsonEncode(items.map((item) => item.toJson()).toList()));
  }

  Future<void> _download() async {
    if (ready) {
      final localOnly = items.where((item) => item.isLocalOnly).length;
      final localPhotos = items.fold<int>(0, (sum, item) => sum + item.photosLocal.length);
      final content = localOnly > 0 || localPhotos > 0
          ? '手機上還有 ${localOnly > 0 ? '$localOnly 筆新商品' : ''}${localOnly > 0 && localPhotos > 0 ? '、' : ''}${localPhotos > 0 ? '$localPhotos 張照片' : ''}還沒上傳到 CubeLV。\n'
              '重新下載會蓋掉手機上的資料，這些會不見。建議先按右上「上傳」同步完，再下載。\n\n確定還是要下載嗎？'
          : '下載完成會取代手機上的商品資料。還沒上傳的修改會不見，確定要繼續嗎？';
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('重新下載商品資料'),
          content: Text(content),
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
      // 重新下載＝手機資料換新：先清掉舊的本機照片與沒傳完的上傳進度
      await removePhotoFiles(items.expand((item) => item.photosLocal).toList());
      await _clearSyncState(await SharedPreferences.getInstance());
      final now = DateTime.now().millisecondsSinceEpoch;
      // 後端回的來源資訊：平台、商品庫名稱、資料產生時間（舊版後端沒回就自己補）
      final sourceRaw = result['source'];
      final source = sourceRaw is Map ? Map<String, dynamic>.from(sourceRaw) : <String, dynamic>{};
      final platform = '${source['platform'] ?? 'CubeLV 盤點台'}';
      final database = '${source['database'] ?? ''}';
      final generated = _int(source['generatedAt'] ?? result['generatedAt'] ?? now);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('stock_items', jsonEncode(downloaded.map((item) => item.toJson()).toList()));
      await prefs.setString('stock_baseline', jsonEncode(downloaded.map((item) => item.toJson()).toList()));
      await prefs.setString('master_source', 'CubeLV');
      await prefs.setString('master_platform', platform);
      await prefs.setString('master_database', database);
      await prefs.setInt('master_loaded_at', now);
      await prefs.setInt('master_generated_at', generated);
      if (!mounted) return;
      setState(() {
        items = downloaded;
        // 基準要另外拷一份，否則改本機資料會連基準一起改，比對永遠顯示沒變
        baseline = downloaded.map((item) => StockItem.fromMap(Map<String, dynamic>.from(item.toJson()))).toList();
        sourceName = 'CubeLV';
        sourcePlatform = platform;
        sourceDatabase = database;
        loadedAt = now;
        sourceGeneratedAt = generated;
        ready = true;
        pendingCount = 0;
        notice = '已從「$platform${database.isEmpty ? '' : ' · $database'}」下載 ${downloaded.length.toLocaleString()} 筆商品；可以開始掃碼。';
      });
      _loadCards();
    } catch (error) {
      if (mounted) setState(() => notice = '下載失敗，手機原有資料未更動：$error');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// 上傳前先在手機上看「本次盤點差異」；佇列尚有待同步時，改成續傳，不受差異清單影響。
  Future<void> _openPriceAudit() async {
    if (items.isEmpty || busy) return;
    final prefs = await SharedPreferences.getInstance();
    final pendingQueue = _readCodeList(prefs.getString(syncQueueKey));
    final diffs = computeItemDiffs(items, baseline);
    if (diffs.isEmpty && pendingQueue.isEmpty) {
      if (mounted) setState(() => notice = '本次還沒有任何修改。掃到商品改完資料，再回來比對。');
      return;
    }
    if (pendingQueue.isNotEmpty && diffs.isEmpty) {
      await _uploadSelected(pendingQueue.toSet());
      return;
    }
    if (!mounted) return;
    final picked = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(builder: (_) => PriceAuditPage(diffs: diffs)),
    );
    if (picked == null || !mounted) return;
    final selectedCodes = (picked['codes'] as Set<String>?) ?? <String>{};
    if (selectedCodes.isEmpty) {
      if (pendingQueue.isNotEmpty) {
        await _uploadSelected(pendingQueue.toSet(), prefillCard: picked['prefillCard'] == true);
      } else {
        setState(() => notice = '已取消，這次沒有上傳任何修改。');
      }
      return;
    }
    await _uploadSelected(selectedCodes, prefillCard: picked['prefillCard'] == true);
  }

  List<String> _readCodeList(String? raw) {
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded.map((value) => value.toString().toUpperCase()).where((value) => value.isNotEmpty).toList();
    } catch (_) {
      return [];
    }
  }

  Map<String, Map<String, String>> _readPhotoCache(String? raw) {
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return {
        for (final entry in decoded.entries)
          if (entry.value is Map)
            entry.key.toString().toUpperCase(): {
              for (final photo in (entry.value as Map).entries) photo.key.toString(): photo.value.toString(),
            },
      };
    } catch (_) {
      return {};
    }
  }

  Future<void> _clearSyncState(SharedPreferences prefs) async {
    await prefs.remove(syncQueueKey);
    await prefs.remove(syncPhotoKey);
    await prefs.remove(syncBatchKey);
    await prefs.remove(syncBatchItemsKey);
  }

  /// 每筆同步都即時記錄完成狀態，連線中斷後先核對伺服器再續傳。
  Future<void> _uploadSelected(Set<String> selectedCodes, {bool prefillCard = false}) async {
    if (busy) return;
    final prefs = await SharedPreferences.getInstance();
    final photoCache = _readPhotoCache(prefs.getString(syncPhotoKey));
    final savedQueue = _readCodeList(prefs.getString(syncQueueKey));
    final batchCodes = _readCodeList(prefs.getString(syncBatchItemsKey));
    final targetItems = items.where((item) => selectedCodes.contains(item.code)).toList();
    final candidateCodes = <String>{...batchCodes, ...savedQueue, ...targetItems.map((item) => item.code.toUpperCase())};
    if (candidateCodes.isEmpty) return;

    final remaining = <String>[];
    var alreadySynced = 0;
    for (final code in candidateCodes) {
      final local = items.where((item) => item.code.toUpperCase() == code).firstOrNull;
      if (local == null) continue;
      final cached = local.photosLocal.map((path) => photoCache[code]?[path] ?? '').where((url) => url.isNotEmpty).toList();
      final expected = local.withPhotos(photos: [...local.photos, ...cached], photosLocal: []);
      final found = await _confirmCloudItem(expected);
      // 只有雲端商品吻合且本機沒有尚未上傳的照片，才從待傳清單移除。
      if (found && local.photosLocal.isEmpty) {
        alreadySynced++;
      } else {
        remaining.add(code);
      }
    }
    var queue = remaining;
    final batchCodesForSave = candidateCodes.toList();
    final batchId = prefs.getString(syncBatchKey) ?? '${DateTime.now().millisecondsSinceEpoch}-${batchCodesForSave.length}';
    await prefs.setString(syncBatchKey, batchId);
    await prefs.setString(syncBatchItemsKey, jsonEncode(batchCodesForSave));
    await prefs.setString(syncQueueKey, jsonEncode(queue));
    if (queue.isEmpty) {
      await _clearSyncState(prefs);
      if (mounted) setState(() => notice = '這批商品都已同步到 CubeLV。');
      return;
    }
    if (!mounted) return;

    setState(() => busy = true);
    _pauseUploadRequested = false;
    var completedThisRun = 0;
    var uploadedPhotos = 0;
    String? failure;
    String? stoppedCode;
    final total = queue.length;
    _uploadProgress.value = UploadProgress(alreadySynced, candidateCodes.length, '準備上傳…', '');
    BuildContext? progressDialogContext;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        progressDialogContext = dialogContext;
        return AlertDialog(
          title: const Text('上傳到 CubeLV'),
          content: ValueListenableBuilder<UploadProgress?>(
            valueListenable: _uploadProgress,
            builder: (_, value, _) {
              final progress = value ?? UploadProgress(0, total, '準備上傳…', '');
              return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                ClipRRect(borderRadius: BorderRadius.circular(6), child: LinearProgressIndicator(minHeight: 10, value: progress.percent)),
                const SizedBox(height: 10),
                Text('${progress.done}／${progress.total}　${progress.percentText}%', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: brand)),
                const SizedBox(height: 4),
                Text(progress.label, style: const TextStyle(fontSize: 13)),
                if (progress.step.isNotEmpty) Text(progress.step, style: const TextStyle(fontSize: 12, color: Colors.black54)),
                const SizedBox(height: 10),
                const Text('中斷或按暫停，下次會先核對雲端，再從未完成的商品接著傳。', style: TextStyle(fontSize: 12, color: Colors.black54)),
              ]);
            },
          ),
          actions: [TextButton(onPressed: () => _pauseUploadRequested = true, child: const Text('暫停'))],
        );
      },
    );
    try {
      while (queue.isNotEmpty) {
        final code = queue.first;
        final current = items.where((item) => item.code.toUpperCase() == code).firstOrNull;
        if (current == null) {
          failure = '手機找不到這筆商品資料';
          stoppedCode = code;
          break;
        }
        final label = current.name.isEmpty ? current.code : current.name;
        final photoTotal = current.photosLocal.where((path) => File(path).existsSync()).length;
        _uploadProgress.value = UploadProgress(alreadySynced + completedThisRun, candidateCodes.length, '正在上傳「$label」', photoTotal == 0 ? '商品資料同步中…' : '照片 0／$photoTotal');
        try {
          final outcome = await _uploadOneItem(
            current,
            photoCache,
            prefillCard: prefillCard,
            onPhoto: (done, count) {
              _uploadProgress.value = UploadProgress(alreadySynced + completedThisRun, candidateCodes.length, '正在上傳「$label」', count == 0 ? '商品資料同步中…' : '照片 $done／$count');
            },
          );
          final at = items.indexWhere((item) => item.code.toUpperCase() == code);
          if (at >= 0) items[at] = outcome.item;
          baseline = [...baseline.where((item) => item.code.toUpperCase() != code), StockItem.fromMap(Map<String, dynamic>.from(outcome.item.toJson()))];
          await _saveLocal();
          await prefs.setString('stock_baseline', jsonEncode(baseline.map((one) => one.toJson()).toList()));
          await removePhotoFiles(current.photosLocal);
          photoCache.remove(code);
          await prefs.setString(syncPhotoKey, jsonEncode(photoCache));
          queue.removeAt(0);
          await prefs.setString(syncQueueKey, jsonEncode(queue));
          completedThisRun++;
          uploadedPhotos += outcome.uploadedPhotos;
          if (mounted) setState(() => pendingCount = computeItemDiffs(items, baseline).length);
          _uploadProgress.value = UploadProgress(alreadySynced + completedThisRun, candidateCodes.length, '已同步「$label」', '完成 ${alreadySynced + completedThisRun}／${candidateCodes.length} 筆');
          if (_pauseUploadRequested) break;
        } catch (error) {
          failure = '$error'.replaceFirst('Bad state: ', '');
          stoppedCode = code;
          break;
        }
      }
    } finally {
      _uploadProgress.value = UploadProgress(alreadySynced + completedThisRun, candidateCodes.length, '已完成 ${alreadySynced + completedThisRun}／${candidateCodes.length} 筆', '');
      final dialogContext = progressDialogContext;
      if (dialogContext != null && dialogContext.mounted && Navigator.of(dialogContext).canPop()) Navigator.of(dialogContext).pop();
      if (mounted) setState(() => busy = false);
    }

    if (!mounted) return;
    if (failure != null) {
      final item = items.where((one) => one.code.toUpperCase() == stoppedCode).firstOrNull;
      final label = item == null ? (stoppedCode ?? '') : (item.name.isEmpty ? item.code : item.name);
      setState(() => notice = '上傳停在「$label」：$failure\n已完成 ${alreadySynced + completedThisRun} 筆；再次按上傳會先核對雲端，再從未完成的商品接著傳。');
    } else if (_pauseUploadRequested && queue.isNotEmpty) {
      final item = items.where((one) => one.code.toUpperCase() == queue.first).firstOrNull;
      final label = item == null ? queue.first : (item.name.isEmpty ? item.code : item.name);
      setState(() => notice = '已暫停，還有 ${queue.length} 筆待同步；再次按上傳會從「$label」接著傳。');
    } else {
      final batch = _readCodeList(prefs.getString(syncBatchKey));
      try {
        final result = await callMobile({'action': 'uploadComplete', 'codes': batch, 'batchId': prefs.getString(syncBatchKey) ?? ''});
        if (result['ok'] != true) throw StateError('${result['error'] ?? '批次完成通知失敗'}');
      } catch (_) {
        // 通知信失敗不會把已完成資料重新放回待傳佇列。
      }
      await _clearSyncState(prefs);
      setState(() => notice = '上傳完成：${alreadySynced + completedThisRun} 筆商品、照片 $uploadedPhotos 張已同步到 CubeLV。');
    }
  }

  /// 照片逐張上傳並快取網址；商品寫入逾時時先查雲端，避免重複建立。
  Future<_UploadOutcome> _uploadOneItem(
    StockItem item,
    Map<String, Map<String, String>> photoCache, {
    required bool prefillCard,
    required void Function(int done, int total) onPhoto,
  }) async {
    final code = item.code.toUpperCase();
    final cache = photoCache[code] ?? <String, String>{};
    final paths = item.photosLocal.where((path) => File(path).existsSync()).toList();
    final prefs = await SharedPreferences.getInstance();
    final added = <String>[];
    var done = 0;
    for (final path in paths) {
      var url = cache[path] ?? '';
      if (url.isEmpty) {
        onPhoto(done, paths.length);
        url = (await uploadStockPhoto(XFile(path))) ?? '';
        if (url.isEmpty) throw StateError('照片上傳失敗');
        cache[path] = url;
        photoCache[code] = cache;
        await prefs.setString(syncPhotoKey, jsonEncode(photoCache));
      }
      if (!item.photos.contains(url) && !added.contains(url)) added.add(url);
      done++;
      onPhoto(done, paths.length);
    }
    final allPhotos = [...item.photos, ...added];
    final ready = item.withPhotos(photos: allPhotos, photosLocal: []);
    try {
      if (ready.isLocalOnly) {
        final barcode = ready.barcodes.isNotEmpty ? ready.barcodes.first : '';
        final result = await callMobile({
          'action': 'createItem', 'code': ready.code, 'barcode': barcode, 'name': ready.name,
          'cost': ready.cost, 'price': ready.price,
          'source': barcode.isEmpty ? '' : (ready.barcodeSources[barcode] ?? ''),
          'location': ready.location, 'model': ready.model, 'note': ready.note, 'photos': allPhotos,
        });
        if (result['ok'] != true) throw StateError('${result['error'] ?? '建檔失敗'}');
        final map = result['item'];
        final saved = map is Map ? StockItem.fromMap({...Map<String, dynamic>.from(map), 'photos': allPhotos, 'photosLocal': <String>[]}) : ready;
        if (prefillCard) {
          final cardResult = await callMobile({'action': 'prefillCard', 'code': ready.code});
          if (cardResult['ok'] != true) throw StateError('${cardResult['error'] ?? '選品資料卡預填失敗'}');
        }
        return _UploadOutcome(saved, added.length);
      }
      final result = await callMobile({'action': 'apply', 'rows': [_rowWithPhotos(ready, allPhotos)], 'createMissing': true, 'suppressMail': true});
      if (result['ok'] != true) throw StateError('${result['error'] ?? '寫回失敗'}');
      if (!await _confirmCloudItem(ready)) throw StateError('伺服器尚未確認商品已寫入');
      return _UploadOutcome(ready, added.length);
    } on Exception {
      if (await _confirmCloudItem(ready)) return _UploadOutcome(ready, added.length);
      rethrow;
    }
  }

  List<Object?> _rowWithPhotos(StockItem item, List<String> photos) {
    final row = item.toRow();
    row[20] = photos.join('|');
    return row;
  }

  Future<bool> _confirmCloudItem(StockItem expected) async {
    try {
      final result = await callMobile({'action': 'itemStatus', 'code': expected.code});
      if (result['ok'] != true || result['found'] != true || result['row'] is! List) return false;
      final actual = StockItem.fromRow((result['row'] as List).cast<Object?>());
      final expectedBarcodes = expected.barcodes.toSet();
      final actualBarcodes = actual.barcodes.toSet();
      // 既有商品的 apply 以空白文字代表「不改」，且不會清空條碼；核對時只檢查伺服器可寫入的值。
      bool textMatches(String wanted, String received) => wanted.trim().isEmpty || wanted == received;
      return actual.code.trim().toUpperCase() == expected.code.trim().toUpperCase() &&
          textMatches(expected.name, actual.name) &&
          textMatches(expected.model, actual.model) &&
          textMatches(expected.keywords, actual.keywords) &&
          textMatches(expected.brandName, actual.brandName) &&
          textMatches(expected.stockZone, actual.stockZone) &&
          textMatches(expected.location, actual.location) &&
          actual.systemQty == expected.systemQty &&
          actual.cost == expected.cost &&
          actual.price == expected.price &&
          actual.minPrice == expected.minPrice &&
          actual.shopeeListed == expected.shopeeListed &&
          actual.rutenListed == expected.rutenListed &&
          textMatches(expected.status, actual.status) &&
          (expectedBarcodes.isEmpty || expectedBarcodes.difference(actualBarcodes).isEmpty) &&
          textMatches(expected.note, actual.note) &&
          textMatches(expected.buyUrl, actual.buyUrl) &&
          expected.photos.every(actual.photos.contains) &&
          (expected.priceHistory.isEmpty || actual.priceHistory == expected.priceHistory) &&
          actual.lastCountedQty == expected.lastCountedQty &&
          actual.lastCountedAt == expected.lastCountedAt &&
          expected.barcodeSources.entries.every((entry) => actual.barcodeSources[entry.key] == entry.value);
    } catch (_) {}
    return false;
  }

  void _upsertLocal(StockItem item) {
    final index = items.indexWhere((entry) => entry.id.isNotEmpty ? entry.id == item.id : entry.code == item.code);
    setState(() {
      if (index >= 0) {
        items[index] = item;
      } else {
        items.insert(0, item);
      }
      // 新商品、改過的資料、還沒上傳的照片都算「待上傳」
      pendingCount = computeItemDiffs(items, baseline).length;
    });
    _saveLocal();
  }

  /// 檢查有沒有新版：有就下載 APK，跳出安裝畫面（同一把金鑰覆蓋，資料不會不見）
  Future<void> _checkUpdate() async {
    if (busy) return;
    setState(() => notice = '正在檢查新版本…');
    try {
      final result = await callMobile({'action': 'appVersion'});
      if (result['ok'] != true) throw StateError('${result['error'] ?? '查不到版本資訊'}');
      final latest = '${result['version'] ?? ''}'.trim();
      final url = '${result['url'] ?? ''}'.trim();
      final notes = '${result['notes'] ?? ''}'.trim();
      if (latest.isEmpty || url.isEmpty) {
        if (mounted) setState(() => notice = '目前沒有新版本資訊。');
        return;
      }
      if (compareVersions(latest, appVersion) <= 0) {
        if (mounted) setState(() => notice = '已是最新版（$appVersion）。');
        return;
      }
      if (!mounted) return;
      setState(() => notice = '有新版本 $latest。');
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text('有新版本 $latest'),
          content: Text('目前版本 $appVersion。${notes.isEmpty ? '' : '\n\n$notes'}\n\n下載完會跳出安裝畫面，按「安裝」就更新；手機上的資料不會不見。'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('稍後')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('下載並安裝')),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      setState(() => notice = '正在下載 $latest…');
      await updateChannel.invokeMethod<String>('downloadAndInstall', {'url': url});
      if (mounted) setState(() => notice = '下載完成，請在跳出的畫面按「安裝」。');
    } catch (error) {
      final message = '$error';
      if (mounted) {
        setState(() => notice = message.contains('permission')
            ? '請開啟「允許安裝不明應用程式」後，再按一次檢查更新。'
            : '檢查更新失敗：$message');
      }
    }
  }

  Future<void> _loadCards() async {
    setState(() {
      cardsLoading = true;
      cardsNotice = '';
    });
    try {
      final result = await callMobile({'action': 'listCards'});
      if (result['ok'] != true) throw StateError('${result['error'] ?? '讀取失敗'}');
      final list = ((result['cards'] as List?) ?? <dynamic>[])
          .map((row) => SelectionCard.fromMap(Map<String, dynamic>.from(row as Map)))
          .toList();
      if (!mounted) return;
      setState(() {
        cards = list;
        cardsNotice = list.isEmpty ? '目前沒有需要填卡的新商品。' : '';
      });
    } catch (error) {
      if (mounted) setState(() => cardsNotice = '讀取資料卡失敗：$error');
    } finally {
      if (mounted) setState(() => cardsLoading = false);
    }
  }

  Future<void> _openCard(SelectionCard card) async {
    final updated = await Navigator.push<SelectionCard>(
      context,
      MaterialPageRoute(builder: (_) => SelectionCardEditor(card: card)),
    );
    if (updated == null || !mounted) return;
    final index = cards.indexWhere((one) => one.code == updated.code);
    setState(() {
      if (index >= 0) {
        cards[index] = updated;
      } else {
        cards.insert(0, updated);
      }
    });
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
          const Text('已經有這個商品（含同一商品跟別家店進貨、條碼不一樣），選「已建檔」把這組條碼加到那個商品上；真的沒建過，選「未建檔」現場拍照建檔。',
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
    final sourceController = TextEditingController();
    final answer = await showDialog<List<String>>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('加到既有商品'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('把條碼 $barcode 加到哪一個商品？', style: const TextStyle(fontSize: 13)),
          const SizedBox(height: 10),
          TextField(
            controller: controller,
            autofocus: true,
            decoration: const InputDecoration(hintText: '商品編號，例如 AMAHAD0631', border: OutlineInputBorder()),
            onSubmitted: (text) => Navigator.pop(dialogContext, [text.trim(), sourceController.text.trim()]),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: sourceController,
            decoration: const InputDecoration(hintText: '這組條碼的進貨店家（選填）', border: OutlineInputBorder()),
            onSubmitted: (text) => Navigator.pop(dialogContext, [controller.text.trim(), text.trim()]),
          ),
          const SizedBox(height: 6),
          const Text('也可以先到「商品」頁搜尋品名，記下編號再回來。同商品第二家進貨就指名原本那一筆的編號。',
              style: TextStyle(fontSize: 12, color: Colors.black54)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('取消')),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, [controller.text.trim(), sourceController.text.trim()]),
            child: const Text('綁定'),
          ),
        ],
      ),
    );
    controller.dispose();
    sourceController.dispose();
    if (answer == null) return;
    final code = answer.isNotEmpty ? answer[0] : '';
    final source = answer.length > 1 ? answer[1] : '';
    if (code.isEmpty || !mounted) return;
    setState(() {
      busy = true;
      notice = '正在把條碼綁到 $code…';
    });
    try {
      final result = await callMobile({'action': 'bindBarcode', 'code': code, 'barcode': barcode, 'source': source});
      if (result['ok'] != true) throw StateError('${result['error'] ?? '綁定失敗'}');
      final map = result['item'];
      if (map is Map) {
        final updated = StockItem.fromMap(Map<String, dynamic>.from(map));
        _upsertLocal(updated);
        if (mounted) {
          final where = source.isEmpty ? '' : '，來源店家 $source';
          setState(() => notice = '已把 $barcode 加到「${updated.name}」$where。');
        }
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
    setState(() => notice = '已把「${created.name}」（${created.code}）存到這支手機，採購價 ${fmtMoney(created.cost)}、售價 ${created.priceText}；'
        '按右上「上傳」才會同步到 CubeLV。');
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

  /// 目前連的是哪個資料庫：平台 · 商品庫；沒下載過就講還沒下載
  String get _databaseText => sourceDatabase.isEmpty ? sourcePlatform : '$sourcePlatform · $sourceDatabase';

  String get _loadedText {
    final time = loadedAt == null ? '尚未下載' : '下載於 ${fmtDateTime(loadedAt!)}';
    return '$_databaseText · ${items.length.toLocaleString()} 筆 · $time';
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
            key: const ValueKey('update-button'),
            onPressed: busy ? null : _checkUpdate,
            icon: const Icon(Icons.system_update),
            tooltip: '檢查更新',
          ),
          IconButton(
            key: const ValueKey('shot-settings-button'),
            onPressed: _shotSettings,
            icon: Icon(shotEnabled ? Icons.photo_camera_back : Icons.photo_camera_back_outlined),
            tooltip: '價格截圖自動上傳',
          ),
          Badge(
            isLabelVisible: pendingCount > 0,
            label: Text('$pendingCount'),
            child: IconButton(
              key: const ValueKey('upload-button'),
              onPressed: busy ? null : _openPriceAudit,
              icon: const Icon(Icons.fact_check_outlined),
              tooltip: '比對並上傳本次盤點',
            ),
          ),
          IconButton(
            key: const ValueKey('download-button'),
            onPressed: busy ? null : _download,
            icon: const Icon(Icons.download_for_offline_outlined),
            tooltip: '下載最新資料',
          ),
          IconButton(
            key: const ValueKey('app-logs-button'),
            onPressed: _openLogs,
            icon: const Icon(Icons.receipt_long_outlined),
            tooltip: '運行與錯誤日誌',
          ),
        ],
      ),
      body: SafeArea(child: IndexedStack(index: _currentTab, children: [_scanPage(), _productsPage(), _cardsPage()])),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _currentTab,
        onDestinationSelected: (index) {
          setState(() => _currentTab = index);
          if (index == 2) _loadCards();
        },
        destinations: const [
          NavigationDestination(icon: Icon(Icons.qr_code_scanner), label: '掃碼'),
          NavigationDestination(icon: Icon(Icons.inventory_2_outlined), label: '商品'),
          NavigationDestination(icon: Icon(Icons.assignment_outlined), label: '資料卡'),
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
            const Text('先從 CubeLV 下載商品資料，之後掃到商品看採購價、當場改；新商品和照片都先存在這支手機，改完看清單、按上傳才一次同步。', textAlign: TextAlign.center),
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

  /// 一開 App 就看得到「這支手機現在對應哪個資料庫、資料是哪個時候的」
  Widget _databaseCard() => Card(
        key: const ValueKey('database-card'),
        child: ListTile(
          leading: const Icon(Icons.cloud_done_outlined, color: brand),
          title: Text(_databaseText, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(
            '${items.length.toLocaleString()} 筆商品'
            '${loadedAt == null ? '' : ' · 下載於 ${fmtDateTime(loadedAt!)}'}'
            '${pendingCount > 0 ? ' · 待上傳 $pendingCount 筆' : ' · 已全部上傳'}'
            '${sourceGeneratedAt == null ? '' : '\n雲端產出資料時間 ${fmtDateTime(sourceGeneratedAt!)}'}',
            style: const TextStyle(fontSize: 12),
          ),
          isThreeLine: sourceGeneratedAt != null,
          trailing: IconButton(
            key: const ValueKey('database-refresh'),
            onPressed: busy ? null : _download,
            icon: const Icon(Icons.refresh),
            tooltip: '重新下載最新資料',
          ),
        ),
      );

  Widget _scanPage() => ListView(padding: const EdgeInsets.all(16), children: [
        _noticeCard(),
        const SizedBox(height: 12),
        _databaseCard(),
        const SizedBox(height: 8),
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
            subtitle: const Text('會先問你「已建檔／未建檔」；未建檔就現場拍照、填品名和採購價，先存在這支手機，按右上「上傳」才一次同步到 CubeLV。'),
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
                leading: item.photos.isNotEmpty
                    ? ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.network(item.photos.first, width: 46, height: 46, fit: BoxFit.cover,
                            errorBuilder: (context, error, stack) => const Icon(Icons.image_not_supported_outlined)),
                      )
                    : item.photosLocal.isEmpty
                        ? null
                        : ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.file(File(item.photosLocal.first), width: 46, height: 46, fit: BoxFit.cover,
                                errorBuilder: (context, error, stack) => const Icon(Icons.image_outlined)),
                          ),
                title: Text(item.name.isEmpty ? '(未填品名)' : item.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: Text('${item.code} · ${item.location.isEmpty ? '未填庫位' : item.location}${_barcodeSummary(item)}'),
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

  Widget _cardsPage() {
    final pending = cards.where((one) => !one.done).length;
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 6, 2),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('選品資料卡', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              Text(
                cards.isEmpty ? '手機上傳的新商品，在這裡一件一件填。' : '共 ${cards.length} 筆，還沒填完 $pending 筆；6 項填齊就完成。',
                style: const TextStyle(fontSize: 12, color: Colors.black54),
              ),
            ]),
          ),
          IconButton(
            key: const ValueKey('cards-refresh'),
            onPressed: cardsLoading ? null : _loadCards,
            icon: const Icon(Icons.refresh),
            tooltip: '重新整理',
          ),
        ]),
      ),
      if (cardsNotice.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: Align(alignment: Alignment.centerLeft, child: Text(cardsNotice, style: const TextStyle(color: Colors.black54))),
        ),
      Expanded(
        child: cardsLoading && cards.isEmpty
            ? const Center(child: CircularProgressIndicator())
            : cards.isEmpty
                ? ListView(padding: const EdgeInsets.all(18), children: [
                    const SizedBox(height: 50),
                    const Icon(Icons.assignment_outlined, size: 54, color: brand),
                    const SizedBox(height: 12),
                    const Text('還沒有需要填卡的新商品', textAlign: TextAlign.center, style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    const Text('用相機掃碼或現場建檔新增商品後，會出現在這裡；按右上角重新整理。', textAlign: TextAlign.center, style: TextStyle(color: Colors.black54)),
                  ])
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                    itemCount: cards.length,
                    itemBuilder: (context, index) {
                      final card = cards[index];
                      return Card(
                        margin: const EdgeInsets.symmetric(vertical: 4),
                        child: ListTile(
                          leading: SizedBox(width: 44, height: 44, child: _cardLeading(card)),
                          title: Text(card.name.isEmpty ? '(未填品名)' : card.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                          subtitle: Text('${card.code} · 已填 ${card.filledCount}/6${card.done ? ' · 完成 ${fmtDateTime(card.doneAt)}' : ''}'),
                          trailing: card.done ? const Icon(Icons.check_circle, color: brand) : const Icon(Icons.chevron_right),
                          onTap: () => _openCard(card),
                        ),
                      );
                    },
                  ),
      ),
    ]);
  }

  Widget _cardLeading(SelectionCard card) {
    if (card.photos.isEmpty) {
      return CircleAvatar(
        backgroundColor: card.done ? const Color(0x2627685E) : const Color(0xFFE8ECEB),
        child: Text('${card.filledCount}', style: TextStyle(fontWeight: FontWeight.bold, color: card.done ? brand : Colors.black54)),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Image.network(
        card.photos.first,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stack) => const Icon(Icons.image_not_supported_outlined),
      ),
    );
  }

  /// 卡片上的條碼摘要：幾組條碼，來源店家各是哪幾家
  String _barcodeSummary(StockItem item) {
    if (item.barcodes.isEmpty) return ' · 無條碼';
    final shops = item.barcodeSources.values.toSet().where((one) => one.trim().isNotEmpty).toList();
    final shopText = shops.isEmpty ? '' : '（${shops.join('、')}）';
    return ' · ${item.barcodes.length} 組條碼$shopText';
  }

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
            subtitle: Text('${group.items[index].code}'
                '${group.items[index].location.isEmpty ? '' : ' · ${group.items[index].location}'}'
                '${_barcodeSummary(group.items[index])}'),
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

  /// 上傳前問一次：新商品要不要先填入選品資料卡六項預設值（其餘到資料卡分頁補齊）
  Future<void> _confirmUpload() async {
    final codes = Set<String>.from(selected);
    final newOnes = widget.diffs.where((entry) => entry.isNew && codes.contains(entry.code)).length;
    var prefill = false;
    final go = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('上傳前確認'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(newOnes > 0 ? '這次有 $newOnes 筆新商品。' : '這次沒有新商品，只會更新既有資料。'),
              if (newOnes > 0) ...[
                const SizedBox(height: 10),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: prefill,
                  onChanged: (value) => setDialogState(() => prefill = value),
                  title: const Text('先填入商品資料卡六項預設值'),
                  subtitle: const Text(
                    '價格區間、規格、供應商、網址、痛點賣點先從檔案帶入，分類等缺的之後到「選品資料卡」分頁補齊；'
                    '六項都填齊按儲存後，會自動在 TickTick 順暄清單建立 AI 新增商品資料卡。',
                  ),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('確認並上傳')),
          ],
        ),
      ),
    );
    if (go != true || !mounted) return;
    Navigator.pop(context, {'codes': codes, 'prefillCard': prefill});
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
                  onPressed: selected.isEmpty ? null : _confirmUpload,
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
                    const Text('新商品，上傳時才建檔，照片一起送上去。', style: TextStyle(fontSize: 12, color: Colors.black54))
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
            if (item.photos.isNotEmpty || item.photosLocal.isNotEmpty) ...[
              const SizedBox(height: 10),
              SizedBox(
                height: 110,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: item.photos.length + item.photosLocal.length,
                  separatorBuilder: (context, index) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final isLocal = index >= item.photos.length;
                    final source = isLocal ? item.photosLocal[index - item.photos.length] : item.photos[index];
                    Widget picture(double size) => isLocal
                        ? Image.file(File(source), width: size, height: size, fit: BoxFit.cover,
                            errorBuilder: (context, error, stack) => SizedBox(width: size, height: size, child: const Icon(Icons.image_outlined)))
                        : Image.network(source, width: size, height: size, fit: BoxFit.cover,
                            errorBuilder: (context, error, stack) => SizedBox(width: size, height: size, child: const Icon(Icons.broken_image_outlined)));
                    return GestureDetector(
                      onTap: () => showDialog<void>(
                        context: context,
                        builder: (dialogContext) => Dialog(child: InteractiveViewer(child: picture(360))),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Stack(children: [
                          picture(110),
                          if (isLocal)
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: 0,
                              child: Container(
                                color: Colors.black54,
                                padding: const EdgeInsets.symmetric(vertical: 1),
                                child: const Text('手機', textAlign: TextAlign.center, style: TextStyle(fontSize: 10, color: Colors.white)),
                              ),
                            ),
                        ]),
                      ),
                    );
                  },
                ),
              ),
              if (item.photosLocal.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('其中 ${item.photosLocal.length} 張還在手機上，按右上「上傳」才同步到 CubeLV。',
                      style: const TextStyle(fontSize: 12, color: Colors.black54)),
                ),
            ],
            const SizedBox(height: 12),
            _detail('商品編號', item.code),
            _detail('型號', item.model),
            _detail('庫位', item.location),
            _detail('系統庫存', '${item.systemQty}'),
            _detail('條碼', item.barcodes.isEmpty
                ? '尚未綁定'
                : item.barcodes
                    .map((barcode) {
                      final source = item.barcodeSources[barcode];
                      return source == null || source.isEmpty ? barcode : '$barcode（$source）';
                    })
                    .join('、')),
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
  final TextEditingController _price = TextEditingController();
  final TextEditingController _source = TextEditingController();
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
    _price.dispose();
    _source.dispose();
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

  /// 從手機相簿挑照片，可以一次挑好幾張
  Future<void> _pickPhotos() async {
    try {
      final picked = await _picker.pickMultiImage(imageQuality: 70, maxWidth: 1600);
      if (picked.isNotEmpty && mounted) setState(() => _photos.addAll(picked));
    } catch (error) {
      if (mounted) setState(() => _status = '相簿打不開：$error');
    }
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) {
      setState(() => _status = '請填品名');
      return;
    }
    final cost = double.tryParse(_cost.text.trim()) ?? 0;
    final price = double.tryParse(_price.text.trim()) ?? 0;
    setState(() {
      _saving = true;
      _status = _photos.isEmpty ? '正在存到手機…' : '正在把 ${_photos.length} 張照片存到手機…';
    });
    try {
      // 先存在手機：照片複製進 App 的資料夾，等按右上「上傳」才一次同步到 CubeLV
      final localPhotos = await stashPhotos(_photos);
      final now = DateTime.now().millisecondsSinceEpoch;
      final barcode = widget.barcode.trim();
      final source = _source.text.trim();
      final created = StockItem(
        code: _nextCode,
        name: _name.text.trim(),
        model: _model.text.trim(),
        location: _location.text.trim(),
        note: _note.text.trim(),
        cost: cost,
        price: price,
        status: '待確認',
        barcodes: barcode.isEmpty ? const [] : [barcode],
        barcodeSources: {if (barcode.isNotEmpty && source.isNotEmpty) barcode: source},
        photosLocal: localPhotos,
        lastCountedQty: 0,
        lastCountedAt: now,
      );
      if (!mounted) return;
      Navigator.pop(context, created);
    } catch (error) {
      if (mounted) setState(() => _status = '存到手機失敗：$error');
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
          Row(children: [
            Expanded(
              child: TextField(
                controller: _cost,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                onChanged: (value) => setState(() {}),
                decoration: const InputDecoration(labelText: '採購價', border: OutlineInputBorder()),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _price,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                onChanged: (value) => setState(() {}),
                decoration: const InputDecoration(labelText: '售價（選填）', border: OutlineInputBorder()),
              ),
            ),
          ]),
          const SizedBox(height: 6),
          const Text('售價自己填，不會自動等於採購價。', style: TextStyle(fontSize: 12, color: Colors.black54)),
          const SizedBox(height: 10),
          TextField(
            controller: _source,
            decoration: const InputDecoration(labelText: '進貨店家（選填）', border: OutlineInputBorder(), helperText: '這個條碼是哪一家進的貨，之後同商品第二家進來也標得出來'),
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
            OutlinedButton.icon(onPressed: _saving ? null : _pickPhotos, icon: const Icon(Icons.photo_library_outlined), label: const Text('從相簿選')),
            const SizedBox(width: 8),
            OutlinedButton.icon(onPressed: _saving ? null : _takePhoto, icon: const Icon(Icons.photo_camera_outlined), label: const Text('拍照')),
          ]),
          const SizedBox(height: 8),
          if (_photos.isEmpty)
            const Text('建議至少放一張（相簿選或現場拍），之後在 CubeLV 商品頁就看得到。', style: TextStyle(fontSize: 12, color: Colors.black54))
          else ...[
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
            const SizedBox(height: 6),
            Text('${_photos.length} 張照片，建檔後先存在這支手機；按右上「上傳」才一次同步到 CubeLV。',
                style: const TextStyle(fontSize: 12, color: Colors.black54)),
          ],
          const SizedBox(height: 18),
          if (cost > 0 || _price.text.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                '建檔後：採購價 ${fmtMoney(cost)}、售價 ${_price.text.trim().isEmpty ? '未填' : fmtMoney(double.tryParse(_price.text.trim()) ?? 0)}',
                style: const TextStyle(fontWeight: FontWeight.w600, color: brand),
              ),
            ),
          const Text('建檔只會存在這支手機；回主畫面按右上「上傳」才一次同步到 CubeLV。',
              style: TextStyle(fontSize: 12, color: Colors.black54)),
          const SizedBox(height: 8),
          SizedBox(
            height: 54,
            child: FilledButton.icon(
              onPressed: _saving ? null : _save,
              icon: const Icon(Icons.save_outlined),
              label: Text(_saving ? '存到手機…' : '建檔（先存手機）'),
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
  late Map<String, String> barcodeSources;

  final ImagePicker _picker = ImagePicker();

  /// 這筆商品的照片：已經在 CubeLV 的網址＋還存在手機、按上傳才送的
  late List<String> photos;
  late List<String> photosLocal;
  final List<XFile> newPhotos = [];
  bool saving = false;
  String photoStatus = '';

  /// 採購價改了要不要一起動售價：預設不要，售價是售價、採購價是採購價
  bool syncPrice = false;

  Future<void> _takePhoto() async {
    try {
      final shot = await _picker.pickImage(source: ImageSource.camera, imageQuality: 70, maxWidth: 1600);
      if (shot != null && mounted) setState(() => newPhotos.add(shot));
    } catch (error) {
      if (mounted) setState(() => photoStatus = '相機打不開：$error');
    }
  }

  /// 從手機相簿挑照片，可以一次挑好幾張
  Future<void> _pickPhotos() async {
    try {
      final picked = await _picker.pickMultiImage(imageQuality: 70, maxWidth: 1600);
      if (picked.isNotEmpty && mounted) setState(() => newPhotos.addAll(picked));
    } catch (error) {
      if (mounted) setState(() => photoStatus = '相簿打不開：$error');
    }
  }

  /// 進貨價錢盤點：勾了才會照同比例改售價；原本沒有售價時不自動填，避免兩欄變成同一個數字
  void _applyCostSync() {
    if (!syncPrice) return;
    final newCost = double.tryParse(fields['採購價']!.text.trim()) ?? 0;
    final baseCost = widget.item.cost;
    final basePrice = widget.item.price;
    if (basePrice <= 0 || baseCost <= 0) {
      setState(() {});
      return;
    }
    final double next;
    if (newCost == baseCost) {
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
    barcodeSources = {...item.barcodeSources};
    photos = [...item.photos];
    photosLocal = [...item.photosLocal];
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
            Row(children: [
              const Expanded(child: Text('商品照片', style: TextStyle(fontWeight: FontWeight.w600))),
              OutlinedButton.icon(onPressed: saving ? null : _pickPhotos, icon: const Icon(Icons.photo_library_outlined), label: const Text('從相簿選')),
              const SizedBox(width: 8),
              OutlinedButton.icon(onPressed: saving ? null : _takePhoto, icon: const Icon(Icons.photo_camera_outlined), label: const Text('拍照')),
            ]),
            const SizedBox(height: 8),
            if (photos.isEmpty && photosLocal.isEmpty && newPhotos.isEmpty)
              const Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: Text('還沒有照片，可以從相簿選或現場拍；照片先存在這支手機，按右上「上傳」才同步到 CubeLV。', style: TextStyle(fontSize: 12, color: Colors.black54)),
              )
            else
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final url in photos)
                    Stack(clipBehavior: Clip.none, children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.network(url, width: 84, height: 84, fit: BoxFit.cover,
                            errorBuilder: (context, error, stack) => const SizedBox(width: 84, height: 84, child: Icon(Icons.broken_image_outlined))),
                      ),
                      Positioned(
                        right: -6,
                        top: -6,
                        child: IconButton(
                          onPressed: saving ? null : () => setState(() => photos.remove(url)),
                          icon: const Icon(Icons.cancel, size: 22, color: Colors.black54),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                        ),
                      ),
                    ]),
                  for (final path in photosLocal)
                    Stack(clipBehavior: Clip.none, children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Stack(children: [
                          Image.file(File(path), width: 84, height: 84, fit: BoxFit.cover,
                              errorBuilder: (context, error, stack) => const SizedBox(width: 84, height: 84, child: Icon(Icons.image_outlined))),
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: Container(
                              color: Colors.black54,
                              padding: const EdgeInsets.symmetric(vertical: 1),
                              child: const Text('手機', textAlign: TextAlign.center, style: TextStyle(fontSize: 10, color: Colors.white)),
                            ),
                          ),
                        ]),
                      ),
                      Positioned(
                        right: -6,
                        top: -6,
                        child: IconButton(
                          onPressed: saving ? null : () => setState(() => photosLocal.remove(path)),
                          icon: const Icon(Icons.cancel, size: 22, color: Colors.black54),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                        ),
                      ),
                    ]),
                  for (final photo in newPhotos)
                    Stack(clipBehavior: Clip.none, children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.file(File(photo.path), width: 84, height: 84, fit: BoxFit.cover,
                            errorBuilder: (context, error, stack) => const SizedBox(width: 84, height: 84, child: Icon(Icons.image_outlined))),
                      ),
                      Positioned(
                        right: -6,
                        top: -6,
                        child: IconButton(
                          onPressed: saving ? null : () => setState(() => newPhotos.remove(photo)),
                          icon: const Icon(Icons.cancel, size: 22, color: Colors.black54),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                        ),
                      ),
                    ]),
                ]),
              ),
            if (photoStatus.isNotEmpty)
              Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(photoStatus, style: const TextStyle(fontSize: 12, color: Colors.black54))),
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
              const Expanded(child: Text('進貨來源條碼', style: TextStyle(fontWeight: FontWeight.w600))),
              TextButton.icon(onPressed: _addBarcode, icon: const Icon(Icons.qr_code_scanner), label: const Text('掃碼新增')),
            ]),
            const Text('同一個商品向兩家店進貨、有兩組條碼時，兩組都掃進來，各標一家店名；點條碼可以改來源。',
                style: TextStyle(fontSize: 12, color: Colors.black54)),
            const SizedBox(height: 6),
            if (barcodes.isEmpty)
              const Text('還沒綁條碼', style: TextStyle(color: Colors.black45))
            else
              Wrap(spacing: 6, runSpacing: 6, children: barcodes.map((barcode) {
                final source = barcodeSources[barcode];
                return InputChip(
                  label: Text(source == null || source.isEmpty ? barcode : '$barcode · $source'),
                  onPressed: () => _editBarcodeSource(barcode),
                  onDeleted: () => setState(() {
                    barcodes.remove(barcode);
                    barcodeSources.remove(barcode);
                  }),
                );
              }).toList()),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 52,
              child: FilledButton.icon(
                onPressed: saving ? null : _save,
                icon: const Icon(Icons.save),
                label: Text(saving ? '儲存中…' : '儲存到本機'),
              ),
            ),
          ]),
        ),
      );

  Future<void> _addBarcode() async {
    final code = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => const BarcodeScanPage()));
    if (code == null || code.isEmpty || !mounted) return;
    final added = !barcodes.contains(code);
    if (added) setState(() => barcodes.add(code));
    // 新掃進來的條碼順便問是哪一家店進的；不想填就跳過
    await _editBarcodeSource(code);
  }

  /// 設定這個條碼是哪一家進貨店家（掃碼頁、商品編輯頁共用）
  Future<void> _editBarcodeSource(String barcode) async {
    if (!mounted) return;
    final controller = TextEditingController(text: barcodeSources[barcode] ?? '');
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('進貨來源店家'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('條碼 $barcode', style: const TextStyle(fontSize: 13, fontFamily: 'monospace')),
          const SizedBox(height: 10),
          TextField(
            controller: controller,
            autofocus: true,
            decoration: const InputDecoration(hintText: '例如 泉友五金、蝦皮賣場 A', border: OutlineInputBorder()),
            onSubmitted: (text) => Navigator.pop(dialogContext, text.trim()),
          ),
          const SizedBox(height: 6),
          const Text('同一個商品跟兩家店進貨時，分別標上店家，掃到哪一組條碼都找得到這個商品。',
              style: TextStyle(fontSize: 12, color: Colors.black54)),
        ]),
        actions: [
          if ((barcodeSources[barcode] ?? '').isNotEmpty)
            TextButton(onPressed: () => Navigator.pop(dialogContext, ''), child: const Text('清除來源')),
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()), child: const Text('儲存')),
        ],
      ),
    );
    controller.dispose();
    if (value == null || !mounted) return;
    setState(() {
      if (value.isEmpty) {
        barcodeSources.remove(barcode);
      } else {
        barcodeSources[barcode] = value;
      }
    });
  }

  Future<void> _save() async {
    if (saving) return;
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
    setState(() {
      saving = true;
      photoStatus = newPhotos.isEmpty ? '' : '正在把 ${newPhotos.length} 張照片存到手機…';
    });
    final List<String> stashed;
    try {
      // 照片先存在手機，按右上「上傳」才一次送上去
      stashed = await stashPhotos(newPhotos);
    } catch (error) {
      if (mounted) {
        setState(() {
          saving = false;
          photoStatus = '照片存到手機失敗：$error';
        });
      }
      return;
    }
    final allPhotos = [...photos];
    final allLocalPhotos = [...photosLocal, ...stashed];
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
      barcodeSources: {
        for (final barcode in barcodes)
          if ((barcodeSources[barcode] ?? '').trim().isNotEmpty) barcode: barcodeSources[barcode]!.trim(),
      },
      note: fields['備註']!.text.trim(),
      buyUrl: item.buyUrl,
      buyPrice: item.buyPrice,
      buyPriceStatus: item.buyPriceStatus,
      buyPriceCheckedAt: item.buyPriceCheckedAt,
      photos: allPhotos,
      photosLocal: allLocalPhotos,
      priceHistory: history.take(50).toList(),
    );
    if (!mounted) return;
    setState(() => saving = false);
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
Map<String, String> _sourceMap(Object? value) {
  dynamic raw = value;
  if (raw is String) {
    if (raw.trim().isEmpty) return <String, String>{};
    try {
      raw = jsonDecode(raw);
    } catch (_) {
      return <String, String>{};
    }
  }
  if (raw is! Map) return <String, String>{};
  final out = <String, String>{};
  raw.forEach((key, val) {
    final k = '$key'.trim();
    final v = '$val'.trim();
    if (k.isNotEmpty && v.isNotEmpty) out[k] = v;
  });
  return out;
}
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


/// 填一張選品資料卡：6 項填齊就完成，之後會同步到 TickTick 的順暄清單
class SelectionCardEditor extends StatefulWidget {
  const SelectionCardEditor({super.key, required this.card});

  final SelectionCard card;

  @override
  State<SelectionCardEditor> createState() => _SelectionCardEditorState();
}

class _SelectionCardEditorState extends State<SelectionCardEditor> {
  late TextEditingController _category;
  late TextEditingController _priceRange;
  late TextEditingController _spec;
  late TextEditingController _supplier;
  late TextEditingController _url;
  late TextEditingController _sellingPoints;
  bool _saving = false;
  String _notice = '';

  @override
  void initState() {
    super.initState();
    final card = widget.card;
    _category = TextEditingController(text: card.category);
    _priceRange = TextEditingController(text: card.priceRange);
    _spec = TextEditingController(text: card.spec);
    _supplier = TextEditingController(text: card.supplier.isEmpty ? card.supplierSource : card.supplier);
    _url = TextEditingController(text: card.url);
    _sellingPoints = TextEditingController(text: card.sellingPoints);
  }

  @override
  void dispose() {
    _category.dispose();
    _priceRange.dispose();
    _spec.dispose();
    _supplier.dispose();
    _url.dispose();
    _sellingPoints.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _notice = '儲存中…';
    });
    try {
      final card = widget.card;
      final result = await callMobile({
        'action': 'saveCard',
        'code': card.code,
        'cardCategory': _category.text.trim(),
        'cardPriceRange': _priceRange.text.trim(),
        'cardSpec': _spec.text.trim(),
        'cardSupplier': _supplier.text.trim(),
        'cardUrl': _url.text.trim(),
        'cardSellingPoints': _sellingPoints.text.trim(),
      });
      if (result['ok'] != true) throw StateError('${result['error'] ?? '儲存失敗'}');
      card.category = _category.text.trim();
      card.priceRange = _priceRange.text.trim();
      card.spec = _spec.text.trim();
      card.supplier = _supplier.text.trim();
      card.url = _url.text.trim();
      card.sellingPoints = _sellingPoints.text.trim();
      card.doneAt = _int(result['cardDoneAt']);
      if (!mounted) return;
      if (card.doneAt > 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('六項已填齊：新商品會自動建立 TickTick 順暄的 AI 新增商品資料卡')),
        );
      }
      Navigator.pop(context, card);
    } catch (error) {
      if (mounted) setState(() => _notice = '儲存失敗：$error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _field(String label, TextEditingController controller, String hint, {int maxLines = 1}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: TextField(
          controller: controller,
          maxLines: maxLines,
          decoration: InputDecoration(labelText: label, hintText: hint, border: const OutlineInputBorder()),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final card = widget.card;
    return Scaffold(
      appBar: AppBar(
        title: Text(card.name.isEmpty ? '選品資料卡' : card.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Card(
            child: ListTile(
              leading: card.photos.isEmpty
                  ? null
                  : ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.network(card.photos.first, width: 52, height: 52, fit: BoxFit.cover,
                          errorBuilder: (context, error, stack) => const Icon(Icons.image_not_supported_outlined)),
                    ),
              title: Text(card.name.isEmpty ? '(未填品名)' : card.name),
              subtitle: Text('${card.code}${card.barcodes.isEmpty ? '' : ' · ${card.barcodes.first}'}'),
            ),
          ),
          const SizedBox(height: 10),
          _field('商品分類', _category, '例：蝦皮購物 居家生活 五金修繕 鉗子'),
          _field('市場價格區間', _priceRange, '例：99~150'),
          _field('核心規格', _spec, '型號、尺寸、材質'),
          _field('供應商資訊（可聯絡）', _supplier, '店家或窗口'),
          _field('參考網址', _url, '賣場或官網連結'),
          _field('痛點賣點', _sellingPoints, '客人的困擾、這品的賣點', maxLines: 4),
          const SizedBox(height: 6),
          if (_notice.isNotEmpty)
            Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(_notice, style: const TextStyle(color: Colors.black54))),
          SizedBox(
            height: 52,
            child: FilledButton.icon(
              onPressed: _saving ? null : _save,
              icon: Icon(_saving ? Icons.hourglass_top : Icons.check),
              label: Text(_saving ? '上傳中…' : '上傳卡片（6 項填齊就完成）'),
            ),
          ),
          const SizedBox(height: 16),
          const Text('品名和條碼來自商品檔；6 項都填好，這張卡就算完成，之後會同步到 TickTick 的順暄清單。',
              style: TextStyle(fontSize: 12, color: Colors.black54)),
        ]),
      ),
    );
  }
}
