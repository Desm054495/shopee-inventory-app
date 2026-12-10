import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'product.dart';

const brand = Color(0xFF246B5E);
const _secureStorage = FlutterSecureStorage();

void main() => runApp(const WorkbenchApp());

class WorkbenchApp extends StatelessWidget {
  const WorkbenchApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Windows 商品作業台',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: brand),
          scaffoldBackgroundColor: const Color(0xFFF4F7F6),
          useMaterial3: true,
        ),
        home: const Gate(),
      );
}

class WorkbenchApi {
  WorkbenchApi(this.baseUrl, [this.token]);
  final String baseUrl;
  final String? token;

  Future<Map<String, dynamic>> post(String action, [Map<String, dynamic> values = const {}]) async {
    final uri = Uri.tryParse(baseUrl.trim());
    if (uri == null || uri.scheme != 'https' || uri.host != 'app-api.cubelv.com' ||
        uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment ||
        !RegExp(r'^/webhook/[^/]+/[^/]+/workbench$').hasMatch(uri.path)) {
      throw const FormatException('請使用盤點台設定畫面提供的 CubeLV HTTPS API 網址。');
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = await client.postUrl(uri);
      request.headers.contentType = ContentType.json;
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      request.write(jsonEncode({'action': action, ...values, if (token != null) 'token': token}));
      final response = await request.close().timeout(const Duration(seconds: 30));
      final decoded = jsonDecode(await utf8.decoder.bind(response).join());
      if (decoded is! Map<String, dynamic>) throw const FormatException('API 回應格式不正確。');
      if (response.statusCode < 200 || response.statusCode >= 300 || decoded['ok'] != true) {
        throw Exception('${decoded['error'] ?? '伺服器拒絕請求（${response.statusCode}）'}');
      }
      return decoded;
    } finally {
      client.close(force: true);
    }
  }
}

class Gate extends StatefulWidget {
  const Gate({super.key});
  @override
  State<Gate> createState() => _GateState();
}

class _GateState extends State<Gate> {
  final accountController = TextEditingController();
  final passwordController = TextEditingController();
  final urlController = TextEditingController();
  bool loading = true;
  bool submitting = false;
  String error = '';
  static const apiUrlKey = 'workbench_api_url_v1';
  static const tokenKey = 'workbench_session_token_v1';
  static const accountKey = 'workbench_session_account_v1';
  static const expiresKey = 'workbench_session_expires_v1';

  @override
  void initState() { super.initState(); _load(); }
  @override
  void dispose() { accountController.dispose(); passwordController.dispose(); urlController.dispose(); super.dispose(); }

  Future<void> _load() async {
    urlController.text = await _secureStorage.read(key: apiUrlKey) ?? '';
    if (mounted) setState(() => loading = false);
    await _resumeSession();
  }

  Future<void> _resumeSession() async {
    final token = await _secureStorage.read(key: tokenKey);
    final rawUser = await _secureStorage.read(key: accountKey);
    final expiry = int.tryParse(await _secureStorage.read(key: expiresKey) ?? '') ?? 0;
    if (token == null || rawUser == null || (expiry > 0 && expiry <= DateTime.now().millisecondsSinceEpoch)) return;
    try {
      await _openSession(urlController.text.trim(), token, Map<String, dynamic>.from(jsonDecode(rawUser) as Map));
    } catch (_) {
      await _clearSession();
      if (mounted) setState(() => error = '原登入已失效，請重新登入。');
    }
  }

  Future<void> _clearSession() async {
    await _secureStorage.delete(key: tokenKey);
    await _secureStorage.delete(key: accountKey);
    await _secureStorage.delete(key: expiresKey);
  }

