import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

class LocalAccounts {
  static const _key = 'workbench_accounts_v1';

  static Future<Map<String, dynamic>> read() async {
    final raw = await _secureStorage.read(key: _key);
    if (raw == null) return {};
    try {
      return Map<String, dynamic>.from(jsonDecode(raw) as Map);
    } catch (_) {
      return {};
    }
  }

  static Future<void> write(Map<String, dynamic> users) =>
      _secureStorage.write(key: _key, value: jsonEncode(users));

  static Uint8List _derive(String password, List<int> salt) {
    final key = utf8.encode(password);
    var u = Hmac(sha256, key).convert([...salt, 0, 0, 0, 1]).bytes;
    final output = List<int>.from(u);
    for (var round = 1; round < 18000; round++) {
      u = Hmac(sha256, key).convert(u).bytes;
      for (var i = 0; i < output.length; i++) {
        output[i] ^= u[i];
      }
    }
    return Uint8List.fromList(output);
  }

  static Map<String, String> hash(String password) {
    final random = Random.secure();
    final salt = List<int>.generate(16, (_) => random.nextInt(256));
    return {'salt': base64Encode(salt), 'hash': base64Encode(_derive(password, salt))};
  }

  static bool verify(String password, Map user) {
    try {
      final actual = _derive(password, base64Decode('${user['salt']}'));
      return base64Encode(actual) == user['hash'];
    } catch (_) {
      return false;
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
  final nameController = TextEditingController();
  Map<String, dynamic> users = {};
  bool loading = true;
  String error = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    users = await LocalAccounts.read();
    if (mounted) setState(() => loading = false);
  }

  Future<void> _submit() async {
    final id = accountController.text.trim().toLowerCase();
    final password = passwordController.text;
    if (users.isEmpty) {
      if (id.isEmpty || nameController.text.trim().isEmpty || password.length < 10) {
        setState(() => error = '首次設定管理員，請填帳號、姓名，並使用至少 10 字元密碼。');
        return;
      }
      users[id] = {
        'name': nameController.text.trim(),
        'role': 'admin',
        'enabled': true,
        ...LocalAccounts.hash(password),
      };
      await LocalAccounts.write(users);
      _open(id);
      return;
    }
    final record = users[id];
    if (record is! Map || record['enabled'] != true || !LocalAccounts.verify(password, record)) {
      setState(() => error = '帳號或密碼不正確，或帳號已停用。');
      return;
    }
    _open(id);
  }

  void _open(String id) {
    Navigator.of(context).pushReplacement(MaterialPageRoute(
      builder: (_) => Home(accountId: id, account: Map<String, dynamic>.from(users[id] as Map)),
    ));
  }

  @override
  Widget build(BuildContext context) {
    if (loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final firstRun = users.isEmpty;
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
                Text(firstRun ? '建立本機管理員' : '登入商品作業台', textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 8),
                const Text('獨立 Windows 桌面程式 · 帳號資料保存在此 Windows 使用者的安全儲存區', textAlign: TextAlign.center),
                const SizedBox(height: 24),
                if (firstRun) ...[
                  TextField(controller: nameController, decoration: const InputDecoration(labelText: '管理員姓名', border: OutlineInputBorder())),
                  const SizedBox(height: 12),
                ],
                TextField(controller: accountController, decoration: const InputDecoration(labelText: '帳號（Email）', border: OutlineInputBorder())),
                const SizedBox(height: 12),
                TextField(controller: passwordController, obscureText: true,
                    decoration: const InputDecoration(labelText: '密碼', border: OutlineInputBorder()), onSubmitted: (_) => _submit()),
                if (error.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Text(error, style: const TextStyle(color: Colors.red))),
                const SizedBox(height: 18),
                FilledButton(onPressed: _submit, child: Text(firstRun ? '建立管理員並登入' : '登入')),
                if (firstRun) const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Text('僅供本機試用：首次啟動者會成為本機管理員；尚未連接中央授權服務。',
                      style: TextStyle(fontSize: 12, color: Colors.deepOrange), textAlign: TextAlign.center),
                ),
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
  String get _productKey => 'workbench_products_v1_${widget.accountId}';
  String get _auditKey => 'workbench_audit_v1_${widget.accountId}';

  @override
  void initState() {
    super.initState();
    _loadLocal();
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
      _message('已匯入 ${imported.length} 筆商品；目前保存在此 Windows 使用者的資料區。');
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

  Future<void> _accounts() async {
    final users = await LocalAccounts.read();
    final email = TextEditingController();
    final displayName = TextEditingController();
    final password = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(builder: (context, updateDialog) => AlertDialog(
        title: const Text('本機帳號管理'),
        content: SizedBox(width: 540, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          ...users.entries.map((entry) => ListTile(
            title: Text('${entry.value['name']} · ${entry.key}'),
            subtitle: Text('${entry.value['role'] == 'admin' ? '管理員' : '操作人員'} · ${entry.value['enabled'] == true ? '啟用' : '已停用'}'),
            trailing: entry.key == widget.accountId
                ? const Text('目前登入')
                : IconButton(
                    icon: Icon(entry.value['enabled'] == true ? Icons.block : Icons.check_circle_outline),
                    tooltip: entry.value['enabled'] == true ? '停用' : '重新啟用',
                    onPressed: () async {
                      entry.value['enabled'] = entry.value['enabled'] != true;
                      await LocalAccounts.write(users);
                      await _audit('變更本機帳號狀態', '${entry.key} · ${entry.value['enabled'] == true ? '啟用' : '停用'}');
                      updateDialog(() {});
                    },
                  ),
          )),
          const Divider(),
          TextField(controller: email, decoration: const InputDecoration(labelText: '新增帳號 Email')),
          TextField(controller: displayName, decoration: const InputDecoration(labelText: '姓名')),
          TextField(controller: password, obscureText: true, decoration: const InputDecoration(labelText: '初始密碼（至少 10 字元）')),
        ]))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('完成')),
          FilledButton(
            onPressed: () async {
              final id = email.text.trim().toLowerCase();
              if (id.isEmpty || displayName.text.trim().isEmpty || password.text.length < 10 || users.containsKey(id)) {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('請填妥資料、密碼至少 10 字元，且帳號不可重複。')));
                return;
              }
              users[id] = {
                'name': displayName.text.trim(), 'role': 'staff', 'enabled': true, ...LocalAccounts.hash(password.text),
              };
              await LocalAccounts.write(users);
              await _audit('新增本機操作人員', id);
              updateDialog(() {});
              email.clear(); displayName.clear(); password.clear();
            },
            child: const Text('新增操作人員'),
          ),
        ],
      )),
    );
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
            if (widget.account['role'] == 'admin') IconButton(
              tooltip: '帳號管理', onPressed: _accounts, icon: const Icon(Icons.manage_accounts_outlined),
            ),
            IconButton(
              tooltip: '登出',
              onPressed: () => Navigator.of(context).pushAndRemoveUntil(
                MaterialPageRoute(builder: (_) => const Gate()), (_) => false,
              ),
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
        Text('本機商品 ${products.length} 筆 · 勾選 ${selected.length} 筆批次修改'),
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
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('雲端同步', style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 8),
          const Card(child: Padding(
            padding: EdgeInsets.all(20),
            child: Text('尚未連接商品雲端 API。現行 API 使用手機共用通行碼，沒有授權人員個人登入、管理員停用或操作稽核端點；為避免把共用密鑰包進 EXE，雲端下載與上傳目前停用。'),
          )),
          const SizedBox(height: 12),
          Text('本機草稿商品：${products.length} 筆'),
          const Text('可先用 CSV 匯入／匯出測試資料；本機帳號不會同步到其他電腦。'),
        ]),
      );
}

