import 'dart:convert';
import 'package:shopee_inventory_app/sheet_sync.dart';
import 'package:flutter/material.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis/sheets/v4.dart' as sheets;
import 'package:http/http.dart' as http;
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:shared_preferences/shared_preferences.dart';

const Color ink = Color(0xFF192126);
const Color brand = Color(0xFF27685E);
const String spreadsheetScope = 'https://www.googleapis.com/auth/spreadsheets';
const String googleClientId = String.fromEnvironment('GOOGLE_WEB_CLIENT_ID');
const String googleServerClientId = String.fromEnvironment('GOOGLE_SERVER_CLIENT_ID');

void main() => runApp(const ShopeeInventoryApp());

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
  });

  final String code;
  String name;
  String model;
  String keywords;
  String brandName;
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

  factory StockItem.fromMap(Map<String, dynamic> map) => StockItem(
        code: '${map['code'] ?? ''}',
        name: '${map['name'] ?? ''}',
        model: '${map['model'] ?? ''}',
        keywords: '${map['keywords'] ?? ''}',
        brandName: '${map['brand'] ?? ''}',
        location: '${map['location'] ?? ''}',
        systemQty: _int(map['systemQty']),
        cost: _double(map['cost']),
        price: _double(map['price']),
        minPrice: _double(map['minPrice']),
        shopeeListed: _bool(map['shopeeListed']),
        rutenListed: _bool(map['rutenListed']),
        status: '${map['status'] ?? '正常'}',
        barcodes: map['barcodes'] is List ? (map['barcodes'] as List).map((value) => '$value').toList() : <String>[],
        note: '${map['note'] ?? ''}',
      );

  factory StockItem.fromSheet(List<Object?> row) => StockItem(
        code: _cell(row, 0).trim(),
        name: _cell(row, 1),
        model: _cell(row, 2),
        keywords: _cell(row, 3),
        brandName: _cell(row, 4),
        location: _cell(row, 5),
        systemQty: _int(_cell(row, 6)),
        cost: _double(_cell(row, 7)),
        price: _double(_cell(row, 8)),
        minPrice: _double(_cell(row, 9)),
        shopeeListed: _bool(_cell(row, 10)),
        rutenListed: _bool(_cell(row, 11)),
        status: _cell(row, 12).isEmpty ? '正常' : _cell(row, 12),
        barcodes: _cell(row, 13).trim().isEmpty ? <String>[] : _cell(row, 13).split('|').map((value) => value.trim()).where((value) => value.isNotEmpty).toList(),
        note: _cell(row, 14),
      );

  List<Object?> toSheetRow() => [
        code,
        name,
        model,
        keywords,
        brandName,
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
      ];

  Map<String, dynamic> toJson() => {
        'code': code,
        'name': name,
        'model': model,
        'keywords': keywords,
        'brand': brandName,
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
      };
}

StockItem? findProduct(List<StockItem> items, String input) {
  final code = input.trim().toLowerCase();
  if (code.isEmpty) return null;
  for (final item in items) {
    if (item.code.toLowerCase() == code || item.barcodes.any((barcode) => barcode.toLowerCase() == code)) {
      return item;
    }
  }
  return null;
}

class SheetRecord {
  const SheetRecord(this.rowNumber, this.values);

  final int rowNumber;
  final List<Object?> values;
}

class InventoryHome extends StatefulWidget {
  const InventoryHome({super.key});

  @override
  State<InventoryHome> createState() => _InventoryHomeState();
}

class _InventoryHomeState extends State<InventoryHome> {
  final TextEditingController _sheetIdController = TextEditingController();
  final TextEditingController _searchController = TextEditingController();
  final GoogleSignIn _googleSignIn = GoogleSignIn.instance;
  GoogleSignInAccount? _googleUser;
  List<StockItem> items = [];
  String query = '';
  String notice = '請先下載商品總表，下載完成後即可使用掃碼與商品功能。';
  String? signedEmail;
  String? syncNotice;
  String sourceName = '尚未下載';
  int? loadedAt;
  bool busy = false;
  bool ready = false;

  @override
  void initState() {
    super.initState();
    _loadLocalMaster();
  }

  @override
  void dispose() {
    _sheetIdController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadLocalMaster() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('stock_items');
    final decoded = raw == null ? <StockItem>[] : (jsonDecode(raw) as List).map((row) => StockItem.fromMap(Map<String, dynamic>.from(row))).where((item) => item.code.isNotEmpty).toList();
    _sheetIdController.text = prefs.getString('spreadsheet_id') ?? '';
    if (!mounted) return;
    setState(() {
      items = decoded;
      sourceName = prefs.getString('master_source') ?? (decoded.isEmpty ? '尚未下載' : 'Google 試算表');
      loadedAt = prefs.getInt('master_loaded_at');
      ready = decoded.isNotEmpty;
      notice = ready ? '已載入手機保存的 ${decoded.length.toLocaleString()} 筆商品；可離線查詢。' : '請先下載商品總表，下載完成後即可使用掃碼與商品功能。';
    });
  }