  Future<void> _openSession(String baseUrl, String token, Map<String, dynamic> user) async {
    final result = await WorkbenchApi(baseUrl, token).post('products.list');
    final raw = result['products'];
    if (raw is! List) throw Exception('商品清單格式不正確。');
    if (!mounted) return;
    Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => Home(
      api: WorkbenchApi(baseUrl, token), account: user,
      initialProducts: raw.whereType<Map>().map((row) => Product.fromApi(Map<String, dynamic>.from(row))).toList(),
    )));
  }

  Future<void> _submit() async {
    final username = accountController.text.trim().toLowerCase();
    final password = passwordController.text;
    final baseUrl = urlController.text.trim();
    if (username.isEmpty || password.isEmpty) { setState(() => error = '請輸入帳號與密碼。'); return; }
    setState(() { submitting = true; error = ''; });
    try {
      final result = await WorkbenchApi(baseUrl).post('login', {'username': username, 'password': password});
      final user = Map<String, dynamic>.from(result['user'] as Map);
      final token = '${result['token'] ?? ''}';
      if (token.isEmpty) throw Exception('伺服器沒有回傳登入憑證。');
      await _secureStorage.write(key: apiUrlKey, value: baseUrl);
      await _secureStorage.write(key: tokenKey, value: token);
      await _secureStorage.write(key: accountKey, value: jsonEncode(user));
      await _secureStorage.write(key: expiresKey, value: '${result['expiresAt'] ?? 0}');
      await _openSession(baseUrl, token, user);
    } catch (exception) {
      if (mounted) setState(() => error = '登入失敗：$exception');
    } finally { if (mounted) setState(() => submitting = false); }
  }

  @override
  Widget build(BuildContext context) {
    if (loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    return Scaffold(body: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 460), child: Card(child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Icon(Icons.inventory_2_outlined, size: 48, color: brand),
        const SizedBox(height: 12),
        Text('登入商品作業台', textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 8),
        const Text('使用管理員提供的帳號登入；商品資料與人員授權由中央服務管理。', textAlign: TextAlign.center),
        const SizedBox(height: 24),
        TextField(controller: urlController, decoration: const InputDecoration(labelText: '中央 API HTTPS 網址', hintText: 'https://…/webhook/…/workbench', border: OutlineInputBorder())),
        const SizedBox(height: 12),
        TextField(controller: accountController, decoration: const InputDecoration(labelText: '帳號（Email）', border: OutlineInputBorder())),
        const SizedBox(height: 12),
        TextField(controller: passwordController, obscureText: true, decoration: const InputDecoration(labelText: '密碼', border: OutlineInputBorder()), onSubmitted: (_) => _submit()),
        if (error.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Text(error, style: const TextStyle(color: Colors.red))),
        const SizedBox(height: 18),
        FilledButton(onPressed: submitting ? null : _submit, child: Text(submitting ? '登入中…' : '登入')),
      ]),
    )))));
  }
}

class Home extends StatefulWidget {
  const Home({super.key, required this.api, required this.account, this.initialProducts = const []});
  final WorkbenchApi api;
  final Map<String, dynamic> account;
  final List<Product> initialProducts;
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  int page = 0;
  String notice = '正在讀取中央商品資料…';
  List<Product> products = [];
  final selected = <String>{};
  final search = TextEditingController();
  bool loadingProducts = false;
  bool get isAdmin => widget.account['role'] == 'admin';
  String get displayName => '${widget.account['displayName'] ?? widget.account['username'] ?? '使用者'}';

  @override
  void initState() { super.initState(); products = List<Product>.from(widget.initialProducts); _loadRemote(); }
  @override
  void dispose() { search.dispose(); super.dispose(); }

  Future<void> _loadRemote() async {
    if (mounted) setState(() { loadingProducts = true; notice = '正在讀取中央商品資料…'; });
    try {
      final result = await widget.api.post('products.list');
      final raw = result['products'];
      if (raw is! List) throw Exception('商品清單格式不正確。');
      final fetched = raw.whereType<Map>().map((row) => Product.fromApi(Map<String, dynamic>.from(row))).toList();
      if (!mounted) return;
      setState(() { products = fetched; selected.clear(); loadingProducts = false; notice = '已載入 ${products.length} 筆中央商品'; });
    } catch (error) {
      if (mounted) setState(() { loadingProducts = false; notice = '讀取中央商品失敗：$error'; });
    }
  }

  Future<void> _audit(String action, String detail) async {
    // 保留舊畫面的呼叫點；權威稽核必須由中央 API 記錄。
  }

  Future<void> _logout() async {
    try { await widget.api.post('logout'); } catch (_) {}
    await _secureStorage.delete(key: _GateState.tokenKey);
    await _secureStorage.delete(key: _GateState.accountKey);
    await _secureStorage.delete(key: _GateState.expiresKey);
    if (mounted) Navigator.of(context).pushAndRemoveUntil(MaterialPageRoute(builder: (_) => const Gate()), (_) => false);
  }

