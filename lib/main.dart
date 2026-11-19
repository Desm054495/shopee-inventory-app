import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:excel/excel.dart' as xlsx;
import 'package:http/http.dart' as http;
import 'package:flutter/material.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis/sheets/v4.dart' as sheets;
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:shared_preferences/shared_preferences.dart';

const Color ink = Color(0xFF192126);
const Color brand = Color(0xFF27685E);
const String spreadsheetScope = 'https://www.googleapis.com/auth/spreadsheets';
const String googleClientId = String.fromEnvironment('GOOGLE_WEB_CLIENT_ID');
const String googleServerClientId = String.fromEnvironment('GOOGLE_SERVER_CLIENT_ID');
const List<String> sheetHeaders = [
  '商品編號', '品名', '型號', '關鍵詞', '廠牌', '庫存位置', '系統庫存',
  '採購價', '售價', '最低售價', '蝦皮上架', '露天上架', '狀態', '條碼', '備註'
];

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
  String code;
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

  factory StockItem.fromMap(Map<String, dynamic> m) => StockItem(
        code: '${m['code'] ?? ''}', name: '${m['name'] ?? ''}',
        model: '${m['model'] ?? ''}', keywords: '${m['keywords'] ?? ''}',
        brandName: '${m['brand'] ?? ''}', location: '${m['location'] ?? ''}',
        systemQty: _int(m['systemQty']), cost: _double(m['cost']),
        price: _double(m['price']), minPrice: _double(m['minPrice']),
        shopeeListed: _bool(m['shopeeListed']), rutenListed: _bool(m['rutenListed']),
        status: '${m['status'] ?? '正常'}',
        barcodes: (m['barcodes'] is List ? (m['barcodes'] as List).map((e) => '$e').toList() : <String>[]),
        note: '${m['note'] ?? ''}',
      );

  factory StockItem.fromSheet(List<Object?> row) => StockItem(
        code: _cell(row, 0), name: _cell(row, 1), model: _cell(row, 2),
        keywords: _cell(row, 3), brandName: _cell(row, 4), location: _cell(row, 5),
        systemQty: _int(_cell(row, 6)), cost: _double(_cell(row, 7)),
        price: _double(_cell(row, 8)), minPrice: _double(_cell(row, 9)),
        shopeeListed: _bool(_cell(row, 10)), rutenListed: _bool(_cell(row, 11)),
        status: _cell(row, 12).isEmpty ? '正常' : _cell(row, 12),
        barcodes: _cell(row, 13).isEmpty ? [] : _cell(row, 13).split('|'),
        note: _cell(row, 14),
      );

  List<Object?> toSheetRow() => [
        code, name, model, keywords, brandName, location, systemQty,
        cost, price, minPrice, shopeeListed ? '是' : '否', rutenListed ? '是' : '否',
        status, barcodes.join('|'), note,
      ];

  Map<String, dynamic> toJson() => {
        'code': code, 'name': name, 'model': model, 'keywords': keywords,
        'brand': brandName, 'location': location, 'systemQty': systemQty,
        'cost': cost, 'price': price, 'minPrice': minPrice,
        'shopeeListed': shopeeListed, 'rutenListed': rutenListed,
        'status': status, 'barcodes': barcodes, 'note': note,
      };
}

class ImportRow {
  ImportRow({required this.item, required this.source, required this.sourceName, this.countedQty, this.location});
  final StockItem item;
  final String source;
  final String sourceName;
  final int? countedQty;
  final String? location;
}

class InventoryHome extends StatefulWidget {
  const InventoryHome({super.key});
  @override
  State<InventoryHome> createState() => _InventoryHomeState();
}

class _InventoryHomeState extends State<InventoryHome> {
  int tab = 0;
  List<StockItem> items = [];
  List<ImportRow> pendingRows = [];
  List<StockItem> batch = [];
  String query = '';
  String? signedEmail;
  String notice = '先試用樣本資料；登入 Google 後即可連接共用試算表。';
  bool busy = false;
  late final GoogleSignIn googleSignIn;
  GoogleSignInAccount? googleUser;

