import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'product.dart';
import 'updater.dart';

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

class WorkbenchAuth {
  static const endpoint = 'https://app-api.cubelv.com/webhook/6a863eb1024ce0476d61dc/5c835331cc7f8de0ff031679/workbench.auth';
  static const tokenKey = 'workbench_central_session_v1';

  static Future<Map<String, dynamic>> request(Map<String, dynamic> body) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = await client.postUrl(Uri.parse(endpoint));
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));
      final response = await request.close().timeout(const Duration(seconds: 25));
      final raw = await response.transform(utf8.decoder).join();
      final result = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      if (response.statusCode >= 500) throw Exception('中央登入服務暫時無法使用，請稍後再試。');
      return result;
    } finally {
      client.close(force: true);
    }
  }

  static Future<String?> token() => _secureStorage.read(key: tokenKey);
  static Future<void> saveToken(String token) => _secureStorage.write(key: tokenKey, value: token);
  static Future<void> clearToken() => _secureStorage.delete(key: tokenKey);

  static Future<Map<String, dynamic>> session([String? existing]) async {
    final value = existing ?? await token();
    if (value == null || value.isEmpty) return {'ok': false};
    return request({'action': 'session', 'token': value});
  }

  static Future<void> logout() async {
    final value = await token();
    if (value != null && value.isNotEmpty) {
      try { await request({'action': 'logout', 'token': value}); } catch (_) {}
    }
    await clearToken();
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
  final activationController = TextEditingController();
  bool loading = true;
  bool activating = false;
  String error = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final token = await WorkbenchAuth.token();
    if (token != null && token.isNotEmpty) {
      try {
        final result = await WorkbenchAuth.session(token);
        if (result['ok'] == true && result['user'] is Map) {
          _open(Map<String, dynamic>.from(result['user'] as Map));
          return;
        }
      } catch (_) {
        // 連線暫時失敗時保留安全儲存區中的登入憑證，使用者仍可稍後重試。
      }
      if (!mounted) return;
      setState(() => loading = false);
      return;
    }
    if (mounted) setState(() => loading = false);
  }

  Future<void> _submit() async {
    setState(() { loading = true; error = ''; });
    try {
      final username = accountController.text.trim().toLowerCase();
      final result = activating
          ? await WorkbenchAuth.request({
              'action': 'activate', 'username': username,
              'code': activationController.text.trim(), 'password': passwordController.text,
            })
          : await WorkbenchAuth.request({
              'action': 'login', 'username': username, 'password': passwordController.text,
            });
      if (result['ok'] != true) {
        setState(() { error = '${result['error'] ?? (activating ? '啟用失敗，請確認帳號與設定碼。' : '帳號或密碼不正確，或帳號已停用。')}'; loading = false; });
        return;
      }
      if (activating) {
        setState(() { activating = false; passwordController.clear(); activationController.clear(); error = '密碼已設定，請登入。'; loading = false; });
        return;
      }
      final token = '${result['token'] ?? ''}';
      final user = Map<String, dynamic>.from(result['user'] as Map);
      if (token.isEmpty) throw Exception('登入服務沒有回傳登入憑證。');
      await WorkbenchAuth.saveToken(token);
      _open(user);
    } catch (e) {
      if (mounted) setState(() { error = e.toString().replaceFirst('Exception: ', ''); loading = false; });
    }
  }

  void _open(Map<String, dynamic> user) {
    final account = <String, dynamic>{'name': user['displayName'] ?? user['username'] ?? '', 'role': 'staff', 'enabled': true};
    Navigator.of(context).pushReplacement(MaterialPageRoute(
      builder: (_) => Home(accountId: '${user['username'] ?? ''}', account: account),
    ));
  }

  @override
  Widget build(BuildContext context) {
    if (loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Icon(Icons.inventory_2_outlined, size: 48, color: brand),
                const SizedBox(height: 12),
                Text(activating ? '設定員工帳號' : '登入商品作業台', textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 8),
                const Text('由公司管理者授權；此程式不會在每台電腦建立本機帳號。', textAlign: TextAlign.center),
                const SizedBox(height: 24),
                TextField(controller: accountController, enabled: !loading, decoration: const InputDecoration(labelText: '帳號（Email）', border: OutlineInputBorder())),
                if (activating) ...[
                  const SizedBox(height: 12),
                  TextField(controller: activationController, enabled: !loading, decoration: const InputDecoration(labelText: '一次性設定碼', border: OutlineInputBorder())),
                ],
                const SizedBox(height: 12),
                TextField(controller: passwordController, enabled: !loading, obscureText: true,
                    decoration: InputDecoration(labelText: activating ? '自行設定密碼（至少 10 字元）' : '密碼', border: const OutlineInputBorder()), onSubmitted: (_) => _submit()),
                if (error.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Text(error, style: TextStyle(color: error == '密碼已設定，請登入。' ? brand : Colors.red))),
                const SizedBox(height: 18),
                FilledButton(onPressed: loading ? null : _submit, child: Text(loading ? '連線中…' : activating ? '設定密碼' : '登入')),
                TextButton(onPressed: loading ? null : () => setState(() { activating = !activating; error = ''; }),
                    child: Text(activating ? '返回登入' : '第一次使用？輸入管理者提供的設定碼')),
                const SizedBox(height: 8),
                Text('版本 ${WorkbenchUpdater.currentVersion} · 登入後會自動檢查更新',
                    textAlign: TextAlign.center, style: TextStyle(color: Colors.grey[600], fontSize: 12)),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class Home extends StatefulWidget {
  const Home({super.key, required this.accountId, required this.account});
  final String accountId;
  final Map<String, dynamic> account;
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  int page = 0;
  String notice = '尚未載入商品檔；可先匯入 CSV 商品清單。';
  List<Product> products = [];
  final selected = <String>{};
  final search = TextEditingController();
  Timer? _sessionTimer;
  bool _sessionCheckRunning = false;
  bool _checkingUpdate = false;
  bool _downloading = false;
  double _downloadProgress = 0;
  WorkbenchUpdateInfo? _latest;
  bool _updateAvailable = false;
  String _updateMessage = '尚未檢查更新。';
  String get _productKey => 'workbench_products_v1_${widget.accountId}';
  String get _auditKey => 'workbench_audit_v1_${widget.accountId}';

  @override
  void initState() {
    super.initState();
    _loadLocal();
    _sessionTimer = Timer.periodic(const Duration(minutes: 1), (_) => _checkCentralSession());
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkUpdate(silent: true));
  }

  @override
  void dispose() {
    _sessionTimer?.cancel();
    search.dispose();
    super.dispose();
  }

  Future<void> _checkCentralSession() async {
    if (_sessionCheckRunning || !mounted) return;
    _sessionCheckRunning = true;
    try {
      final result = await WorkbenchAuth.session();
      if (result['ok'] != true && mounted) {
        await WorkbenchAuth.clearToken();
        Navigator.of(context).pushAndRemoveUntil(MaterialPageRoute(builder: (_) => const Gate()), (_) => false);
      }
    } catch (_) {
      // 暫時斷線時不清除憑證；下一分鐘再檢查，服務恢復後仍可繼續使用。
    } finally {
      _sessionCheckRunning = false;
    }
  }

  Future<void> _loadLocal() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_productKey);
    if (raw != null) {
      try {
        products = (jsonDecode(raw) as List)
            .map((row) => Product(Map<String, String>.from(row as Map)))
            .toList();
      } catch (_) {
        products = [];
      }
    }
    if (mounted) setState(() {});
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_productKey, jsonEncode(products.map((product) => product.values).toList()));
  }

  Future<void> _audit(String action, String detail) async {
    final prefs = await SharedPreferences.getInstance();
    final entries = prefs.getStringList(_auditKey) ?? <String>[];
    entries.add(encodeAuditEntry(DateTime.now(), '${widget.account['name']} (${widget.accountId})', action, detail));
    if (entries.length > 500) entries.removeRange(0, entries.length - 500);
    await prefs.setStringList(_auditKey, entries);
  }

  void _message(String text) {
    if (!mounted) return;
    setState(() => notice = text);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 3)));
  }

  Future<void> _checkUpdate({bool silent = false}) async {
    if (_checkingUpdate || !mounted) return;
    setState(() { _checkingUpdate = true; if (!silent) _updateMessage = '正在檢查更新…'; });
    try {
      final latest = await WorkbenchUpdater.checkLatest();
      final installer = latest.installer;
      final hasNew = WorkbenchUpdater.compare(latest.version, WorkbenchUpdater.currentVersion) > 0 && installer != null;
      if (!mounted) return;
      setState(() {
        _latest = latest;
        _updateAvailable = hasNew;
        _updateMessage = hasNew
            ? '發現新版 ${latest.version}（目前 ${WorkbenchUpdater.currentVersion}），可一鍵下載安裝。'
            : '目前已是最新版（${WorkbenchUpdater.currentVersion}，最新 ${latest.version}）。';
      });
      if (hasNew) _promptUpdate();
      else if (!silent) _message('目前已是最新版。');
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString().replaceFirst('Exception: ', '');
      setState(() => _updateMessage = '檢查更新失敗：$msg');
      if (!silent) _message('檢查更新失敗：$msg');
    } finally {
      if (mounted) setState(() => _checkingUpdate = false);
    }
  }

  Future<void> _promptUpdate() async {
    final latest = _latest;
    final installer = latest?.installer;
    if (latest == null || installer == null) return;
    final sizeText = installer.size > 0 ? '（約 ${(installer.size / 1024 / 1024).toStringAsFixed(1)} MB）' : '';
    final notes = latest.notes.trim();
    final shownNotes = notes.length > 1200 ? '${notes.substring(0, 1200)}…' : notes;
    final action = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: Text('發現新版 ${latest.version}'),
        content: SizedBox(width: 560, child: SingleChildScrollView(child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text('目前版本：${WorkbenchUpdater.currentVersion}；最新版本：${latest.version}。'),
            const SizedBox(height: 8),
            Text('安裝檔：${installer.name}$sizeText'),
            if (shownNotes.isNotEmpty) ...[
              const SizedBox(height: 12),
              const Text('版本說明：', style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              SelectableText(shownNotes),
            ],
            const SizedBox(height: 12),
            const Text('更新前建議先到「商品資料」匯出一份 CSV 備份。安裝時會覆蓋舊版，本機商品資料會保留。'),
            if (_downloading) ...[
              const SizedBox(height: 12),
              LinearProgressIndicator(value: _downloadProgress > 0 ? _downloadProgress : null),
              const SizedBox(height: 4),
              Text(_downloadProgress > 0 ? '下載中…${(_downloadProgress * 100).toStringAsFixed(0)}%' : '下載中…'),
            ],
          ],
        ))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, 'later'), child: const Text('稍後')),
          TextButton(onPressed: () => Navigator.pop(context, 'page'), child: const Text('看版本頁')),
          FilledButton(onPressed: _downloading ? null : () => Navigator.pop(context, 'update'), child: const Text('一鍵下載安裝')),
        ],
      ),
    );
    if (action == 'page') await WorkbenchUpdater.openReleasesPage();
    if (action == 'update') await _downloadAndInstall();
  }

  Future<void> _downloadAndInstall() async {
    final installer = _latest?.installer;
    if (installer == null || _downloading) return;
    setState(() { _downloading = true; _downloadProgress = 0; });
    try {
      final path = await WorkbenchUpdater.download(installer, onProgress: (received, total) {
        if (mounted && total > 0) setState(() => _downloadProgress = received / total);
      });
      if (!mounted) return;
      setState(() { _downloading = false; _downloadProgress = 0; });
      final go = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          title: const Text('下載完成，開始安裝'),
          content: Text('安裝檔已下載：${installer.name}\n按下「開始安裝」會關閉作業台並啟動安裝程式，請跟著安裝精靈完成覆蓋安裝。'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('稍後自己裝')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('開始安裝')),
          ],
        ),
      );
      if (go == true) await WorkbenchUpdater.launchInstaller(path);
      else _message('安裝檔已下載，稍後可手動執行安裝。');
    } catch (e) {
      if (!mounted) return;
      setState(() { _downloading = false; _downloadProgress = 0; });
      _message('下載失敗：${e.toString().replaceFirst('Exception: ', '')}');
    }
  }

  Future<void> _import() async {
    final result = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['csv'], withData: true);
    if (result == null || result.files.single.bytes == null) return;
    try {
      final content = utf8.decode(result.files.single.bytes!, allowMalformed: true);
      final imported = parseProductCsv(content);
      setState(() {
        products = imported;
        selected.clear();
      });
      await _save();
      await _audit('匯入 CSV', '${imported.length} 筆商品');
      _message('已匯入 ${imported.length} 筆商品；目前保存在這台電腦。');
    } catch (error) {
      _message('匯入失敗：$error');
    }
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
    if (ok != true) return;
    for (final product in products) {
      if (selected.contains(product.code)) product.values[field] = value.text.trim();
    }
    await _save();
    await _audit('批次修改', '${selected.length} 筆商品的 $field');
    _message('已修改 ${selected.length} 筆商品的「$field」。');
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
    if (ok != true) return;
    for (final field in fields) {
      product.values[field] = controllers[field]!.text.trim();
    }
    await _save();
    await _audit('編輯商品', product.code);
    if (mounted) setState(() {});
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
            if (_updateAvailable)
              IconButton(
                tooltip: '發現新版，可一鍵更新',
                onPressed: _promptUpdate,
                icon: const Badge(child: Icon(Icons.system_update, color: brand)),
              ),
            IconButton(
              tooltip: '登出',
              onPressed: () async {
                await WorkbenchAuth.logout();
                if (!mounted) return;
                Navigator.of(context).pushAndRemoveUntil(MaterialPageRoute(builder: (_) => const Gate()), (_) => false);
              },
              icon: const Icon(Icons.logout),
            ),
          ])),
        ),
        const VerticalDivider(width: 1),
        Expanded(child: Column(children: [
          Expanded(child: pages[page]),
          Container(
            width: double.infinity, padding: const EdgeInsets.all(10), color: Colors.white,
            child: Text('${widget.account['name']} · ${widget.account['role'] == 'admin' ? '管理員' : '操作人員'}　　$notice',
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
        Text('此電腦商品 ${products.length} 筆 · 勾選 ${selected.length} 筆批次修改'),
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
            ? const Center(child: Text('匯入商品 CSV 開始使用'))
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
            child: Text('目前可比對 8–14 位數字條碼與本機商品 CSV；自動辨識出貨單截圖尚未完成。'),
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
        child: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('雲端同步', style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 8),
          const Card(child: Padding(
            padding: EdgeInsets.all(20),
            child: Text('中央員工登入已啟用。此版本的商品資料仍保存在各台電腦，登入與商品同步分開管理。手機端仍使用原有行動台資料介面。'),
          )),
          const SizedBox(height: 12),
          Text('本機草稿商品：${products.length} 筆'),
          const Text('可用 CSV 匯入／匯出商品；跨電腦共用商品資料尚未接通。'),
          const SizedBox(height: 24),
          Text('版本更新', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Card(child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('目前版本：${WorkbenchUpdater.currentVersion}'),
              const SizedBox(height: 4),
              Text(_updateMessage),
              if (_downloading) ...[
                const SizedBox(height: 12),
                LinearProgressIndicator(value: _downloadProgress > 0 ? _downloadProgress : null),
                const SizedBox(height: 4),
                Text(_downloadProgress > 0 ? '下載中…${(_downloadProgress * 100).toStringAsFixed(0)}%' : '下載中…'),
              ],
              const SizedBox(height: 12),
              Wrap(spacing: 8, children: [
                FilledButton.icon(
                  onPressed: _checkingUpdate || _downloading ? null : () => _checkUpdate(),
                  icon: const Icon(Icons.refresh),
                  label: Text(_checkingUpdate ? '檢查中…' : '檢查更新'),
                ),
                if (_updateAvailable)
                  FilledButton.tonalIcon(
                    onPressed: _downloading ? null : _promptUpdate,
                    icon: const Icon(Icons.system_update),
                    label: const Text('一鍵下載安裝'),
                  ),
                TextButton(
                  onPressed: WorkbenchUpdater.openReleasesPage,
                  child: const Text('看版本頁'),
                ),
              ]),
            ]),
          )),
        ])),
      );
}
