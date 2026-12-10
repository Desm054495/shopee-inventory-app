import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'product.dart';

const _storage = FlutterSecureStorage();
const _brand = Color(0xFF246B5E);
const _urlKey = 'workbench_api_url_v1';
const _tokenKey = 'workbench_session_token_v1';
const _userKey = 'workbench_session_account_v1';
const _expiryKey = 'workbench_session_expires_v1';
void main() => runApp(const WorkbenchApp());

class WorkbenchApp extends StatelessWidget {
  const WorkbenchApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(title: 'Windows 商品作業台', debugShowCheckedModeBanner: false,
    theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: _brand), useMaterial3: true), home: const LoginPage());
}

class WorkbenchApi {
  WorkbenchApi(this.url, [this.token]);
  final String url;
  final String? token;
  Future<Map<String, dynamic>> post(String action, [Map<String, dynamic> data = const {}]) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || uri.scheme != 'https' || uri.host != 'app-api.cubelv.com' || uri.userInfo.isNotEmpty ||
        uri.hasQuery || uri.hasFragment || !RegExp(r'^/webhook/[^/]+/[^/]+/workbench$').hasMatch(uri.path)) {
      throw const FormatException('請使用盤點台提供的 CubeLV HTTPS API 網址。');
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = await client.postUrl(uri);
      request.headers.contentType = ContentType.json;
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      request.write(jsonEncode({'action': action, ...data, if (token != null) 'token': token}));
      final response = await request.close().timeout(const Duration(seconds: 30));
      final result = jsonDecode(await utf8.decoder.bind(response).join());
      if (result is! Map<String, dynamic>) throw const FormatException('中央 API 回應格式不正確。');
      if (response.statusCode < 200 || response.statusCode >= 300 || result['ok'] != true) {
        throw Exception('${result['error'] ?? '伺服器拒絕請求（${response.statusCode}）'}');
      }
      return result;
    } finally { client.close(force: true); }
  }
}

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});
  @override
  State<LoginPage> createState() => _LoginPageState();
}
class _LoginPageState extends State<LoginPage> {
  final _url = TextEditingController(), _username = TextEditingController(), _password = TextEditingController();
  bool _loading = true, _busy = false;
  String _error = '';
  @override
  void initState() { super.initState(); _restore(); }
  @override
  void dispose() { _url.dispose(); _username.dispose(); _password.dispose(); super.dispose(); }
  Future<void> _restore() async {
    _url.text = await _storage.read(key: _urlKey) ?? '';
    final token = await _storage.read(key: _tokenKey), rawUser = await _storage.read(key: _userKey);
    final expiry = int.tryParse(await _storage.read(key: _expiryKey) ?? '') ?? 0;
    if (mounted) setState(() => _loading = false);
    if (token == null || rawUser == null || (expiry > 0 && expiry <= DateTime.now().millisecondsSinceEpoch)) return;
    try { await _enter(_url.text.trim(), token, Map<String, dynamic>.from(jsonDecode(rawUser) as Map)); }
    catch (_) { await _clearSession(); if (mounted) setState(() => _error = '原登入已失效，請重新登入。'); }
  }
  Future<void> _clearSession() async {
    await _storage.delete(key: _tokenKey); await _storage.delete(key: _userKey); await _storage.delete(key: _expiryKey);
  }
  Future<void> _enter(String url, String token, Map<String, dynamic> user) async {
    final result = await WorkbenchApi(url, token).post('products.list');
    final raw = result['products'];
    if (raw is! List) throw Exception('中央商品清單格式不正確。');
    if (!mounted) return;
    Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => WorkbenchPage(api: WorkbenchApi(url, token), user: user,
      initial: raw.whereType<Map>().map((r) => Product.fromApi(Map<String, dynamic>.from(r))).toList(), onLogout: _clearSession)));
  }
  Future<void> _login() async {
    final username = _username.text.trim().toLowerCase();
    if (username.isEmpty || _password.text.isEmpty) { setState(() => _error = '請輸入帳號與密碼。'); return; }
    setState(() { _busy = true; _error = ''; });
    try {
      final result = await WorkbenchApi(_url.text.trim()).post('login', {'username': username, 'password': _password.text});
      final user = Map<String, dynamic>.from(result['user'] as Map);
      final token = '${result['token'] ?? ''}';
      if (token.isEmpty) throw Exception('中央服務沒有回傳登入憑證。');
      await _storage.write(key: _urlKey, value: _url.text.trim());
      await _storage.write(key: _tokenKey, value: token);
      await _storage.write(key: _userKey, value: jsonEncode(user));
      await _storage.write(key: _expiryKey, value: '${result['expiresAt'] ?? 0}');
      await _enter(_url.text.trim(), token, user);
    } catch (e) { if (mounted) setState(() => _error = '登入失敗：$e'); }
    finally { if (mounted) setState(() => _busy = false); }
  }
  @override
  Widget build(BuildContext context) {
    if (_loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    return Scaffold(body: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 460), child: Card(child: Padding(
      padding: const EdgeInsets.all(28), child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Icon(Icons.inventory_2_outlined, size: 48, color: _brand), const SizedBox(height: 12),
        Text('登入商品作業台', textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 8), const Text('使用管理員提供的中央帳號登入；商品資料與盤點台共用。', textAlign: TextAlign.center),
        const SizedBox(height: 24),
        TextField(controller: _url, decoration: const InputDecoration(labelText: '中央 API HTTPS 網址', hintText: 'https://…/webhook/…/workbench', border: OutlineInputBorder())),
        const SizedBox(height: 12), TextField(controller: _username, decoration: const InputDecoration(labelText: '帳號（Email）', border: OutlineInputBorder())),
        const SizedBox(height: 12), TextField(controller: _password, obscureText: true, decoration: const InputDecoration(labelText: '密碼', border: OutlineInputBorder()), onSubmitted: (_) => _login()),
        if (_error.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_error, style: const TextStyle(color: Colors.red))),
        const SizedBox(height: 16), FilledButton(onPressed: _busy ? null : _login, child: Text(_busy ? '登入中…' : '登入')),
      ]),
    )))));
  }
}