  @override
  void initState() {
    super.initState();
    googleSignIn = GoogleSignIn.instance;
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('stock_items');
    if (raw != null) {
      final decoded = jsonDecode(raw) as List;
      items = decoded.map((e) => StockItem.fromMap(Map<String, dynamic>.from(e))).toList();
    } else {
      items = [
        StockItem(code: 'AMAHAD0631', name: '波頓六角扳手 8mm', model: 'H8-100', keywords: '扳手 六角 8mm', brandName: '波頓', location: 'A-3', systemQty: 12, cost: 45, price: 129, minPrice: 99, shopeeListed: true, rutenListed: true, barcodes: ['4710001234567']),
        StockItem(code: 'AMAHAD0772', name: '不鏽鋼掛勾 5 入', model: 'HK-5', keywords: '掛勾 不鏽鋼', location: 'UP-3-4', systemQty: 0, cost: 22, price: 79, minPrice: 69, shopeeListed: true, rutenListed: true),
        StockItem(code: 'PHYHAD2551', name: '樂司小鐵多用途收納籃（小）', model: '小', systemQty: 4, price: 198, status: '待確認'),
        StockItem(code: 'TAOHAD5457', name: '乾溼分離防水包 附提袋', model: '標準款', systemQty: 3, status: '待確認'),
      ];
      await _save();
    }
    if (mounted) setState(() {});
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('stock_items', jsonEncode(items.map((e) => e.toJson()).toList()));
  }

  List<StockItem> get filtered {
    final q = query.trim().toLowerCase();
    final out = items.where((item) => q.isEmpty || [item.name, item.code, item.model, item.keywords, item.location, ...item.barcodes].join(' ').toLowerCase().contains(q)).toList();
    out.sort((a, b) => a.location.compareTo(b.location));
    return out;
  }