  Future<void> _loginGoogle() async {
    setState(() {
      busy = true;
      notice = '正在開啟 Google 登入…';
    });
    try {
      await _googleSignIn.initialize(
        clientId: googleClientId.isEmpty ? null : googleClientId,
        serverClientId: googleServerClientId.isEmpty ? null : googleServerClientId,
      );
      final account = await _googleSignIn.authenticate();
      if (!mounted) return;
      setState(() {
        _googleUser = account;
        signedEmail = account.email;
        notice = '已登入 ${account.email}。請填入商品主檔試算表 ID，再下載總表。';
      });
    } catch (error) {
      if (mounted) setState(() => notice = 'Google 登入尚未設定完成：$error');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<sheets.SheetsApi> _sheetsApi() async {
    final user = _googleUser;
    if (user == null) throw StateError('請先登入員工 Google 帳號');
    final authorization = await user.authorizationClient.authorizationForScopes([spreadsheetScope]) ??
        await user.authorizationClient.authorizeScopes([spreadsheetScope]);
    return sheets.SheetsApi(GoogleAuthClient({'Authorization': 'Bearer ${authorization.accessToken}'}));
  }

  String _spreadsheetId(String input) {
    final value = input.trim();
    final match = RegExp(r'/spreadsheets/d/([a-zA-Z0-9-_]+)').firstMatch(value);
    return match?.group(1) ?? value;
  }

  Future<List<SheetRecord>> _readSheetRows(sheets.SheetsApi api, String id, String title, {bool allowEmpty = false}) async {
    final result = await api.spreadsheets.values.get(id, '${quoteSheetTitle(title)}!A:O');
    final source = result.values ?? <List<Object?>>[];
    if (source.isEmpty) {
      if (allowEmpty) return <SheetRecord>[];
      throw StateError('雲端試算表沒有資料。');
    }
    validateStockHeader(source.first);
    final rows = <SheetRecord>[];
    final codes = <String>{};
    for (var sourceIndex = 1; sourceIndex < source.length; sourceIndex++) {
      final row = List<Object?>.from(source[sourceIndex]);
      while (row.length < stockMasterHeaders.length) row.add('');
      final values = row.take(stockMasterHeaders.length).toList();
      final code = '${values[0] ?? ''}'.trim();
      if (code.isEmpty) {
        if (values.any((value) => '${value ?? ''}'.trim().isNotEmpty)) {
          throw StateError('試算表第 ${sourceIndex + 1} 列有商品資料但商品編號空白，請先修正再同步。');
        }
        continue;
      }
      if (!codes.add(code)) throw StateError('雲端商品編號「$code」重複，為避免查錯商品已停止下載。');
      values[0] = code;
      rows.add(SheetRecord(sourceIndex + 1, values));
    }
    if (rows.isEmpty) throw StateError('試算表沒有可用商品資料列。');
    return rows;
  }

  String _rowSignature(List<Object?> row) => normalizeSheetRow(row).take(stockMasterHeaders.length).toList().toString();

  bool _sameItem(StockItem left, StockItem right) => _rowSignature(left.toSheetRow()) == _rowSignature(right.toSheetRow());

  Map<String, StockItem> _uniqueItems(Iterable<StockItem> source, String label) {
    final itemsByCode = <String, StockItem>{};
    for (final item in source) {
      final code = item.code.trim();
      if (code.isEmpty) continue;
      if (itemsByCode.containsKey(code)) throw StateError('$label商品編號「$code」重複，無法安全同步。');
      itemsByCode[code] = item;
    }
    return itemsByCode;
  }

  Future<void> _syncLocalChangesToCloud({bool showStatus = true}) async {
    if (_googleUser == null) throw StateError('請先使用 Google 帳號登入。');
    final prefs = await SharedPreferences.getInstance();
    final id = _spreadsheetId(prefs.getString('spreadsheet_id') ?? _sheetIdController.text);
    if (id.isEmpty) throw StateError('請先設定 Google 商品主檔網址或 ID。');
    final baselineByCode = _uniqueItems(_readItems(prefs.getString('stock_baseline')), '本機雲端基準的');
    if (baselineByCode.isEmpty) throw StateError('沒有雲端基準資料，請先下載商品主檔。');
    final localByCode = _uniqueItems(items, '手機');
    final localDeleted = baselineByCode.keys.where((code) => !localByCode.containsKey(code)).toList();
    if (localDeleted.isNotEmpty) {
      throw StateError('手機有 ${localDeleted.length} 筆既有商品被移除；目前不支援刪除同步，未變更雲端。');
    }
    final pending = items.where((item) {
      final baseline = baselineByCode[item.code];
      return baseline == null || !_sameItem(item, baseline);
    }).toList();
    if (pending.isEmpty) {
      if (showStatus && mounted) setState(() => syncNotice = '沒有待同步的手機修改。');
      return;
    }

    final api = await _sheetsApi();
    final metadata = await api.spreadsheets.get(id);
    final titles = metadata.sheets?.map((sheet) => sheet.properties?.title).whereType<String>().toList() ?? <String>[];
    if (titles.isEmpty) throw StateError('試算表內沒有工作表。');
    final title = titles.contains('商品主檔') ? '商品主檔' : titles.first;
    final cloudRecords = await _readSheetRows(api, id, title, allowEmpty: true);
    final cloudByCode = <String, SheetRecord>{
      for (final record in cloudRecords) '${record.values[0]}': record,
    };
    final writes = <({int rowNumber, String code, List<Object?> values})>[];
    final conflicts = <String>[];
    for (final local in pending) {
      final baseline = baselineByCode[local.code];
      final cloudRecord = cloudByCode[local.code];
      if (baseline == null) {
        throw StateError('「${local.code}」是手機新增商品；目前不支援新增同步，未變更雲端。');
      }
      if (cloudRecord == null) {
        throw StateError('「${local.code}」已從雲端移除但手機仍有修改，屬於刪除衝突；手機資料保留，未變更雲端。');
      }
      final merged = mergeStockRows(baseline.toSheetRow(), local.toSheetRow(), cloudRecord.values);
      if (merged.hasConflict) {
        conflicts.add('${local.code}（${merged.conflictColumns.map((column) => stockMasterHeaders[column]).join('、')}）');
      } else if (!sameSheetRow(merged.values, cloudRecord.values)) {
        writes.add((rowNumber: cloudRecord.rowNumber, code: local.code, values: merged.values));
      }
    }
    if (conflicts.isNotEmpty) {
      throw StateError('手機與雲端同欄位皆有不同修改（${conflicts.take(5).join('、')}）；請先人工處理，未回寫任何列。');
    }

    // Confirm each row still contains the expected product code immediately before writing.
    final prewriteRecords = await _readSheetRows(api, id, title);
    final prewriteByCode = <String, SheetRecord>{
      for (final record in prewriteRecords) '${record.values[0]}': record,
    };
    for (final write in writes) {
      final current = prewriteByCode[write.code];
      final original = cloudByCode[write.code];
      if (current == null || current.rowNumber != write.rowNumber || original == null || !sameSheetRow(current.values, original.values)) {
        throw StateError('「${write.code}」所在列或內容在同步期間有變動，已停止回寫；請重新同步。');
      }
    }
    for (final write in writes) {
      await api.spreadsheets.values.update(
        sheets.ValueRange(values: [write.values]), id, stockRowRange(title, write.rowNumber), valueInputOption: 'RAW',
      );
    }

    // Re-read and verify every written row before accepting a new baseline.
    final verifiedRecords = await _readSheetRows(api, id, title);
    final verifiedByCode = <String, SheetRecord>{
      for (final record in verifiedRecords) '${record.values[0]}': record,
    };
    for (final write in writes) {
      final actual = verifiedByCode[write.code];
      if (actual == null || !sameSheetRow(write.values, actual.values)) {
        throw StateError('「${write.code}」回讀值與預期不一致；同步未核對完成，保留原同步基準。');
      }
    }
    final mergedByCode = <String, StockItem>{};
    final verifiedBaseline = <String, StockItem>{};
    for (final local in items) {
      final cloudRecord = verifiedByCode[local.code];
      if (cloudRecord == null) {
        throw StateError('「${local.code}」回讀時雲端已無此商品；同步未核對完成，保留原同步基準。');
      }
      final verifiedCloud = StockItem.fromSheet(cloudRecord.values);
      verifiedBaseline[local.code] = verifiedCloud;
      final oldBaseline = baselineByCode[local.code];
      mergedByCode[local.code] = oldBaseline == null
          ? local
          : StockItem.fromSheet(mergeStockRows(oldBaseline.toSheetRow(), local.toSheetRow(), cloudRecord.values).values);
    }
    for (final record in verifiedRecords) {
      final cloud = StockItem.fromSheet(record.values);
      if (!mergedByCode.containsKey(cloud.code)) {
        mergedByCode[cloud.code] = cloud;
        verifiedBaseline[cloud.code] = cloud;
      }
    }
    final mergedItems = mergedByCode.values.toList();
    await prefs.setString('stock_items', jsonEncode(mergedItems.map((item) => item.toJson()).toList()));
    await prefs.setString('stock_baseline', jsonEncode(verifiedBaseline.values.map((item) => item.toJson()).toList()));
    await prefs.setString('spreadsheet_id', id);
    await prefs.setString('master_source', 'Google 試算表');
    final now = DateTime.now().millisecondsSinceEpoch;
    await prefs.setInt('master_loaded_at', now);
    if (!mounted) return;
    setState(() {
      items = mergedItems;
      loadedAt = now;
      sourceName = 'Google 試算表';
      if (showStatus) syncNotice = '回寫 ${writes.length} 列，並讀回雲端核對完成。';
    });
  }

  Future<void> _syncNow() async {
    setState(() { busy = true; syncNotice = null; notice = '正在回寫手機修改並讀回確認…'; });
    try {
      await _syncLocalChangesToCloud();
      if (mounted) setState(() => notice = '手機修改已同步並讀回核對。');
    } catch (error) {
      if (mounted) setState(() => notice = '雲端同步未完成，手機修改仍保留：$error');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  List<StockItem> _readItems(String? raw) => raw == null
      ? <StockItem>[]
      : (jsonDecode(raw) as List).map((row) => StockItem.fromMap(Map<String, dynamic>.from(row))).where((item) => item.code.isNotEmpty).toList();

  Future<bool> _downloadMaster() async {
    final id = _spreadsheetId(_sheetIdController.text);
    if (id.isEmpty) {
      setState(() => notice = '請先貼上商品主檔試算表 ID 或網址。');
      return false;
    }
    if (_googleUser == null) {
      setState(() => notice = '請先使用員工 Google 帳號登入。');
      return false;
    }
    if (ready) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('重新同步商品總表'),
          content: const Text('會比對雲端與上次同步基準，保留手機修改；若同一欄位雲端與手機同時改成不同內容，會提醒核對，不會靜默覆蓋。確定繼續嗎？'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('繼續同步')),
          ],
        ),
      );
      if (confirmed != true || !mounted) return false;
    }
    setState(() { busy = true; syncNotice = null; notice = '正在讀取並合併雲端商品…'; });
    try {
      final api = await _sheetsApi();
      final metadata = await api.spreadsheets.get(id);
      final titles = metadata.sheets?.map((sheet) => sheet.properties?.title).whereType<String>().toList() ?? <String>[];
      if (titles.isEmpty) throw StateError('試算表內沒有工作表。');
      final title = titles.contains('商品主檔') ? '商品主檔' : titles.first;
      final cloudRecords = await _readSheetRows(api, id, title);
      final cloudItems = cloudRecords.map((record) => StockItem.fromSheet(record.values)).toList();
      final prefs = await SharedPreferences.getInstance();
      final baselineByCode = _uniqueItems(_readItems(prefs.getString('stock_baseline')), '本機雲端基準的');
      final localByCode = _uniqueItems(items, '手機');
      final mergedItems = <String, StockItem>{};
      final conflicts = <String>[];
      final cloudByCode = <String, List<Object?>>{
        for (final record in cloudRecords) '${record.values[0]}': record.values,
      };
      final cloudCodes = cloudByCode.keys.toSet();
      for (final local in items) {
        final baseline = baselineByCode[local.code];
        if (baseline == null && !cloudCodes.contains(local.code)) {
          mergedItems[local.code] = local;
        } else if (baseline != null && !cloudCodes.contains(local.code)) {
          if (!_sameItem(local, baseline)) {
            conflicts.add('${local.code}（雲端已刪除、手機仍有修改）');
            mergedItems[local.code] = local;
          }
        }
      }
      for (final cloud in cloudItems) {
        final local = localByCode[cloud.code];
        final baseline = baselineByCode[cloud.code];
        if (local == null) {
          mergedItems[cloud.code] = cloud;
          continue;
        }
        if (baseline == null) {
          if (_sameItem(local, cloud)) {
            mergedItems[cloud.code] = cloud;
          } else {
            mergedItems[cloud.code] = local;
            conflicts.add('${cloud.code}（首次同步無基準，手機與雲端不同）');
          }
          continue;
        }
        if (_sameItem(local, baseline)) {
          mergedItems[cloud.code] = cloud;
          continue;
        }
        final merged = mergeStockRows(baseline.toSheetRow(), local.toSheetRow(), cloud.toSheetRow());
        mergedItems[cloud.code] = StockItem.fromSheet(merged.values);
        if (merged.hasConflict) conflicts.add('${cloud.code}（${merged.conflictColumns.map((column) => stockMasterHeaders[column]).join('、')}）');
      }
      final finalItems = mergedItems.values.toList();
      final nextBaseline = <String, StockItem>{};
      for (final cloud in cloudItems) {
        final local = localByCode[cloud.code];
        final baseline = baselineByCode[cloud.code];
        final hasConflict = local != null && (baseline == null
            ? !_sameItem(local, cloud)
            : mergeStockRows(baseline.toSheetRow(), local.toSheetRow(), cloud.toSheetRow()).hasConflict);
        if (hasConflict) {
          if (baseline != null) nextBaseline[cloud.code] = baseline;
        } else {
          nextBaseline[cloud.code] = cloud;
        }
      }
      final now = DateTime.now().millisecondsSinceEpoch;
      await prefs.setString('stock_items', jsonEncode(finalItems.map((item) => item.toJson()).toList()));
      await prefs.setString('stock_baseline', jsonEncode(nextBaseline.values.map((item) => item.toJson()).toList()));
      await prefs.setString('spreadsheet_id', id);
      await prefs.setString('master_source', 'Google 試算表');
      await prefs.setInt('master_loaded_at', now);
      if (!mounted) return false;
      setState(() {
        items = finalItems;
        sourceName = 'Google 試算表';
        loadedAt = now;
        ready = finalItems.isNotEmpty;
        notice = '已同步雲端 ${cloudItems.length.toLocaleString()} 筆商品到手機。';
        if (conflicts.isNotEmpty) syncNotice = '${conflicts.length} 筆資料有衝突，已保留手機資料與原同步基準，未覆寫雲端：${conflicts.take(5).join('、')}';
      });
      return true;
    } catch (error) {
      if (mounted) setState(() => notice = '雲端下載／合併失敗，手機原有資料仍保留：$error');
      return false;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  List<StockItem> get filteredItems {
    final search = query.trim().toLowerCase();
    final filtered = items.where((item) {
      if (search.isEmpty) return true;
      return [item.name, item.code, item.model, item.keywords, item.brandName, item.location, ...item.barcodes].join(' ').toLowerCase().contains(search);
    }).toList();
    filtered.sort((left, right) => left.location.compareTo(right.location));
    return filtered;
  }

  Future<void> _scanBarcode() async {
    final code = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => const BarcodeScanPage()));
    if (code != null && mounted) await _findAndShow(code);
  }