  void _message(String text) {
    if (!mounted) return;
    setState(() => notice = text);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 3)));
  }

  Future<void> _import() async {
    final result = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['csv'], withData: true);
    if (result == null || result.files.single.bytes == null) return;
    try {
      final imported = parseProductCsv(utf8.decode(result.files.single.bytes!, allowMalformed: true));
      if (imported.isEmpty) throw Exception('CSV 沒有可匯入的商品。');
      final saved = await widget.api.post('products.saveBatch', {'items': imported.map((product) => product.toApi()).toList()});
      if (saved['saved'] != imported.length) throw Exception('伺服器回報的儲存筆數與送出筆數不一致。');
      await _loadRemote();
      if (mounted) setState(() { selected.clear(); });
      await _audit('匯入 CSV', '${imported.length} 筆商品');
      _message('已將 ${imported.length} 筆商品儲存至中央資料。');
    } catch (error) { _message('匯入失敗，中央資料未確認更新：$error'); }
  }

  Future<void> _export() async {
    if (products.isEmpty) {
      _message('沒有可匯出的商品');
      return;
    }
    final path = await FilePicker.platform.saveFile(
      dialogTitle: '匯出商品 CSV', fileName: '商品主檔.csv', type: FileType.custom, allowedExtensions: ['csv'],
    );
    if (path == null) return;
    try {
      final output = path.toLowerCase().endsWith('.csv') ? path : '$path.csv';
      await File(output).writeAsBytes(utf8.encode(encodeProductCsv(products)));
      await _audit('匯出 CSV', '${products.length} 筆商品');
      _message('商品 CSV 已匯出。');
    } catch (error) {
      _message('匯出失敗：$error');
    }
  }

  Future<void> _batchEdit() async {
    if (selected.isEmpty) {
      _message('請先勾選要批次修改的商品');
      return;
    }
    var field = productCsvHeaders[5];
    final value = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(builder: (context, updateDialog) => AlertDialog(
        title: Text('批次修改 ${selected.length} 筆'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<String>(
            initialValue: field,
            items: productCsvHeaders.map((header) => DropdownMenuItem(value: header, child: Text(header))).toList(),
            onChanged: (value) { if (value != null) updateDialog(() => field = value); },
          ),
          TextField(controller: value, decoration: const InputDecoration(labelText: '套用值（留空會清空欄位）')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('套用')),
        ],
      )),
    );
    if (ok != true) { value.dispose(); return; }
    final codes = selected.toList();
    try {
      final sample = products.firstWhere((product) => selected.contains(product.code));
      final result = await widget.api.post('products.bulkPatch', {'codes': codes, 'patch': sample.editablePatch(field, value.text.trim())});
      if (result['updated'] != codes.length || result['missing'] != 0) {
        throw Exception('伺服器回報更新 ${result['updated']} 筆、缺少 ${result['missing']} 筆，未全部符合預期。');
      }
      await _loadRemote();
      await _audit('批次修改', '${codes.length} 筆商品的 $field');
      if (mounted) setState(() { selected.clear(); });
      _message('已更新 ${codes.length} 筆商品並同步至中央資料。');
    } catch (error) { _message('批次修改失敗，中央資料未確認更新：$error'); }
    finally { value.dispose(); }
  }

  String _compose(Product product, String platform) {
    final model = product.get('型號');
    final keywords = product.get('關鍵詞');
    final tags = keywords.isEmpty ? '' : '\n\n關鍵字：$keywords';
    return '${product.display}${model.isEmpty ? '' : '｜$model'}\n\n'
        '商品特色：\n・${product.get('廠牌').isEmpty ? product.display : product.get('廠牌')}商品\n'
        '・規格：${model.isEmpty ? '請依實品確認' : model}\n'
        '・庫存狀態與出貨方式請依賣場設定為準\n\n'
        '下單前請確認款式與規格；商品內容以實際收到商品為準。$tags\n\n'
        '[$platform 文案草稿，請依平台規範自行校對]';
  }

  Future<void> _draft(Product product, String platform) async {
    final body = TextEditingController(text: _compose(product, platform));
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('產生 $platform 文案草稿'),
        content: SizedBox(width: 560, child: TextField(
          controller: body, minLines: 10, maxLines: 16,
          decoration: const InputDecoration(labelText: '可編輯草稿', border: OutlineInputBorder()),
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('關閉')),
          FilledButton(onPressed: () => Navigator.pop(context, body.text), child: const Text('複製文字')),
        ],
      ),
    );
    if (result == null) return;
    await Clipboard.setData(ClipboardData(text: result));
    await _audit('建立文案草稿', '${product.code} · $platform');
    _message('文案草稿已複製；請人工確認平台規範與商品資訊。');
  }

  Future<void> _edit(Product product) async {
    const fields = ['品名', '型號', '關鍵詞', '廠牌', '庫存位置', '庫存數量', '採購價', '售價', '最低售價', '條碼', '備註'];
    final controllers = {for (final field in fields) field: TextEditingController(text: product.get(field))};
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('編輯 ${product.display}'),
        content: SizedBox(width: 520, child: SingleChildScrollView(
          child: Column(children: fields.map((field) => TextField(
            controller: controllers[field], decoration: InputDecoration(labelText: field),
          )).toList()),
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('儲存')),
        ],
      ),
    );
    if (ok != true) { for (final controller in controllers.values) { controller.dispose(); } return; }
    var updated = product;
    for (final field in fields) { updated = updated.withPatch(field, controllers[field]!.text); }
    try {
      await widget.api.post('products.saveBatch', {'items': [updated.toApi()]});
      await _loadRemote();
      await _audit('編輯商品', product.code);
      if (mounted) setState(() {});
      _message('商品已儲存至中央資料。');
    } catch (error) { _message('儲存失敗，中央資料未確認更新：$error'); }
    finally { for (final controller in controllers.values) { controller.dispose(); } }
  }

  Future<void> _shipping() async {
    final text = TextEditingController();
    final pasted = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('出貨單條碼對點'),
        content: SizedBox(width: 560, child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('此版本尚未接上截圖 OCR；可先貼上已辨識的出貨單文字。'),
          TextField(controller: text, minLines: 8, maxLines: 14,
              decoration: const InputDecoration(labelText: '貼上辨識文字', border: OutlineInputBorder())),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(context, text.text), child: const Text('整理對點表')),
        ],
      ),
    );
    if (pasted == null) return;
    final lines = findBarcodeMatches(pasted, products);
    final output = lines.isEmpty ? '沒有辨識到 8–14 位數字條碼' : lines.join('\n');
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('對點結果（${lines.length} 組條碼）'),
        content: SelectableText(output),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('關閉')),
          FilledButton(onPressed: () {
            Clipboard.setData(ClipboardData(text: output));
            Navigator.pop(context);
          }, child: const Text('複製清單')),
        ],
      ),
    );
    await _audit('整理出貨對點', '${lines.length} 組條碼');
  }

  Future<void> _imageNote() async {
    final result = await FilePicker.platform.pickFiles(type: FileType.image, allowMultiple: true);
    if (result == null) return;
    _message('已選取 ${result.files.length} 張照片。去背與平台尺寸服務尚未接通，原圖未變更。');
  }

  Future<void> _accounts() async {
    final username = TextEditingController();
    final displayNameController = TextEditingController();
    final password = TextEditingController();
    var users = <Map<String, dynamic>>[];
    var busy = true;
    String failure = '';
    await showDialog<void>(context: context, builder: (dialogContext) => StatefulBuilder(builder: (context, updateDialog) {
      Future<void> refresh() async {
        try {
          final result = await widget.api.post('users.list');
          users = (result['users'] as List).whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList();
          failure = '';
        } catch (error) { failure = '讀取帳號失敗：$error'; }
        busy = false;
        updateDialog(() {});
      }
      Future<void> mutate(String action, Map<String, dynamic> data) async {
        busy = true; updateDialog(() {});
        try { await widget.api.post(action, data); password.clear(); await refresh(); _message('帳號設定已更新。'); }
        catch (error) { failure = '操作失敗：$error'; busy = false; updateDialog(() {}); }
      }
      if (busy && users.isEmpty && failure.isEmpty) { busy = false; refresh(); }
      return AlertDialog(
        title: const Text('中央帳號管理'),
        content: SizedBox(width: 560, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (busy) const LinearProgressIndicator(),
          if (failure.isNotEmpty) Padding(padding: const EdgeInsets.all(8), child: Text(failure, style: const TextStyle(color: Colors.red))),
          ...users.map((user) => ListTile(
            title: Text('${user['displayName'] ?? user['username']} · ${user['username']}'),
            subtitle: Text('${user['role'] == 'admin' ? '管理員' : '操作人員'} · ${user['enabled'] == true ? '啟用中' : '已停用'}'),
            trailing: user['role'] == 'admin' ? null : Wrap(mainAxisSize: MainAxisSize.min, children: [
              IconButton(tooltip: user['enabled'] == true ? '停用' : '重新啟用', icon: Icon(user['enabled'] == true ? Icons.block : Icons.check_circle_outline),
                onPressed: busy ? null : () => mutate('users.setEnabled', {'username': user['username'], 'enabled': user['enabled'] != true})),
              IconButton(tooltip: '重設密碼', icon: const Icon(Icons.key), onPressed: busy ? null : () {
                showDialog<void>(context: dialogContext, builder: (resetContext) => AlertDialog(
                  title: Text('重設 ${user['username']} 的密碼'),
                  content: TextField(controller: password, obscureText: true, decoration: const InputDecoration(labelText: '新密碼（至少 10 字元）')),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(resetContext), child: const Text('取消')),
                    FilledButton(onPressed: () {
                      if (password.text.length < 10) { failure = '密碼至少需要 10 個字元。'; updateDialog(() {}); return; }
                      final submitted = password.text;
                      Navigator.pop(resetContext);
                      mutate('users.resetPassword', {'username': user['username'], 'password': submitted});
                    }, child: const Text('重設')),
                  ],
                ));
              }),
            ]),
          )),
          const Divider(),
          TextField(controller: username, decoration: const InputDecoration(labelText: '新增帳號 Email')),
          TextField(controller: displayNameController, decoration: const InputDecoration(labelText: '姓名')),
          TextField(controller: password, obscureText: true, decoration: const InputDecoration(labelText: '初始密碼（至少 10 字元）')),
        ]))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('完成')),
          FilledButton(onPressed: busy ? null : () {
            if (username.text.trim().isEmpty || displayNameController.text.trim().isEmpty || password.text.length < 10) {
              failure = '請填妥帳號、姓名，且密碼至少 10 個字元。'; updateDialog(() {}); return;
            }
            final submitted = password.text;
            mutate('users.create', {'username': username.text.trim().toLowerCase(), 'displayName': displayNameController.text.trim(), 'password': submitted});
            username.clear(); displayNameController.clear(); password.clear();
          }, child: const Text('新增操作人員')),
        ],
      );
    }));
    username.dispose(); displayNameController.dispose(); password.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pages = [_catalog(), _copyPage(), _shippingPage(), _photoPage(), _syncPage()];
    return Scaffold(
      body: Row(children: [
        NavigationRail(
          extended: true,
          selectedIndex: page,
          onDestinationSelected: (index) => setState(() => page = index),
          leading: const Padding(
            padding: EdgeInsets.all(20),
            child: Text('商品作業台', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 19, color: brand)),
          ),
          destinations: const [
            NavigationRailDestination(icon: Icon(Icons.inventory_2_outlined), label: Text('商品資料')),
            NavigationRailDestination(icon: Icon(Icons.edit_note), label: Text('平台文案')),
            NavigationRailDestination(icon: Icon(Icons.local_shipping_outlined), label: Text('出貨對點')),
            NavigationRailDestination(icon: Icon(Icons.photo_library_outlined), label: Text('商品照片')),
            NavigationRailDestination(icon: Icon(Icons.cloud_sync_outlined), label: Text('雲端同步')),
          ],
          trailing: Expanded(child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
            if (isAdmin) IconButton(
              tooltip: '帳號管理', onPressed: _accounts, icon: const Icon(Icons.manage_accounts_outlined),
            ),
            IconButton(
              tooltip: '登出',
              onPressed: _logout,
              icon: const Icon(Icons.logout),
            ),
          ])),
        ),
        const VerticalDivider(width: 1),
        Expanded(child: Column(children: [
          Expanded(child: pages[page]),
          Container(
            width: double.infinity, padding: const EdgeInsets.all(10), color: Colors.white,
            child: Text('$displayName · ${isAdmin ? '管理員' : '操作人員'}　　$notice',
                maxLines: 2, overflow: TextOverflow.ellipsis),
          ),
        ])),
      ]),
    );
  }

  Widget _catalog() {
    final query = search.text.trim().toLowerCase();
    final rows = products.where((product) => query.isEmpty || product.values.values.any((value) => value.toLowerCase().contains(query))).toList();
    const fields = ['商品編號', '品名', '型號', '庫存位置', '庫存數量', '採購價', '售價', '條碼'];
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text('商品資料', style: Theme.of(context).textTheme.headlineMedium),
          const Spacer(),
          OutlinedButton.icon(onPressed: _import, icon: const Icon(Icons.file_open), label: const Text('匯入 CSV')),
          const SizedBox(width: 8),
          OutlinedButton.icon(onPressed: _export, icon: const Icon(Icons.download), label: const Text('匯出 CSV')),
        ]),
        const SizedBox(height: 8),
        Text('中央商品 ${products.length} 筆 · 勾選 ${selected.length} 筆批次修改'),
        const SizedBox(height: 16),
        Row(children: [
          SizedBox(width: 360, child: TextField(
            controller: search,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: '搜尋品名、編號、型號或條碼', border: OutlineInputBorder()),
          )),
          const SizedBox(width: 8),
          FilledButton.tonalIcon(onPressed: _batchEdit, icon: const Icon(Icons.edit), label: const Text('批次修改')),
        ]),
        const SizedBox(height: 12),
        Expanded(child: Card(child: products.isEmpty
            ? Center(child: Text(loadingProducts ? '正在讀取中央商品…' : '目前沒有中央商品；可匯入 CSV 建立商品'))
            : SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SingleChildScrollView(child: DataTable(
                  columns: [const DataColumn(label: Text('選取')), ...fields.map((field) => DataColumn(label: Text(field)))],
                  rows: rows.map((product) => DataRow(
                    selected: selected.contains(product.code),
                    onSelectChanged: (value) => setState(() {
                      if (value == true) { selected.add(product.code); } else { selected.remove(product.code); }
                    }),
                    cells: [
                      DataCell(Checkbox(
                        value: selected.contains(product.code),
                        onChanged: (value) => setState(() {
                          if (value == true) { selected.add(product.code); } else { selected.remove(product.code); }
                        }),
                      )),
                      ...fields.map((field) => DataCell(
                        Text(product.get(field), maxLines: 1, overflow: TextOverflow.ellipsis), onTap: () => _edit(product),
                      )),
                    ],
                  )).toList(),
                )),
              ),
        )),
      ]),
    );
  }

  Widget _copyPage() {
    final query = search.text.trim().toLowerCase();
    final rows = products.where((product) => query.isEmpty ||
        '${product.code} ${product.name} ${product.get('型號')}'.toLowerCase().contains(query)).toList();
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('平台文案草稿', style: Theme.of(context).textTheme.headlineMedium),
        const Text('依商品主檔產生可編輯草稿；不會自動發布，請人工核對事實與平台規範。'),
        const SizedBox(height: 16),
        TextField(controller: search, onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: '搜尋商品', border: OutlineInputBorder())),
        const SizedBox(height: 12),
        Expanded(child: Card(child: ListView.builder(
          itemCount: rows.length,
          itemBuilder: (context, index) {
            final product = rows[index];
            return ListTile(
              leading: const Icon(Icons.inventory_2_outlined),
              title: Text(product.display),
              subtitle: Text('${product.code} · ${product.get('型號')}'),
              trailing: Wrap(children: ['蝦皮', '酷澎', '露天'].map((platform) => TextButton(
                onPressed: () => _draft(product, platform), child: Text(platform),
              )).toList()),
            );
          },
        ))),
      ]),
    );
  }

  Widget _shippingPage() => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('出貨單對點', style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 8),
          const Text('依出貨單上的條碼核對商品主檔，結果可複製成清單。此版本尚未內建截圖 OCR。'),
          const SizedBox(height: 20),
          FilledButton.icon(onPressed: _shipping, icon: const Icon(Icons.document_scanner_outlined), label: const Text('貼上辨識文字並整理')),
          const SizedBox(height: 16),
          const Card(child: Padding(
            padding: EdgeInsets.all(20),
            child: Text('目前可比對 8–14 位數字條碼與中央商品資料；自動辨識出貨單截圖尚未完成。'),
          )),
        ]),
      );

  Widget _photoPage() => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('商品照片', style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 8),
          const Text('選取照片後可確認檔案；去背與平台尺寸處理服務尚未接通，因此不會產生或覆寫圖片。'),
          const SizedBox(height: 16),
          FilledButton.icon(onPressed: _imageNote, icon: const Icon(Icons.add_photo_alternate_outlined), label: const Text('選取商品照片')),
          const SizedBox(height: 20),
          const Card(child: Padding(padding: EdgeInsets.all(20), child: Text('待完成：一鍵去背、平台照片尺寸與版型轉換、批次另存。'))),
        ]),
      );

  Widget _syncPage() => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('雲端同步', style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 8),
          const Card(child: Padding(
            padding: EdgeInsets.all(20),
            child: Text('本作業台使用中央 HTTPS API 登入，商品讀寫共用盤點台商品資料。人員帳號由中央服務授權與管理。'),
          )),
          const SizedBox(height: 12),
          Text('中央商品：${products.length} 筆'),
          const Text('登入、商品讀寫都需要連線；CSV 可匯入中央資料或從目前中央清單匯出。'),
        ]),
      );
}