class WorkbenchPage extends StatefulWidget {
  const WorkbenchPage({super.key, required this.api, required this.user, required this.initial, required this.onLogout});
  final WorkbenchApi api;
  final Map<String, dynamic> user;
  final List<Product> initial;
  final Future<void> Function() onLogout;
  @override
  State<WorkbenchPage> createState() => _WorkbenchPageState();
}
class _WorkbenchPageState extends State<WorkbenchPage> {
  late List<Product> _products = widget.initial;
  final _search = TextEditingController();
  final _selected = <String>{};
  int _page = 0;
  bool _busy = false;
  String _notice = '已連接中央商品資料';
  bool get _admin => widget.user['role'] == 'admin';
  String get _displayName => '${widget.user['displayName'] ?? widget.user['username'] ?? '使用者'}';
  @override
  void dispose() { _search.dispose(); super.dispose(); }
  void _message(String text) {
    if (!mounted) return; setState(() => _notice = text);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }
  Future<void> _reload() async {
    setState(() { _busy = true; _notice = '正在讀取中央商品…'; });
    try {
      final result = await widget.api.post('products.list'); final raw = result['products'];
      if (raw is! List) throw Exception('商品清單格式不正確。');
      setState(() { _products = raw.whereType<Map>().map((r) => Product.fromApi(Map<String, dynamic>.from(r))).toList(); _selected.clear(); _notice = '已載入 ${_products.length} 筆中央商品'; });
    } catch (e) { setState(() => _notice = '讀取失敗：$e'); }
    finally { if (mounted) setState(() => _busy = false); }
  }
  Future<void> _import() async {
    final picked = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['csv'], withData: true);
    if (picked == null || picked.files.single.bytes == null) return;
    try {
      final rows = parseProductCsv(utf8.decode(picked.files.single.bytes!, allowMalformed: true));
      if (rows.isEmpty) throw Exception('CSV 沒有商品資料。');
      final result = await widget.api.post('products.saveBatch', {'items': rows.map((p) => p.toApi()).toList()});
      if (result['saved'] != rows.length) throw Exception('伺服器回報儲存筆數不符。');
      await _reload();
    } catch (e) { _message('匯入未完成：$e'); }
  }
  Future<void> _export() async {
    if (_products.isEmpty) { _message('目前沒有可匯出的商品。'); return; }
    final path = await FilePicker.platform.saveFile(dialogTitle: '匯出商品 CSV', fileName: '商品主檔.csv', type: FileType.custom, allowedExtensions: ['csv']);
    if (path == null) return;
    final out = path.toLowerCase().endsWith('.csv') ? path : '$path.csv';
    await File(out).writeAsBytes(utf8.encode(encodeProductCsv(_products)));
    _message('已匯出 ${_products.length} 筆商品。');
  }
  Future<void> _edit(Product product) async {
    const fields = ['品名', '型號', '關鍵詞', '廠牌', '庫存位置', '庫存數量', '採購價', '售價', '最低售價', '條碼', '備註'];
    final ctrls = {for (final f in fields) f: TextEditingController(text: product.get(f))};
    final save = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: Text('編輯 ${product.display}'),
      content: SizedBox(width: 520, child: SingleChildScrollView(child: Column(children: fields.map((f) => TextField(controller: ctrls[f], decoration: InputDecoration(labelText: f))).toList()))),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('儲存'))],
    ));
    if (save == true) {
      var updated = product; for (final f in fields) { updated = updated.withPatch(f, ctrls[f]!.text); }
      try { await widget.api.post('products.saveBatch', {'items': [updated.toApi()]}); await _reload(); }
      catch (e) { _message('儲存失敗：$e'); }
    }
    for (final c in ctrls.values) { c.dispose(); }
  }
  Future<void> _batchEdit() async {
    if (_selected.isEmpty) { _message('請先勾選要批次修改的商品。'); return; }
    var field = '庫存位置'; final value = TextEditingController();
    final ok = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) => AlertDialog(
      title: Text('批次修改 ${_selected.length} 筆'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [DropdownButtonFormField<String>(initialValue: field, items: productCsvHeaders.map((f) => DropdownMenuItem(value: f, child: Text(f))).toList(), onChanged: (v) { if (v != null) refresh(() => field = v); }), TextField(controller: value, decoration: const InputDecoration(labelText: '套用值'))]),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('套用'))],
    )));
    if (ok == true) {
      try {
        final sample = _products.firstWhere((p) => _selected.contains(p.code));
        final result = await widget.api.post('products.bulkPatch', {'codes': _selected.toList(), 'patch': sample.editablePatch(field, value.text)});
        if (result['updated'] != _selected.length || result['missing'] != 0) throw Exception('伺服器回報更新數量不符。');
        await _reload();
      } catch (e) { _message('批次修改失敗：$e'); }
    }
    value.dispose();
  }
  Future<void> _accounts() async {
    final name = TextEditingController(), email = TextEditingController(), password = TextEditingController();
    List<Map<String, dynamic>> users = []; String error = ''; bool loading = true;
    await showDialog<void>(context: context, builder: (dialogCtx) => StatefulBuilder(builder: (ctx, refresh) {
      Future<void> load() async {
        try { final r = await widget.api.post('users.list'); users = (r['users'] as List).whereType<Map>().map((u) => Map<String, dynamic>.from(u)).toList(); error = ''; }
        catch (e) { error = '$e'; }
        loading = false; refresh(() {});
      }
      Future<void> act(String action, Map<String, dynamic> data) async {
        loading = true; refresh(() {});
        try { await widget.api.post(action, data); await load(); }
        catch (e) { error = '$e'; loading = false; refresh(() {}); }
      }
      if (loading && users.isEmpty && error.isEmpty) { loading = false; load(); }
      return AlertDialog(title: const Text('中央帳號管理'), content: SizedBox(width: 560, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (error.isNotEmpty) Text(error, style: const TextStyle(color: Colors.red)),
        ...users.map((u) => ListTile(title: Text('${u['displayName'] ?? u['username']} · ${u['username']}'), subtitle: Text('${u['role'] == 'admin' ? '管理員' : '操作人員'} · ${u['enabled'] == true ? '啟用中' : '已停用'}'),
          trailing: u['role'] == 'admin' ? null : Wrap(children: [
            IconButton(tooltip: '停用或啟用', icon: const Icon(Icons.toggle_on), onPressed: loading ? null : () => act('users.setEnabled', {'username': u['username'], 'enabled': u['enabled'] != true})),
            IconButton(tooltip: '重設密碼', icon: const Icon(Icons.key), onPressed: loading ? null : () async {
              final pw = TextEditingController();
              final v = await showDialog<String>(context: dialogCtx, builder: (c) => AlertDialog(title: const Text('重設密碼'), content: TextField(controller: pw, obscureText: true), actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')), FilledButton(onPressed: () => Navigator.pop(c, pw.text), child: const Text('重設'))]));
              pw.dispose(); if (v != null && v.length >= 10) await act('users.resetPassword', {'username': u['username'], 'password': v});
            }),
          ]))),
        const Divider(), TextField(controller: name, decoration: const InputDecoration(labelText: '姓名')), TextField(controller: email, decoration: const InputDecoration(labelText: '操作人員 Email')), TextField(controller: password, obscureText: true, decoration: const InputDecoration(labelText: '初始密碼（至少 10 字元）')),
      ]))), actions: [TextButton(onPressed: () => Navigator.pop(dialogCtx), child: const Text('完成')), FilledButton(onPressed: loading ? null : () async {
        if (name.text.trim().isEmpty || email.text.trim().isEmpty || password.text.length < 10) { refresh(() => error = '請填姓名、Email，並設定至少 10 字元密碼。'); return; }
        await act('users.create', {'displayName': name.text.trim(), 'username': email.text.trim().toLowerCase(), 'password': password.text});
        name.clear(); email.clear(); password.clear();
      }, child: const Text('新增操作人員'))]);
    }));
    name.dispose(); email.dispose(); password.dispose();
  }
  Future<void> _logout() async {
    try { await widget.api.post('logout'); } catch (_) {}
    await widget.onLogout();
    if (mounted) Navigator.of(context).pushAndRemoveUntil(MaterialPageRoute(builder: (_) => const LoginPage()), (_) => false);
  }
  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final rows = _products.where((p) => query.isEmpty || p.values.values.any((v) => v.toLowerCase().contains(query))).toList();
    const fields = ['商品編號', '品名', '型號', '庫存位置', '庫存數量', '採購價', '售價', '條碼'];
    return Scaffold(appBar: AppBar(title: Text('商品作業台 · $_displayName'), actions: [
      if (_admin) IconButton(tooltip: '帳號管理', onPressed: _accounts, icon: const Icon(Icons.manage_accounts_outlined)),
      IconButton(tooltip: '重新整理', onPressed: _reload, icon: const Icon(Icons.refresh)), IconButton(tooltip: '登出', onPressed: _logout, icon: const Icon(Icons.logout)),
    ]), body: Padding(padding: const EdgeInsets.all(20), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(_notice), const SizedBox(height: 10),
      Wrap(spacing: 8, children: [OutlinedButton.icon(onPressed: _import, icon: const Icon(Icons.upload_file), label: const Text('匯入 CSV')), OutlinedButton.icon(onPressed: _export, icon: const Icon(Icons.download), label: const Text('匯出 CSV')), OutlinedButton.icon(onPressed: _batchEdit, icon: const Icon(Icons.edit), label: const Text('批次修改'))]),
      const SizedBox(height: 10), TextField(controller: _search, onChanged: (_) => setState(() {}), decoration: const InputDecoration(prefixIcon: Icon(Icons.search), labelText: '搜尋商品', border: OutlineInputBorder())), const SizedBox(height: 10),
      Expanded(child: _busy ? const Center(child: CircularProgressIndicator()) : Card(child: rows.isEmpty ? const Center(child: Text('沒有符合的中央商品')) : SingleChildScrollView(scrollDirection: Axis.horizontal, child: SingleChildScrollView(child: DataTable(
        columns: [const DataColumn(label: Text('勾選')), ...fields.map((f) => DataColumn(label: Text(f)))],
        rows: rows.map((p) => DataRow(selected: _selected.contains(p.code), onSelectChanged: (v) => setState(() { if (v == true) { _selected.add(p.code); } else { _selected.remove(p.code); } }), cells: [DataCell(Checkbox(value: _selected.contains(p.code), onChanged: (v) => setState(() { if (v == true) { _selected.add(p.code); } else { _selected.remove(p.code); } }))), ...fields.map((f) => DataCell(Text(p.get(f), maxLines: 1, overflow: TextOverflow.ellipsis), onTap: () => _edit(p)))])).toList(),
      ))))),
    ])));
  }
}