  Future<void> _manualLookup() async {
    final controller = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('輸入條碼或商品編號'),
        content: TextField(
          key: const ValueKey('manual-lookup-field'),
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
    if (value != null && value.trim().isNotEmpty && mounted) await _findAndShow(value);
  }

  Future<void> _findAndShow(String input) async {
    final item = findProduct(items, input);
    if (item == null) {
      setState(() => notice = '查不到「$input」。請確認已下載的商品總表是否包含這個條碼或編號。');
      return;
    }
    setState(() => notice = '找到商品「${item.name}」。');
    await _showDetails(item);
  }

  Future<void> _showDetails(StockItem item) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => _ItemDetails(item: item),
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
    final index = items.indexWhere((entry) => entry.code == item.code);
    if (index < 0) return;
    items[index] = updated;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('stock_items', jsonEncode(items.map((entry) => entry.toJson()).toList()));
    if (!mounted) return;
    setState(() => notice = '已先將「${updated.name}」安全保存在手機，正在嘗試回寫雲端並讀回確認…');
    if (_googleUser == null) {
      setState(() => notice = '「${updated.name}」修改已保存在手機。請登入 Google 帳號後按「同步雲端並核對」回寫。');
      return;
    }
    try {
      await _syncLocalChangesToCloud(showStatus: false);
      if (mounted) setState(() => notice = '「${updated.name}」已回寫 Google 試算表並讀回核對。');
    } catch (error) {
      if (mounted) setState(() => notice = '「${updated.name}」修改已保存在手機，但雲端回寫未確認；可按「同步雲端並核對」重試。原因：$error');
    }
  }

