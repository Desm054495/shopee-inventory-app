import 'dart:convert';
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

  Future<void> _downloadMaster() async {
    final id = _spreadsheetId(_sheetIdController.text);
    if (id.isEmpty) {
      setState(() => notice = '請先貼上商品主檔試算表 ID 或網址。');
      return;
    }
    if (_googleUser == null) {
      setState(() => notice = '請先使用員工 Google 帳號登入。');
      return;
    }
    if (ready) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('重新下載商品總表'),
          content: const Text('下載完成會取代手機上的商品資料。本機尚未同步的修改可能被覆蓋，確定要繼續嗎？'),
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
      notice = '正在下載商品總表…';
    });
    try {
      final api = await _sheetsApi();
      final metadata = await api.spreadsheets.get(id);
      final sheetNames = metadata.sheets?.map((sheet) => sheet.properties?.title).whereType<String>().toList() ?? <String>[];
      if (sheetNames.isEmpty) throw StateError('試算表內沒有工作表');
      final title = sheetNames.contains('商品主檔') ? '商品主檔' : sheetNames.first;
      final escapedTitle = title.replaceAll("'", "''");
      final result = await api.spreadsheets.values.get(id, "'$escapedTitle'!A:O");
      final rows = result.values ?? <List<Object?>>[];
      final downloaded = rows.skip(1).map(StockItem.fromSheet).where((item) => item.code.isNotEmpty).toList();
      if (downloaded.isEmpty) throw StateError('試算表沒有可用的商品資料列；請確認首列是欄位名稱，且商品編號位於第一欄。');

      final now = DateTime.now().millisecondsSinceEpoch;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('stock_items', jsonEncode(downloaded.map((item) => item.toJson()).toList()));
      await prefs.setString('spreadsheet_id', id);
      await prefs.setString('master_source', 'Google 試算表');
      await prefs.setInt('master_loaded_at', now);
      if (!mounted) return;
      setState(() {
        items = downloaded;
        sourceName = 'Google 試算表';
        loadedAt = now;
        ready = true;
        notice = '已下載並保存 ${downloaded.length.toLocaleString()} 筆商品；現在可離線使用掃碼與商品功能。';
      });
    } catch (error) {
      if (mounted) setState(() => notice = '下載失敗，手機原有資料未更動：$error');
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
    if (mounted) setState(() => notice = '已將「${updated.name}」的修改保存在這支手機；尚未回寫雲端總表。');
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
        ]))),
        const SizedBox(height: 10),
        Card(child: ListTile(leading: const Icon(Icons.offline_bolt_outlined), title: const Text('離線可用'), subtitle: const Text('掃碼與商品查詢讀取手機保存的最近一次總表；本機修改不會自動回寫雲端。'))),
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
        FilledButton.icon(onPressed: busy ? null : () { Navigator.pop(context); _downloadMaster(); }, icon: const Icon(Icons.download), label: const Text('下載並取代手機總表')),
      ]),
    ));
  }

  Widget _noticeCard() => Card(color: const Color(0xFFE9F1EF), child: Padding(padding: const EdgeInsets.all(12), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [const Icon(Icons.info_outline, size: 18, color: brand), const SizedBox(width: 8), Expanded(child: Text(notice)), if (busy) const Padding(padding: EdgeInsets.only(left: 8), child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)))])));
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