  String? _error;
  Future<void> _loginGoogle() async {
    setState(() { busy = true; notice = '正在準備 Google 登入…'; });
    try {
      await googleSignIn.initialize(clientId: googleClientId.isEmpty ? null : googleClientId, serverClientId: googleServerClientId.isEmpty ? null : googleServerClientId);
      final account = await googleSignIn.authenticate();
      googleUser = account;
      signedEmail = account.email;
      if (googleClientId.isEmpty && Platform.isAndroid) {
        setState(() => notice = '已選取 ${account.email}。Android Google OAuth Client ID 尚未設定，請依專案 README 設定後重新登入。');
      } else {
        setState(() => notice = '已登入 ${account.email}；下一步授權試算表存取。');
      }
    } catch (e) {
      setState(() => notice = 'Google 登入尚未設定完成：${e.toString()}');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<sheets.SheetsApi> _sheetsApi() async {
    final user = googleUser;
    if (user == null) throw StateError('請先登入 Google 帳號');
    final authorization = await user.authorizationClient.authorizationForScopes([spreadsheetScope])
        ?? await user.authorizationClient.authorizeScopes([spreadsheetScope]);
    return sheets.SheetsApi(GoogleAuthClient({'Authorization': 'Bearer ${authorization.accessToken}'}));
  }

  Future<void> _importExcel() async {
    final result = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['xlsx', 'csv'], withData: true);
    if (result == null || result.files.isEmpty) return;
    final file = result.files.single;
    final bytes = file.bytes ?? await File(file.path!).readAsBytes();
    List<List<String>> table;
    if (file.extension?.toLowerCase() == 'xlsx') {
      final workbook = xlsx.Excel.decodeBytes(bytes);
      if (workbook.tables.isEmpty) { setState(() => notice = 'Excel 裡沒有工作表。'); return; }
      final sheet = workbook.tables.values.first;
      table = sheet.rows.map((row) => row.map((cell) => cell?.value?.toString() ?? '').toList()).toList();
    } else {
      final text = utf8.decode(bytes, allowMalformed: true);
      final lines = const LineSplitter().convert(text);
      table = lines.map(_csv).toList();
    }
    if (table.length < 2) { setState(() => notice = '檔案沒有資料列。'); return; }
    final header = table.first;
    final rows = <ImportRow>[];
    for (final cells in table.skip(1)) {
      if (cells.every((cell) => cell.trim().isEmpty)) continue;
      final map = <String, dynamic>{};
      for (var i = 0; i < header.length && i < cells.length; i++) { map[header[i].trim()] = cells[i]; }
      final code = '${map['商品編號'] ?? map['code'] ?? map['編號'] ?? ''}'.trim();
      if (code.isEmpty) continue;
      final item = StockItem(
        code: code, name: '${map['品名'] ?? map['name'] ?? ''}', model: '${map['型號'] ?? ''}',
        keywords: '${map['關鍵詞'] ?? ''}', brandName: '${map['廠牌'] ?? ''}',
        location: '${map['庫存位置'] ?? map['庫位'] ?? ''}',
        systemQty: _int(map['系統庫存'] ?? map['庫存'] ?? map['數量']),
        cost: _double(map['採購價']), price: _double(map['售價']), minPrice: _double(map['最低售價']),
        shopeeListed: _bool(map['蝦皮上架']), rutenListed: _bool(map['露天上架']),
        status: '${map['狀態'] ?? '正常'}', note: '${map['備註'] ?? ''}',
      );
      rows.add(ImportRow(item: item, source: file.extension?.toLowerCase() == 'xlsx' ? 'Excel' : 'CSV', sourceName: file.name, countedQty: _nullableInt(map['實盤數量'] ?? map['盤點數量']), location: item.location));
    }
    setState(() { pendingRows = rows; notice = '已讀 ${rows.length} 筆，先檢視差異再決定要不要套用。'; tab = 3; });
  }

  Future<void> _readSheet() async {
    final controller = TextEditingController();
    final prefs = await SharedPreferences.getInstance();
    final id = await showDialog<String>(context: context, builder: (context) => AlertDialog(
      title: const Text('讀取 Google 試算表'),
      content: TextField(controller: controller..text = prefs.getString('spreadsheet_id') ?? '', decoration: const InputDecoration(labelText: '試算表 ID')),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')), FilledButton(onPressed: () => Navigator.pop(context, controller.text.trim()), child: const Text('讀取'))],
    ));
    if (id == null || id.isEmpty) return;
    if (googleUser == null) { setState(() => notice = '先登入員工 Google 帳號。'); return; }
    setState(() { busy = true; notice = '讀取試算表…'; });
    try {
      // Google Sign-In has to be configured with Android/iOS OAuth client ids before this request can reach Sheets.
      final api = await _sheetsApi();
      final values = await api.spreadsheets.values.get(id, '商品主檔!A:O');
      final rows = values.values ?? [];
      final parsed = rows.skip(1).map((row) => StockItem.fromSheet(row)).where((item) => item.code.isNotEmpty).map((item) => ImportRow(item: item, source: 'Google 試算表', sourceName: id)).toList();
      setState(() { pendingRows = parsed; notice = '已讀取 ${parsed.length} 筆，請檢視差異後再套用。'; tab = 3; });
    } catch (e) {
      setState(() => notice = '讀取失敗：$e');
    } finally { if (mounted) setState(() => busy = false); }
  }

  Future<void> _uploadSheet() async {
    if (googleUser == null) { setState(() => notice = '先登入員工 Google 帳號。'); return; }
    final prefs = await SharedPreferences.getInstance();
    final controller = TextEditingController(text: prefs.getString('spreadsheet_id') ?? '');
    final id = await showDialog<String>(context: context, builder: (context) => AlertDialog(
      title: const Text('寫入 Google 試算表'),
      content: TextField(controller: controller, decoration: const InputDecoration(labelText: '商品主檔試算表 ID')),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')), FilledButton(onPressed: () => Navigator.pop(context, controller.text.trim()), child: const Text('同步'))],
    ));
    if (id == null || id.isEmpty) return;
    setState(() { busy = true; notice = '檢查雲端商品主檔…'; });
    try {
      final api = await _sheetsApi();
      final existing = await api.spreadsheets.values.get(id, '商品主檔!A:O');
      final oldRows = existing.values ?? [];
      final oldByCode = <String, List<Object?>>{};
      for (final row in oldRows.skip(1)) { if (row.isNotEmpty && '${row.first}'.trim().isNotEmpty) oldByCode['${row.first}'.trim().toUpperCase()] = row; }
      final merged = <List<Object?>>[sheetHeaders];
      for (final item in items) {
        final prior = oldByCode.remove(item.code.trim().toUpperCase());
        final row = item.toSheetRow();
        if (prior != null) {
          for (var col = 0; col < row.length && col < prior.length; col++) {
            if (prior[col] != null && '${prior[col]}'.trim().isNotEmpty) row[col] = prior[col];
          }
        }
        merged.add(row);
      }
      merged.addAll(oldByCode.values);
      final confirmed = await showDialog<bool>(context: context, builder: (dialogContext) => AlertDialog(
        title: const Text('確認合併到雲端'),
        content: Text('這次會用商品編號更新／新增 ${items.length} 筆本機商品，並保留雲端其他未匹配的資料列。既有欄位以雲端為準，避免蓋掉員工在表格做的修正。確定繼續？'),
        actions: [TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('取消')), FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('確認同步'))],
      ));
      if (confirmed != true) return;
      setState(() => notice = '同步商品主檔…');
      await api.spreadsheets.values.update(
        sheets.ValueRange(values: merged), id, '商品主檔!A:O', valueInputOption: 'USER_ENTERED',
      );
      setState(() => notice = '已同步商品主檔。更新使用商品編號比對，雲端欄位與多餘資料列都已保留。');
      await prefs.setString('spreadsheet_id', id);
    } catch (e) { setState(() => notice = '同步失敗：$e'); }
    finally { if (mounted) setState(() => busy = false); }
  }

  Future<void> _openEdit(StockItem item) async {
    final result = await showModalBottomSheet<StockItem>(
      context: context, isScrollControlled: true, useSafeArea: true,
      builder: (context) => ItemEditor(item: item),
    );
    if (result != null) {
      final index = items.indexWhere((e) => e.code == item.code);
      if (index >= 0) items[index] = result;
      await _save();
      if (mounted) setState(() => notice = '已儲存 ${result.name} 的修改。');
    }
  }

  Future<void> _scan({bool count = false}) async {
    final code = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => const BarcodeScanPage()));
    if (code == null || !mounted) return;
    final item = items.where((e) => e.barcodes.contains(code) || e.code.toLowerCase() == code.toLowerCase()).firstOrNull;
    if (item == null) {
      setState(() => notice = '掃到 $code，但商品庫找不到；請到商品頁查找或新增商品後綁定條碼。');
    } else if (count) {
      await _recordCount(item);
    } else {
      await _openEdit(item);
    }
  }


  Future<void> _recordCount(StockItem item) async {
    final c = TextEditingController(text: '${item.systemQty}');
    final qty = await showDialog<int>(context: context, builder: (context) => AlertDialog(
      title: Text('實盤：${item.name}'),
      content: TextField(controller: c, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: '系統庫存 ${item.systemQty}；輸入實際數量')),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')), FilledButton(onPressed: () => Navigator.pop(context, int.tryParse(c.text)), child: const Text('記一筆'))],
    ));
    if (qty == null) return;
    batch.removeWhere((e) => e.code == item.code);
    batch.add(StockItem.fromMap({...item.toJson(), 'systemQty': qty}));
    setState(() => notice = '已記 ${item.code}：系統 ${item.systemQty}，實盤 $qty，差 ${qty - item.systemQty}；目前是本機盤點草稿。');
  }

  Future<void> _applyImport() async {
    if (pendingRows.isEmpty) return;
    final existing = {for (final item in items) item.code.toUpperCase(): item};
    var added = 0, conflicts = 0;
    final updated = [...items];
    for (final row in pendingRows) {
      final old = existing[row.item.code.toUpperCase()];
      if (old == null) { updated.add(row.item); added++; continue; }
      final differs = old.name != row.item.name || old.location != row.item.location || old.systemQty != row.item.systemQty || old.price != row.item.price;
      if (differs) conflicts++;
    }
    final approve = await showDialog<bool>(context: context, builder: (dialogContext) => AlertDialog(
      title: const Text('確認套用匯入'),
      content: Text('來源：${pendingRows.first.source} · ${pendingRows.first.sourceName}\n新增 $added 筆 · 欄位有差異 $conflicts 筆\n選擇要套用的內容。'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('返回檢視')),
        OutlinedButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('只加新商品')),
        if (conflicts > 0) FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('繼續選擇')),
      ],
    ));
    if (approve != true) return;
    var mode = 'new';
    if (conflicts > 0) {
      final selected = await showDialog<String>(context: context, builder: (dialogContext) => AlertDialog(
        title: const Text('選擇更新方式'),
        content: Text('同編號有 $conflicts 筆欄位差異。可以保留原資料，或用這次來源更新不同欄位。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, 'new'), child: const Text('只加新商品')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, 'merge'), child: const Text('套用來源差異')),
        ],
      ));
      if (selected == null) return;
      mode = selected;
    }
    if (mode == 'merge') {
      final incoming = {for (final row in pendingRows) row.item.code.toUpperCase(): row};
      for (final old in updated) {
        final entry = incoming[old.code.toUpperCase()];
        if (entry == null) continue;
        final source = entry.item;
        if (source.name.isNotEmpty) old.name = source.name;
        if (source.model.isNotEmpty) old.model = source.model;
        if (source.keywords.isNotEmpty) old.keywords = source.keywords;
        if (source.brandName.isNotEmpty) old.brandName = source.brandName;
        if (source.location.isNotEmpty) old.location = source.location;
        if (entry.countedQty != null) old.systemQty = entry.countedQty!;
        else if (source.systemQty != 0) old.systemQty = source.systemQty;
        if (source.cost != 0) old.cost = source.cost;
        if (source.price != 0) old.price = source.price;
        if (source.minPrice != 0) old.minPrice = source.minPrice;
        if (source.note.isNotEmpty) old.note = source.note;
      }
    }
    if (!mounted) return;
    items = updated;
    await _save();
    setState(() { pendingRows.clear(); notice = mode == 'merge' ? '已套用來源差異並新增 $added 筆。' : '已新增 $added 筆；原有商品未被覆蓋。'; tab = 1; });
  }

  @override
  Widget build(BuildContext context) {
    final waiting = items.where((e) => e.status == '待確認').length;
    return Scaffold(
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('蝦皮商品盤點', style: TextStyle(fontWeight: FontWeight.w700)),
          Text(signedEmail ?? '內部試用 · 本機樣本資料', style: const TextStyle(fontSize: 12, color: Colors.black54)),
        ]),
        actions: [IconButton(onPressed: busy ? null : _loginGoogle, icon: const Icon(Icons.account_circle_outlined), tooltip: '員工 Google 登入')],
      ),
      body: SafeArea(child: IndexedStack(index: tab, children: [
        _home(waiting), _products(), _counts(), _imports(), _cloud(),
      ])),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (value) => setState(() => tab = value),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.qr_code_scanner), label: '掃碼'),
          NavigationDestination(icon: Icon(Icons.inventory_2_outlined), label: '商品'),
          NavigationDestination(icon: Icon(Icons.fact_check_outlined), label: '盤點'),
          NavigationDestination(icon: Icon(Icons.compare_arrows), label: '匯入比對'),
          NavigationDestination(icon: Icon(Icons.cloud_outlined), label: '雲端'),
        ],
      ),
    );
  }

  Widget _home(int waiting) => ListView(padding: const EdgeInsets.all(16), children: [
    _noticeCard(),
    const SizedBox(height: 12),
    Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('現場快速作業', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
      const SizedBox(height: 14),
      SizedBox(height: 58, width: double.infinity, child: FilledButton.icon(onPressed: _scan, icon: const Icon(Icons.qr_code_scanner), label: const Text('掃描商品條碼'))),
      const SizedBox(height: 8),
      SizedBox(height: 52, width: double.infinity, child: OutlinedButton.icon(onPressed: () => setState(() => tab = 2), icon: const Icon(Icons.playlist_add_check), label: const Text('繼續或開始盤點'))),
    ]))),
    const SizedBox(height: 12),
    Row(children: [
      Expanded(child: _metric('商品資料', '${items.length}', Icons.inventory_2_outlined)),
      const SizedBox(width: 8), Expanded(child: _metric('待確認', '$waiting', Icons.warning_amber_outlined)),
      const SizedBox(width: 8), Expanded(child: _metric('本次盤點', '${batch.length}', Icons.fact_check_outlined)),
    ]),
    const SizedBox(height: 12),
    Card(child: ListTile(leading: const Icon(Icons.upload_file), title: const Text('匯入 Excel／CSV'), subtitle: const Text('保留來源，先預覽差異，不直接覆蓋'), onTap: _importExcel)),
    Card(child: ListTile(leading: const Icon(Icons.table_chart_outlined), title: const Text('Google 試算表'), subtitle: const Text('登入後讀取、同步主檔與盤點結果'), onTap: _readSheet)),
  ]);

  Widget _products() => Column(children: [
    Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 6), child: TextField(decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: '搜尋品名、編號、型號、條碼、位置', border: OutlineInputBorder()), onChanged: (v) => setState(() => query = v))),
    Expanded(child: ListView.builder(itemCount: filtered.length, itemBuilder: (context, index) {
      final item = filtered[index];
      return Card(margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4), child: ListTile(
        title: Text(item.name, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text('${item.code} · ${item.location.isEmpty ? '未填庫位' : item.location}${item.barcodes.isEmpty ? ' · 無條碼' : ' · 有條碼'}'),
        trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [Text('${item.systemQty}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)), Text(item.status, style: TextStyle(fontSize: 11, color: item.status == '待確認' ? Colors.deepOrange : Colors.black54))]),
        onTap: () => _openEdit(item),
      ));
    }))
  ]);

  Widget _counts() => ListView(padding: const EdgeInsets.all(16), children: [
    _noticeCard(),
    const SizedBox(height: 12),
    Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('本次盤點草稿', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
      const SizedBox(height: 6),
      Text('已記 ${batch.length} 筆；送出前不會改商品主檔。'),
      const SizedBox(height: 12),
      SizedBox(width: double.infinity, height: 54, child: FilledButton.icon(onPressed: _scan, icon: const Icon(Icons.qr_code_scanner), label: const Text('掃碼並記實盤數'))),
      const SizedBox(height: 8),
      SizedBox(width: double.infinity, height: 50, child: OutlinedButton.icon(onPressed: _showCountDiffs, icon: const Icon(Icons.preview_outlined), label: const Text('檢視差異'))),
    ]))),
    ...batch.map((item) => Card(child: ListTile(title: Text(item.name), subtitle: Text('${item.code} · 實盤 ${item.systemQty} · 原商品庫存 ${items.firstWhere((e) => e.code == item.code).systemQty}'), trailing: IconButton(icon: const Icon(Icons.edit_outlined), onPressed: () => _recordCount(item))))),
    if (batch.isNotEmpty) FilledButton(onPressed: () => setState(() => notice = '盤點批次已在本機保留草稿；登入並設定雲端試算表後可同步。'), child: const Text('完成本機盤點草稿')),
  ]);

  void _showCountDiffs() {
    final diffs = batch.where((counted) => items.any((item) => item.code == counted.code && item.systemQty != counted.systemQty)).toList();
    showModalBottomSheet<void>(context: context, showDragHandle: true, builder: (context) => SafeArea(child: ListView(padding: const EdgeInsets.all(16), children: [
      const Text('盤點差異預覽', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
      const SizedBox(height: 12),
      if (diffs.isEmpty) const Text('目前沒有差異，或尚未盤點。'),
      ...diffs.map((entry) { final old = items.firstWhere((e) => e.code == entry.code); return ListTile(title: Text(entry.name), subtitle: Text('${entry.code} · 系統 ${old.systemQty} → 實盤 ${entry.systemQty}'), trailing: Text('${entry.systemQty - old.systemQty >= 0 ? '+' : ''}${entry.systemQty - old.systemQty}')); }),
      const Text('此處只是預覽，核准及雲端同步功能需在接通 Google 試算表後啟用。', style: TextStyle(color: Colors.black54)),
    ])));
  }

  Widget _imports() => ListView(padding: const EdgeInsets.all(16), children: [
    _noticeCard(),
    const Text('多來源匯入', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
    const SizedBox(height: 4),
    const Text('每次匯入都保留來源檔與時間。先比對預覽，確認後才套用。', style: TextStyle(color: Colors.black54)),
    const SizedBox(height: 12),
    SizedBox(height: 52, child: OutlinedButton.icon(onPressed: _importExcel, icon: const Icon(Icons.upload_file), label: const Text('上傳 Excel 或 CSV'))),
    const SizedBox(height: 8),
    SizedBox(height: 52, child: OutlinedButton.icon(onPressed: _readSheet, icon: const Icon(Icons.table_chart_outlined), label: const Text('從 Google 試算表讀取'))),
    const SizedBox(height: 12),
    Text('待檢視 ${pendingRows.length} 筆', style: const TextStyle(fontWeight: FontWeight.w700)),
    ...pendingRows.take(100).map((row) {
      final old = items.where((e) => e.code.toUpperCase() == row.item.code.toUpperCase()).firstOrNull;
      final label = old == null ? '新增' : _diffLabel(old, row.item);
      return Card(child: ListTile(title: Text(row.item.name.isEmpty ? '(無品名)' : row.item.name), subtitle: Text('${row.item.code} · ${row.source} · ${row.sourceName}'), trailing: Text(label, style: TextStyle(color: old == null ? brand : Colors.deepOrange, fontWeight: FontWeight.bold))));
    }),
    if (pendingRows.length > 100) Text('另有 ${pendingRows.length - 100} 筆，已先顯示前 100 筆。'),
    if (pendingRows.isNotEmpty) FilledButton.icon(onPressed: _applyImport, icon: const Icon(Icons.fact_check), label: const Text('確認差異並套用新商品')),
  ]);

  String _diffLabel(StockItem old, StockItem next) {
    final fields = <String>[];
    if (old.name != next.name) fields.add('品名');
    if (old.location != next.location) fields.add('庫位');
    if (old.systemQty != next.systemQty) fields.add('庫存');
    if (old.price != next.price) fields.add('售價');
    return fields.isEmpty ? '相同' : '差 ${fields.join('、')}';
  }

  Widget _cloud() => ListView(padding: const EdgeInsets.all(16), children: [
    _noticeCard(),
    Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Google 雲端', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
      const SizedBox(height: 6),
      const Text('員工用個人 Google 帳號登入；每次直接選擇有權限的商品主檔試算表。App 不把 Google 密碼傳給系統。'),
      const SizedBox(height: 12),
      SizedBox(width: double.infinity, height: 52, child: FilledButton.icon(onPressed: busy ? null : _loginGoogle, icon: const Icon(Icons.login), label: Text(signedEmail == null ? '使用 Google 帳號登入' : '已登入 $signedEmail'))),
      const SizedBox(height: 8),
      SizedBox(width: double.infinity, height: 52, child: OutlinedButton.icon(onPressed: busy ? null : _readSheet, icon: const Icon(Icons.download), label: const Text('讀取 Google 試算表'))),
      const SizedBox(height: 8),
      SizedBox(width: double.infinity, height: 52, child: OutlinedButton.icon(onPressed: busy ? null : _uploadSheet, icon: const Icon(Icons.sync), label: const Text('同步商品主檔至試算表'))),
    ]))),
    Card(child: ListTile(leading: const Icon(Icons.history), title: const Text('來源與修改紀錄'), subtitle: const Text('目前存本機草稿；雲端歷程需建立共用試算表頁籤後啟用。'))),
  ]);

  Widget _noticeCard() => Card(color: const Color(0xFFE9F1EF), child: Padding(padding: const EdgeInsets.all(12), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [const Icon(Icons.info_outline, size: 18, color: brand), const SizedBox(width: 8), Expanded(child: Text(notice)), if (busy) const Padding(padding: EdgeInsets.only(left: 8), child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)))])));

  Widget _metric(String label, String value, IconData icon) => Card(child: Padding(padding: const EdgeInsets.all(10), child: Column(children: [Icon(icon, color: brand), const SizedBox(height: 4), Text(value, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)), Text(label, style: const TextStyle(fontSize: 11))])));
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
      '品名': TextEditingController(text: item.name), '商品編號': TextEditingController(text: item.code),
      '型號': TextEditingController(text: item.model), '庫存位置': TextEditingController(text: item.location),
      '系統庫存': TextEditingController(text: '${item.systemQty}'), '採購價': TextEditingController(text: '${item.cost}'),
      '售價': TextEditingController(text: '${item.price}'), '最低售價': TextEditingController(text: '${item.minPrice}'),
      '關鍵詞': TextEditingController(text: item.keywords), '廠牌': TextEditingController(text: item.brandName),
      '備註': TextEditingController(text: item.note),
    };
    status = item.status; shopee = item.shopeeListed; ruten = item.rutenListed; barcodes = [...item.barcodes];
  }
  @override
  void dispose() { for (final c in fields.values) { c.dispose(); } super.dispose(); }
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(16, 18, 16, MediaQuery.of(context).viewInsets.bottom + 18),
    child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [const Expanded(child: Text('修正商品資料', style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold))), IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close))]),
      ...fields.entries.map((entry) => Padding(padding: const EdgeInsets.only(bottom: 10), child: TextField(controller: entry.value, keyboardType: ['系統庫存','採購價','售價','最低售價'].contains(entry.key) ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.text, decoration: InputDecoration(labelText: entry.key, border: const OutlineInputBorder(), isDense: true)))),
      DropdownButtonFormField<String>(initialValue: status, decoration: const InputDecoration(labelText: '狀態', border: OutlineInputBorder()), items: const ['正常','待確認','已下架'].map((e) => DropdownMenuItem(value: e, child: Text(e))).toList(), onChanged: (v) => setState(() => status = v ?? status)),
      SwitchListTile(title: const Text('蝦皮有上架'), value: shopee, onChanged: (v) => setState(() => shopee = v), contentPadding: EdgeInsets.zero),
      SwitchListTile(title: const Text('露天有上架'), value: ruten, onChanged: (v) => setState(() => ruten = v), contentPadding: EdgeInsets.zero),
      Row(children: [const Expanded(child: Text('已綁定條碼')), TextButton.icon(onPressed: _addBarcode, icon: const Icon(Icons.qr_code_scanner), label: const Text('掃碼新增'))]),
      Wrap(spacing: 6, children: barcodes.map((b) => InputChip(label: Text(b), onDeleted: () => setState(() => barcodes.remove(b)))).toList()),
      const SizedBox(height: 12),
      SizedBox(width: double.infinity, height: 52, child: FilledButton.icon(onPressed: _save, icon: const Icon(Icons.save), label: const Text('儲存修改'))),
    ])),
  );
  Future<void> _addBarcode() async {
    final code = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => const BarcodeScanPage()));
    if (code != null && code.isNotEmpty && mounted) setState(() { if (!barcodes.contains(code)) barcodes.add(code); });
  }
  void _save() {
    final changed = StockItem(code: fields['商品編號']!.text.trim(), name: fields['品名']!.text.trim(), model: fields['型號']!.text.trim(), keywords: fields['關鍵詞']!.text.trim(), brandName: fields['廠牌']!.text.trim(), location: fields['庫存位置']!.text.trim(), systemQty: int.tryParse(fields['系統庫存']!.text) ?? 0, cost: double.tryParse(fields['採購價']!.text) ?? 0, price: double.tryParse(fields['售價']!.text) ?? 0, minPrice: double.tryParse(fields['最低售價']!.text) ?? 0, shopeeListed: shopee, rutenListed: ruten, status: status, barcodes: barcodes, note: fields['備註']!.text.trim());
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
      MobileScanner(onDetect: (capture) { if (done) return; final value = capture.barcodes.firstOrNull?.rawValue; if (value != null && value.isNotEmpty) { done = true; Navigator.pop(context, value); } }),
      Center(child: Container(width: 280, height: 180, decoration: BoxDecoration(border: Border.all(color: Colors.white, width: 3), borderRadius: BorderRadius.circular(20)))),
      Positioned(bottom: 40, left: 20, right: 20, child: FilledButton.tonal(onPressed: () async { final c = TextEditingController(); final text = await showDialog<String>(context: context, builder: (dialogContext) => AlertDialog(title: const Text('手動輸入條碼／商品編號'), content: TextField(controller: c), actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('取消')), FilledButton(onPressed: () => Navigator.pop(dialogContext, c.text.trim()), child: const Text('確認'))])); if (text != null && text.isNotEmpty && mounted) Navigator.pop(context, text); }, child: const Text('手動輸入'))),
    ]),
  );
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
  void close() { _inner.close(); super.close(); }
}

String _cell(List<Object?> row, int i) => i < row.length ? '${row[i] ?? ''}' : '';
int _int(Object? value) => int.tryParse('$value') ?? double.tryParse('$value')?.round() ?? 0;
int? _nullableInt(Object? value) => value == null || '$value'.trim().isEmpty ? null : _int(value);
double _double(Object? value) => double.tryParse('$value') ?? 0;
bool _bool(Object? value) => const ['true','是','1','yes','y'].contains('$value'.trim().toLowerCase());
List<String> _csv(String line) {
  final out = <String>[]; final buffer = StringBuffer(); var quoted = false;
  for (var i = 0; i < line.length; i++) { final c = line[i]; if (c == '"') { if (quoted && i + 1 < line.length && line[i + 1] == '"') { buffer.write('"'); i++; } else { quoted = !quoted; } } else if (c == ',' && !quoted) { out.add(buffer.toString()); buffer.clear(); } else { buffer.write(c); } }
  out.add(buffer.toString()); return out;
}