  Future<void> _uploadLocalMaster() async {
    final id = _spreadsheetId(_sheetIdController.text);
    if (id.isEmpty || _googleUser == null) {
      setState(() => notice = '請先登入 Google 帳號並填入商品主檔試算表 ID。');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('上傳商品主檔到雲端'),
        content: Text('會將手機目前的 ${items.length.toLocaleString()} 筆商品寫進指定試算表並整份讀回比對；如果雲端有手機沒有的商品，會停止上傳以避免遺失資料。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('上傳並核對')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() { busy = true; syncNotice = null; notice = '正在上傳商品主檔並回讀核對…'; });
    try {
      final api = await _sheetsApi();
      final metadata = await api.spreadsheets.get(id);
      final titles = metadata.sheets?.map((sheet) => sheet.properties?.title).whereType<String>().toList() ?? <String>[];
      if (titles.isEmpty) throw StateError('試算表內沒有工作表。');
      final title = titles.contains('商品主檔') ? '商品主檔' : titles.first;
      final existingResult = await api.spreadsheets.values.get(id, '${quoteSheetTitle(title)}!A:O');
      final existing = existingResult.values ?? <List<Object?>>[];
      if (existing.isNotEmpty) {
        validateStockHeader(existing.first);
        final existingRecords = await _readSheetRows(api, id, title);
        if (existingRecords.isNotEmpty) {
          throw StateError('雲端已有 ${existingRecords.length} 筆商品。為避免整份上傳覆蓋雲端較新的修改，已停止；請改用「從雲端同步到手機」。');
        }
      } else if (items.isEmpty) {
        throw StateError('手機沒有商品資料，無法上傳空白商品主檔。');
      }
      final rows = <List<Object?>>[stockMasterHeaders, ...items.map((item) => item.toSheetRow())];
      final requiredRows = rows.length;
      final existingRowCount = metadata.sheets?.firstWhere((sheet) => sheet.properties?.title == title).properties?.gridProperties?.rowCount ?? requiredRows;
      final sheetId = metadata.sheets?.firstWhere((sheet) => sheet.properties?.title == title).properties?.sheetId;
      if (sheetId == null) throw StateError('試算表分頁缺少識別資料。');
      if (requiredRows > existingRowCount) {
        await api.spreadsheets.batchUpdate(
          sheets.BatchUpdateSpreadsheetRequest(requests: [
            sheets.Request(updateSheetProperties: sheets.UpdateSheetPropertiesRequest(
              properties: sheets.SheetProperties(sheetId: sheetId, gridProperties: sheets.GridProperties(rowCount: requiredRows, columnCount: stockMasterHeaders.length)),
              fields: 'gridProperties.rowCount,gridProperties.columnCount',
            )),
          ]),
          id,
        );
      }
      await api.spreadsheets.values.update(
        sheets.ValueRange(values: rows), id, '${quoteSheetTitle(title)}!A1:O$requiredRows', valueInputOption: 'RAW',
      );
      final verifiedResult = await api.spreadsheets.values.get(id, '${quoteSheetTitle(title)}!A1:O$requiredRows');
      final verified = verifiedResult.values ?? <List<Object?>>[];
      if (verified.length != rows.length) throw StateError('回讀列數 ${verified.length} 與送出列數 ${rows.length} 不一致。');
      for (var index = 0; index < rows.length; index++) {
        if (!sameSheetRow(rows[index], verified[index])) throw StateError('第 $index 列回讀值與上傳內容不一致。');
      }
      final cloudItems = items.map((item) => StockItem.fromSheet(item.toSheetRow())).toList();
      final now = DateTime.now().millisecondsSinceEpoch;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('stock_baseline', jsonEncode(cloudItems.map((item) => item.toJson()).toList()));
      await prefs.setString('stock_items', jsonEncode(cloudItems.map((item) => item.toJson()).toList()));
      await prefs.setString('spreadsheet_id', id);
      await prefs.setString('master_source', 'Google 試算表');
      await prefs.setInt('master_loaded_at', now);
      if (!mounted) return;
      setState(() {
        items = cloudItems;
        sourceName = 'Google 試算表';
        loadedAt = now;
        notice = '已上傳並讀回核對 ${cloudItems.length.toLocaleString()} 筆商品到「$title」。';
      });
    } catch (error) {
      if (mounted) setState(() => notice = '上傳未完成，手機資料保留：$error');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String get _loadedText {
    final time = loadedAt == null ? '時間不明' : DateTime.fromMillisecondsSinceEpoch(loadedAt!).toLocal().toString().substring(0, 16);
    return '$sourceName · ${items.length.toLocaleString()} 筆 · $time';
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
            key: const ValueKey('refresh-master-button'),
            onPressed: busy ? null : _showMasterRefresh,
            icon: const Icon(Icons.download_for_offline_outlined),
            tooltip: '更新商品總表',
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

  int _currentTab = 0;

  Widget _setupPage() => Scaffold(
        appBar: AppBar(title: const Text('蝦皮商品盤點')),
        body: SafeArea(
          child: ListView(padding: const EdgeInsets.all(18), children: [
            const SizedBox(height: 20),
            const Icon(Icons.inventory_2_outlined, size: 56, color: brand),
            const SizedBox(height: 14),
            const Text('先下載商品總表', textAlign: TextAlign.center, style: TextStyle(fontSize: 23, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            const Text('總表下載並保存在手機後，就能使用掃碼與商品功能；下載後可離線查詢。', textAlign: TextAlign.center),
            const SizedBox(height: 20),
            _noticeCard(),
            const SizedBox(height: 14),
            Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('Google 試算表', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              const Text('使用員工自己的 Google 帳號登入，貼上商品主檔試算表網址或 ID，再下載完整商品資料。'),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: busy ? null : _loginGoogle,
                icon: const Icon(Icons.login),
                label: Text(signedEmail == null ? '使用 Google 帳號登入' : '已登入 $signedEmail'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _sheetIdController,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(labelText: '商品主檔試算表網址或 ID', border: OutlineInputBorder(), prefixIcon: Icon(Icons.link)),
              ),
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: busy ? null : _downloadMaster,
                icon: const Icon(Icons.download),
                label: Text(busy ? '下載中…' : '下載商品總表'),
              ),
            ]))),
            Card(color: const Color(0xFFE9F1EF), child: const Padding(padding: EdgeInsets.all(14), child: Text('若商品總表目前只在 CubeLV：先在 CubeLV「蝦皮商品盤點台」將商品主檔上傳到 Google 試算表，再把該試算表網址貼到這裡。手機 App 首版不會直接讀取 CubeLV 內部資料。'))),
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
          const Text('掃碼查商品', textAlign: TextAlign.center, style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          Text('查詢已下載的商品總表，共 ${items.length.toLocaleString()} 筆', textAlign: TextAlign.center, style: const TextStyle(color: Colors.black54)),
          const SizedBox(height: 16),
          SizedBox(height: 54, child: FilledButton.icon(onPressed: _scanBarcode, icon: const Icon(Icons.camera_alt_outlined), label: const Text('開啟相機掃碼'))),
          const SizedBox(height: 8),
          OutlinedButton.icon(key: const ValueKey('manual-lookup-button'), onPressed: _manualLookup, icon: const Icon(Icons.keyboard), label: const Text('手動輸入條碼或商品編號')),
          const SizedBox(height: 8),
          OutlinedButton.icon(onPressed: busy ? null : _syncNow, icon: const Icon(Icons.cloud_sync_outlined), label: const Text('同步雲端並核對')),
        ]))),
        const SizedBox(height: 10),
        Card(child: ListTile(leading: const Icon(Icons.offline_bolt_outlined), title: const Text('離線可用'), subtitle: const Text('查詢使用手機最近一次下載的商品；修改先保存於手機，有網路時會回寫 Google 試算表並讀回確認。'))),
      ]);

  Widget _productsPage() => Column(children: [
        Padding(padding: const EdgeInsets.fromLTRB(14, 12, 14, 8), child: TextField(
          key: const ValueKey('product-search-field'),
          controller: _searchController,
          decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: '搜尋品名、編號、條碼、型號、庫位', border: const OutlineInputBorder(), suffixIcon: query.isEmpty ? null : IconButton(onPressed: () { _searchController.clear(); setState(() => query = ''); }, icon: const Icon(Icons.close))),
          onChanged: (value) => setState(() => query = value),
        )),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4), child: Align(alignment: Alignment.centerLeft, child: Text('商品 ${filteredItems.length.toLocaleString()} 筆', style: const TextStyle(color: Colors.black54)))),
        Expanded(child: ListView.builder(
          itemCount: filteredItems.length,
          itemBuilder: (context, index) {
            final item = filteredItems[index];
            return Card(margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4), child: ListTile(
              title: Text(item.name.isEmpty ? '(未填品名)' : item.name, maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: Text('${item.code} · ${item.location.isEmpty ? '未填庫位' : item.location}${item.barcodes.isEmpty ? ' · 無條碼' : ' · 有條碼'}'),
              trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [const Text('庫存', style: TextStyle(fontSize: 11, color: Colors.black54)), Text('${item.systemQty}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold))]),
              onTap: () => _showDetails(item),
            ));
          },
        )),
      ]);

  Future<void> _showMasterRefresh() async {
    final prefs = await SharedPreferences.getInstance();
    _sheetIdController.text = prefs.getString('spreadsheet_id') ?? '';
    if (!mounted) return;
    await showModalBottomSheet<void>(context: context, isScrollControlled: true, useSafeArea: true, builder: (context) => Padding(
      padding: EdgeInsets.fromLTRB(16, 20, 16, MediaQuery.of(context).viewInsets.bottom + 20),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('更新商品總表', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        Text(_loadedText, style: const TextStyle(color: Colors.black54)),
        const SizedBox(height: 12),
        if (signedEmail == null) OutlinedButton.icon(onPressed: busy ? null : _loginGoogle, icon: const Icon(Icons.login), label: const Text('使用 Google 帳號登入')),
        TextField(controller: _sheetIdController, decoration: const InputDecoration(labelText: '商品主檔試算表網址或 ID', border: OutlineInputBorder())),
        const SizedBox(height: 10),
        FilledButton.icon(onPressed: busy ? null : () { Navigator.pop(context); _downloadMaster(); }, icon: const Icon(Icons.download), label: const Text('從雲端同步到手機')),
        const SizedBox(height: 8),
        OutlinedButton.icon(onPressed: busy ? null : () { Navigator.pop(context); _uploadLocalMaster(); }, icon: const Icon(Icons.cloud_upload_outlined), label: const Text('上傳商品主檔並核對')),
      ]),
    ));
  }

  Widget _noticeCard() => Column(children: [
    Card(color: const Color(0xFFE9F1EF), child: Padding(padding: const EdgeInsets.all(12), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [const Icon(Icons.info_outline, size: 18, color: brand), const SizedBox(width: 8), Expanded(child: Text(notice)), if (busy) const Padding(padding: EdgeInsets.only(left: 8), child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)))]))),
    if (syncNotice != null) Card(color: const Color(0xFFFFF4DB), child: Padding(padding: const EdgeInsets.all(12), child: Text(syncNotice!))),
  ]);

}

class _ItemDetails extends StatelessWidget {
  const _ItemDetails({required this.item});
  final StockItem item;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 24),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(item.name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          const SizedBox(height: 12),
          _detail('商品編號', item.code),
          _detail('型號', item.model),
          _detail('庫位', item.location),
          _detail('系統庫存', '${item.systemQty}'),
          _detail('條碼', item.barcodes.isEmpty ? '尚未綁定' : item.barcodes.join('、')),
          _detail('售價', item.price == 0 ? '未填' : item.price.toStringAsFixed(item.price % 1 == 0 ? 0 : 2)),
          _detail('狀態', item.status),
          if (item.note.isNotEmpty) _detail('備註', item.note),
          const SizedBox(height: 12),
          FilledButton.icon(onPressed: () => Navigator.pop(context, 'edit'), icon: const Icon(Icons.edit_outlined), label: const Text('查看／修改商品')),
        ]),
      );

  Widget _detail(String label, String value) => Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [SizedBox(width: 82, child: Text(label, style: const TextStyle(color: Colors.black54))), Expanded(child: Text(value.isEmpty ? '未填' : value))]));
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
        child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [const Expanded(child: Text('修正商品資料', style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold))), IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close))]),
          Padding(padding: const EdgeInsets.only(bottom: 10), child: TextFormField(initialValue: widget.item.code, readOnly: true, decoration: const InputDecoration(labelText: '商品編號', border: OutlineInputBorder(), isDense: true))),
          ...fields.entries.map((entry) => Padding(padding: const EdgeInsets.only(bottom: 10), child: TextField(controller: entry.value, keyboardType: ['系統庫存', '採購價', '售價', '最低售價'].contains(entry.key) ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.text, decoration: InputDecoration(labelText: entry.key, border: const OutlineInputBorder(), isDense: true)))),
          DropdownButtonFormField<String>(initialValue: ['正常', '待確認', '已下架'].contains(status) ? status : '正常', decoration: const InputDecoration(labelText: '狀態', border: OutlineInputBorder()), items: const ['正常', '待確認', '已下架'].map((value) => DropdownMenuItem(value: value, child: Text(value))).toList(), onChanged: (value) => setState(() => status = value ?? status)),
          SwitchListTile(title: const Text('蝦皮有上架'), value: shopee, onChanged: (value) => setState(() => shopee = value), contentPadding: EdgeInsets.zero),
          SwitchListTile(title: const Text('露天有上架'), value: ruten, onChanged: (value) => setState(() => ruten = value), contentPadding: EdgeInsets.zero),
          Row(children: [const Expanded(child: Text('已綁定條碼')), TextButton.icon(onPressed: _addBarcode, icon: const Icon(Icons.qr_code_scanner), label: const Text('掃碼新增'))]),
          Wrap(spacing: 6, children: barcodes.map((barcode) => InputChip(label: Text(barcode), onDeleted: () => setState(() => barcodes.remove(barcode)))).toList()),
          const SizedBox(height: 12),
          SizedBox(width: double.infinity, height: 52, child: FilledButton.icon(onPressed: _save, icon: const Icon(Icons.save), label: const Text('儲存到本機'))),
        ])),
      );

  Future<void> _addBarcode() async {
    final code = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => const BarcodeScanPage()));
    if (code != null && code.isNotEmpty && mounted) setState(() { if (!barcodes.contains(code)) barcodes.add(code); });
  }

  void _save() {
    final changed = StockItem(
      code: widget.item.code,
      name: fields['品名']!.text.trim(),
      model: fields['型號']!.text.trim(),
      keywords: fields['關鍵詞']!.text.trim(),
      brandName: fields['廠牌']!.text.trim(),
      location: fields['庫存位置']!.text.trim(),
      systemQty: int.tryParse(fields['系統庫存']!.text) ?? 0,
      cost: double.tryParse(fields['採購價']!.text) ?? 0,
      price: double.tryParse(fields['售價']!.text) ?? 0,
      minPrice: double.tryParse(fields['最低售價']!.text) ?? 0,
      shopeeListed: shopee,
      rutenListed: ruten,
      status: status,
      barcodes: barcodes,
      note: fields['備註']!.text.trim(),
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
    final text = await showDialog<String>(context: context, builder: (dialogContext) => AlertDialog(
      title: const Text('手動輸入條碼／商品編號'),
      content: TextField(controller: controller, autofocus: true),
      actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('取消')), FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()), child: const Text('確認'))],
    ));
    controller.dispose();
    if (text != null && text.isNotEmpty && mounted) Navigator.pop(context, text);
  }
}

class GoogleAuthClient extends http.BaseClient {
  GoogleAuthClient(this.headers);
  final Map<String, String> headers;
  final http.Client _inner = http.Client();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    headers.forEach((key, value) => request.headers[key] = value);
    return _inner.send(request);
  }

  @override
  void close() {
    _inner.close();
    super.close();
  }
}

String _cell(List<Object?> row, int index) => index < row.length ? '${row[index] ?? ''}' : '';
int _int(Object? value) => int.tryParse('$value') ?? double.tryParse('$value')?.round() ?? 0;
double _double(Object? value) => double.tryParse('$value') ?? 0;
bool _bool(Object? value) => const ['true', '是', '1', 'yes', 'y'].contains('$value'.trim().toLowerCase());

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
