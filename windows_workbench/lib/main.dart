import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'product.dart';
import 'updater.dart';

const brand = Color(0xFF246B5E);
const compareUpColor = Color(0xFFB3261E);
const compareDownColor = Color(0xFF1F5FBF);
const compareWarnColor = Color(0xFFB26A00);
const _secureStorage = FlutterSecureStorage();

/// Windows 作業台版本，發新版時一起改。
const String appVersion = '0.3.15';
int _asInt(Object? value) => int.tryParse('${value ?? ''}') ?? double.tryParse('${value ?? ''}')?.round() ?? 0;
double _asDouble(Object? value) => double.tryParse('${value ?? ''}') ?? 0;

/// 盤點台手機資料介面：Windows 用員工登入憑證走同一套，不用手機通行碼。
const String apiBase = 'https://app-api.cubelv.com';
const String pluginDir = '5c835331cc7f8de0ff031679';
const String memberId = '6a863eb1024ce0476d61dc';
final Uri mobileUri = Uri.parse('$apiBase/webhook/$memberId/$pluginDir/mobile');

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

/// 打盤點台 mobile 資料介面：帶員工登入憑證，後端驗過就放行。
class WorkbenchApi {
  static Future<Map<String, dynamic>> call(Map<String, dynamic> body) async {
    final token = await WorkbenchAuth.token();
    if (token == null || token.isEmpty) throw StateError('登入已失效，請重新登入。');
    final response = await http
        .post(mobileUri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({...body, 'workbenchToken': token}))
        .timeout(const Duration(seconds: 120));
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map) throw StateError('雲端回應格式不對（HTTP ${response.statusCode}）');
    return Map<String, dynamic>.from(decoded);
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
      } catch (_) {}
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
                const Text('由公司管理者授權；登入後可下載最新商品庫、比對修改並上傳。', textAlign: TextAlign.center),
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
                Text('版本 $appVersion · 登入後會自動檢查更新',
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
  String notice = '請先下載最新商品庫資料。';
  List<StockItem> items = [];
  List<StockItem> baseline = [];
  String sourcePlatform = 'CubeLV 盤點台';
  String sourceDatabase = '';
  int? loadedAt;
  int? sourceGeneratedAt;
  bool ready = false;
  bool busy = false;
  int pendingCount = 0;
  final selected = <String>{};
  final search = TextEditingController();
  List<SelectionCard> cards = [];
  bool cardsLoading = false;
  String cardsNotice = '';

  // 盤點單分頁：清單、明細與填實盤數量（跟手機 App 共用同一套雲端資料）
  List<StockCountSheet> countSheets = [];
  bool countsLoading = false;
  String countsNotice = '';
  String countsSeason = '';
  StockCountSheet? openCount;
  List<StockCountLine> countLines = [];
  bool countDetailLoading = false;
  String countDetailNotice = '';
  String countDetailSearch = '';
  String countDetailFilter = 'all';

  // 出貨對點：上傳出貨單（Excel／PDF／截圖）、看清單與狀態
  List<Map<String, dynamic>> shipOrders = [];
  bool shipLoading = false;
  bool shipUploading = false;
  String shipNotice = '';
  String shipDate = '';
  String? savingCountLineId;

  // 價格即時比對表：上傳蝦皮匯出檔與原始 Excel，跟盤點表現有價差
  bool compareLoaded = false;
  bool compareLoading = false;
  String compareNotice = '';
  String compareUploading = '';
  bool compareExporting = false;
  String compareBusyKey = '';
  Map<String, dynamic>? compareShopeeMeta;
  Map<String, dynamic>? compareOriginalMeta;
  Map<String, dynamic> compareSummary = {};
  List<Map<String, dynamic>> compareRows = [];
  String compareFilter = 'diff';
  String compareQuery = '';
  int compareLimit = 200;
  final compareSearch = TextEditingController();

  Timer? _sessionTimer;
  bool _sessionCheckRunning = false;
  bool _checkingUpdate = false;
  bool _downloading = false;
  double _downloadProgress = 0;
  WorkbenchUpdateInfo? _latest;
  bool _updateAvailable = false;
  String _updateMessage = '尚未檢查更新。';

  // 現場建檔表單
  final createBarcode = TextEditingController();
  final createName = TextEditingController();
  final createModel = TextEditingController();
  final createLocation = TextEditingController();
  final createCost = TextEditingController();
  final createPrice = TextEditingController();
  final createNote = TextEditingController();
  final createBuyUrl = TextEditingController();
  final createSource = TextEditingController();
  List<String> createPhotos = [];

  // 綁條碼表單
  final bindCode = TextEditingController();
  final bindBarcode = TextEditingController();
  final bindSource = TextEditingController();

  String get _itemsKey => 'workbench_stock_items_v1_${widget.accountId}';
  String get _baselineKey => 'workbench_stock_baseline_v1_${widget.accountId}';
  String get _platformKey => 'workbench_master_platform_v1_${widget.accountId}';
  String get _databaseKey => 'workbench_master_database_v1_${widget.accountId}';
  String get _loadedKey => 'workbench_master_loaded_v1_${widget.accountId}';
  String get _generatedKey => 'workbench_master_generated_v1_${widget.accountId}';

  @override
  void initState() {
    super.initState();
    _loadLocal();
    _sessionTimer = Timer.periodic(const Duration(minutes: 1), (_) => _checkCentralSession());
    WorkbenchUpdater.logSync('開啟 Windows 商品作業台 $appVersion');
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final outcome = await WorkbenchUpdater.consumeOutcome();
      if (outcome != null && mounted) {
        await WorkbenchUpdater.log('上次更新結果：${outcome.success ? '成功' : '失敗'}｜to=${outcome.toVersion}｜${outcome.detail}${outcome.scriptSilent ? '（更新腳本沒有回報）' : ''}');
        if (outcome.success) {
          _message('已更新到 ${WorkbenchUpdater.currentVersion}');
          _uploadUpdateLog(reason: '更新成功（到 ${outcome.toVersion.isEmpty ? WorkbenchUpdater.currentVersion : outcome.toVersion}）');
        } else {
          final reason = outcome.detail.isEmpty ? '更新失敗' : '更新失敗：${outcome.detail}';
          _uploadUpdateLog(reason: reason);
          if (!mounted) return;
          await showDialog<void>(
            context: context,
            builder: (dialogContext) => AlertDialog(
              title: const Text('上次更新沒有完成'),
              content: SizedBox(
                width: 520,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(outcome.scriptSilent
                        ? '作業台關閉後，更新程式沒有留下任何結果——可能是被防毒或系統擋住、根本沒執行，或更新檔沒跑完。'
                        : '更新程式回報：${outcome.detail}'),
                    const SizedBox(height: 10),
                    SelectableText('目前版本：${WorkbenchUpdater.currentVersion}${outcome.toVersion.isEmpty ? '' : '（原本要更新到 ${outcome.toVersion}）'}'),
                    const SizedBox(height: 6),
                    SelectableText('更新紀錄檔：${WorkbenchUpdater.logPath}', style: const TextStyle(fontSize: 12, color: Colors.black54)),
                    const SizedBox(height: 6),
                    const Text('按「查看更新紀錄」可以看每一步發生什麼；按「上傳紀錄給我們」會把紀錄傳回盤點台，我們就看得到。', style: TextStyle(fontSize: 12, color: Colors.black54)),
                  ],
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('關閉')),
                OutlinedButton(
                  onPressed: () => showUpdateLogDialog(context),
                  child: const Text('查看更新紀錄'),
                ),
                FilledButton(
                  onPressed: () {
                    _uploadUpdateLog(reason: reason);
                    Navigator.pop(dialogContext);
                  },
                  child: const Text('上傳紀錄給我們'),
                ),
              ],
            ),
          );
        }
      }
      if (mounted) await _checkUpdate(silent: true);
    });
  }

  @override
  void dispose() {
    _sessionTimer?.cancel();
    search.dispose();
    compareSearch.dispose();
    createBarcode.dispose();
    createName.dispose();
    createModel.dispose();
    createLocation.dispose();
    createCost.dispose();
    createPrice.dispose();
    createNote.dispose();
    createBuyUrl.dispose();
    createSource.dispose();
    bindCode.dispose();
    bindBarcode.dispose();
    bindSource.dispose();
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
    } catch (_) {} finally {
      _sessionCheckRunning = false;
    }
  }

  void _message(String text) {
    if (!mounted) return;
    setState(() => notice = text);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 4)));
  }

  Future<void> _checkUpdate({bool silent = false}) async {
    if (_checkingUpdate || !mounted) return;
    setState(() { _checkingUpdate = true; if (!silent) _updateMessage = '正在檢查更新…'; });
    try {
      final latest = await WorkbenchUpdater.checkLatest();
      final asset = latest.preferred;
      final hasNew = WorkbenchUpdater.compare(latest.version, WorkbenchUpdater.currentVersion) > 0 && asset != null;
      if (!mounted) return;
      setState(() {
        _latest = latest;
        _updateAvailable = hasNew;
        _updateMessage = hasNew
            ? '發現新版 ${latest.version}（目前 ${WorkbenchUpdater.currentVersion}），可一鍵下載更新。'
            : '目前已是最新版（${WorkbenchUpdater.currentVersion}，最新 ${latest.version}）。';
      });
      if (hasNew) _promptUpdate();
      else if (!silent) _message('目前已是最新版。');
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString().replaceFirst('Exception: ', '');
      await WorkbenchUpdater.log('檢查更新失敗：$msg');
      setState(() => _updateMessage = '檢查更新失敗：$msg');
      if (!silent) _message('檢查更新失敗：$msg');
    } finally {
      if (mounted) setState(() => _checkingUpdate = false);
    }
  }

  Future<void> _promptUpdate() async {
    final latest = _latest;
    final installer = latest?.preferred;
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
            Text('更新檔：${installer.name}$sizeText'),
            if (shownNotes.isNotEmpty) ...[
              const SizedBox(height: 12),
              const Text('版本說明：', style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              SelectableText(shownNotes),
            ],
            const SizedBox(height: 12),
            const Text('更新前建議先按「比對上傳」把修改同步上去。按下更新後會下載新版、驗證檔案完整、覆蓋舊版並自動重新開啟作業台，本機已下載的商品資料會保留。'),
          ],
        ))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, 'later'), child: const Text('稍後')),
          TextButton(onPressed: () => Navigator.pop(context, 'page'), child: const Text('看版本頁')),
          FilledButton(onPressed: () => Navigator.pop(context, 'update'), child: const Text('一鍵下載更新')),
        ],
      ),
    );
    if (action == 'page') await WorkbenchUpdater.openReleasesPage();
    if (action == 'update') await _downloadAndInstall();
  }

  Future<void> _uploadUpdateLog({String reason = '手動上傳更新紀錄'}) async {
    try {
      final logText = await WorkbenchUpdater.readLog(maxChars: 150000);
      if (logText.trim().isEmpty) {
        if (mounted) _message('目前沒有更新紀錄可以上傳。');
        return;
      }
      final result = await WorkbenchApi.call({
        'action': 'updateLog',
        'appVersion': appVersion,
        'result': reason,
        'log': logText,
      });
      if (result['ok'] == true) {
        await WorkbenchUpdater.log('更新紀錄已上傳到盤點台（${logText.length} 字）：$reason');
        if (mounted) _message('更新紀錄已上傳，我們看得到內容了。');
      } else {
        if (mounted) _message('上傳更新紀錄失敗：${result['error'] ?? '未知原因'}');
      }
    } catch (e) {
      final msg = e.toString().replaceFirst('Bad state: ', '');
      await WorkbenchUpdater.log('上傳更新紀錄失敗：$msg');
      if (mounted) _message('上傳更新紀錄失敗：$msg');
    }
  }

  Future<void> _downloadAndInstall() async {
    final latest = _latest;
    final portable = latest?.portable;
    final installer = latest?.installer;
    final asset = portable ?? installer;
    if (latest == null || asset == null || _downloading) return;
    setState(() { _downloading = true; _downloadProgress = 0; });
    await WorkbenchUpdater.log('使用者按下「一鍵下載更新」：$appVersion → ${latest.version}，檔案 ${asset.name}（${asset.size} bytes）');
    final progress = ValueNotifier<UpdateProgress>(
      UpdateProgress(stage: 0, message: '找到新版 ${latest.version}，準備下載 ${asset.name}'),
    );
    var dialogOpen = true;
    unawaited(showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => _UpdateProgressDialog(
        version: latest.version,
        progress: progress,
        onClose: () {
          if (dialogOpen) {
            dialogOpen = false;
            Navigator.of(dialogContext).pop();
          }
        },
      ),
    ));
    await Future<void>.delayed(const Duration(milliseconds: 250));
    void closeProgress() {
      if (!dialogOpen || !mounted) return;
      dialogOpen = false;
      Navigator.of(context, rootNavigator: true).pop();
    }

    String? extractedDir;
    String? downloadedPath;
    try {
      final path = await WorkbenchUpdater.download(
        asset,
        onProgress: (received, total) {
          final totalBytes = total > 0 ? total : asset.size;
          final double? ratio = totalBytes > 0 ? (received / totalBytes).clamp(0.0, 1.0).toDouble() : null;
          if (mounted && ratio != null) {
            final r = ratio;
            setState(() => _downloadProgress = r);
          }
          final pct = ratio == null ? '?' : (ratio * 100).toStringAsFixed(0);
          final mb = (received / 1048576).toStringAsFixed(1);
          final totalMb = totalBytes > 0 ? (totalBytes / 1048576).toStringAsFixed(1) : '?';
          progress.value = UpdateProgress(stage: 1, message: '下載更新檔中… $pct%（$mb / $totalMb MB）', fraction: ratio);
        },
        onStage: (stage, message) {
          progress.value = UpdateProgress(stage: stage, message: message, fraction: 1.0);
        },
      );
      downloadedPath = path;
      if (!mounted) return;
      setState(() { _downloading = false; _downloadProgress = 0; });
      if (portable != null) {
        progress.value = const UpdateProgress(stage: 3, message: '正在解開更新檔…');
        extractedDir = await WorkbenchUpdater.extractPortable(path);
        await WorkbenchUpdater.log('更新檔已解開：$extractedDir');
        // 檔案可能不少，給解壓縮訊息一點時間讓畫面更新
        await Future<void>.delayed(const Duration(milliseconds: 120));
      }
      progress.value = const UpdateProgress(stage: 4, message: '檔案已準備完成', fraction: 1.0);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      closeProgress();
    } catch (e) {
      final msg = e.toString().replaceFirst('Exception: ', '').replaceFirst('Bad state: ', '');
      await WorkbenchUpdater.log('下載或準備更新失敗：$msg');
      if (mounted) {
        setState(() { _downloading = false; _downloadProgress = 0; });
        progress.value = UpdateProgress(
          stage: progress.value.stage,
          message: '更新沒完成：$msg',
          failed: true,
        );
      }
      return;
    }
    if (!mounted) return;
    if (portable != null && extractedDir != null) {
      final go = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          title: const Text('下載完成，開始更新'),
          content: const Text('新版檔案已下載、驗證並解開完成。\n按下「立即更新」會先關閉作業台，接著打開「更新進度」視窗換上新版檔案（看得到目前換到第幾個檔案），換好自動重新開啟，本機資料和下載的商品都會保留。'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('稍後再更新')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('立即更新')),
          ],
        ),
      );
      if (go == true) {
        if (!mounted) return;
        unawaited(showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (dialogContext) => AlertDialog(
            title: const Text('正在啟動更新程式'),
            content: SizedBox(
              width: 460,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('會先關閉作業台，接著打開「更新進度」視窗換上新版檔案，換好自動重新開啟。'),
                  const SizedBox(height: 12),
                  const LinearProgressIndicator(),
                  const SizedBox(height: 12),
                  Text('更新紀錄：${WorkbenchUpdater.logPath}', style: const TextStyle(fontSize: 12, color: Colors.black54)),
                ],
              ),
            ),
          ),
        ));
        await Future<void>.delayed(const Duration(milliseconds: 300));
        try {
          await WorkbenchUpdater.applyPortableUpdate(extractedDir, toVersion: latest.version);
        } catch (e) {
          await WorkbenchUpdater.log('啟動更新程式失敗：$e');
          if (mounted) {
            Navigator.of(context, rootNavigator: true).pop();
            _message('啟動更新程式失敗：${e.toString().replaceFirst('Exception: ', '')}（可按「查看更新紀錄」）');
          }
        }
      } else {
        await WorkbenchUpdater.log('使用者按「稍後再更新」，暫停套用 ${latest.version}');
        _message('新版檔案已準備好，可以再按「檢查更新」重新更新。');
      }
      return;
    }
    final go = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('下載完成，開始安裝'),
        content: Text('安裝程式已下載：${asset.name}\n按下「開始安裝」會關閉作業台並啟動安裝程式，請跟著安裝精靈完成安裝。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('稍後自己裝')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('開始安裝')),
        ],
      ),
    );
    if (go == true) {
      await WorkbenchUpdater.log('開始執行安裝程式：$downloadedPath');
      await WorkbenchUpdater.launchInstaller(downloadedPath ?? '');
    } else {
      await WorkbenchUpdater.log('使用者暫時不執行安裝程式：$downloadedPath');
      _message('安裝檔已下載，稍後可手動執行。');
    }
  }

  Future<void> _loadLocal() async {
    final prefs = await SharedPreferences.getInstance();
    try {
      final raw = prefs.getString(_itemsKey);
      final rawBase = prefs.getString(_baselineKey);
      if (raw != null && raw.isNotEmpty) {
        items = (jsonDecode(raw) as List)
            .map((row) => StockItem.fromMap(Map<String, dynamic>.from(row as Map)))
            .where((item) => item.code.isNotEmpty)
            .toList();
      }
      if (rawBase != null && rawBase.isNotEmpty) {
        baseline = (jsonDecode(rawBase) as List)
            .map((row) => StockItem.fromMap(Map<String, dynamic>.from(row as Map)))
            .where((item) => item.code.isNotEmpty)
            .toList();
      }
      sourcePlatform = prefs.getString(_platformKey) ?? sourcePlatform;
      sourceDatabase = prefs.getString(_databaseKey) ?? '';
      loadedAt = prefs.getInt(_loadedKey);
      sourceGeneratedAt = prefs.getInt(_generatedKey);
      ready = items.isNotEmpty;
      pendingCount = computeItemDiffs(items, baseline).length;
      if (ready) notice = '已載入本機保存的 ${items.length} 筆商品；可離線查詢，連線後再下載最新。';
    } catch (_) {}
    if (mounted) setState(() {});
    if (ready) _loadCards();
  }

  Future<void> _saveLocal() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_itemsKey, jsonEncode(items.map((item) => item.toJson()).toList()));
    await prefs.setString(_baselineKey, jsonEncode(baseline.map((item) => item.toJson()).toList()));
    await prefs.setString(_platformKey, sourcePlatform);
    await prefs.setString(_databaseKey, sourceDatabase);
    if (loadedAt != null) await prefs.setInt(_loadedKey, loadedAt!);
    if (sourceGeneratedAt != null) await prefs.setInt(_generatedKey, sourceGeneratedAt!);
  }

  Future<void> _download() async {
    if (busy) return;
    if (ready) {
      final localOnly = items.where((item) => item.isLocalOnly).length;
      final localPhotos = items.fold<int>(0, (sum, item) => sum + item.photosLocal.length);
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('重新下載商品資料'),
          content: Text(localOnly > 0 || localPhotos > 0
              ? '這台電腦還有 $localOnly 筆新商品、$localPhotos 張照片還沒上傳。重新下載會蓋掉這些，先按「比對上傳」同步完再下載。\n\n確定還是要下載嗎？'
              : '下載完成會取代這台電腦的商品資料，還沒上傳的修改會不見，確定要繼續嗎？'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('繼續下載')),
          ],
        ),
      );
      if (confirmed != true) return;
    }
    setState(() { busy = true; notice = '正在從盤點台下載最新商品…'; });
    try {
      final result = await WorkbenchApi.call({'action': 'export'});
      if (result['ok'] != true) throw StateError('${result['error'] ?? '下載失敗'}');
      final rows = (result['rows'] as List?) ?? <dynamic>[];
      final downloaded = rows
          .map((row) => StockItem.fromRow((row as List).cast<Object?>()))
          .where((item) => item.code.isNotEmpty)
          .toList();
      if (downloaded.isEmpty) throw StateError('雲端目前沒有商品資料');
      final sourceRaw = result['source'];
      final source = sourceRaw is Map ? Map<String, dynamic>.from(sourceRaw) : <String, dynamic>{};
      final now = DateTime.now().millisecondsSinceEpoch;
      sourcePlatform = '${source['platform'] ?? 'CubeLV 盤點台'}';
      sourceDatabase = '${source['database'] ?? ''}';
      loadedAt = now;
      final generated = int.tryParse('${source['generatedAt'] ?? result['generatedAt'] ?? now}') ?? now;
      sourceGeneratedAt = generated;
      items = downloaded;
      baseline = downloaded.map((item) => StockItem.fromMap(Map<String, dynamic>.from(item.toJson()))).toList();
      selected.clear();
      ready = true;
      pendingCount = 0;
      await _saveLocal();
      _message('已從「$sourcePlatform${sourceDatabase.isEmpty ? '' : ' · $sourceDatabase'}」下載 ${downloaded.length} 筆商品。');
      _loadCards();
    } catch (e) {
      _message('下載失敗，原有資料未更動：$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  StockItem? _find(String input) => findProduct(items, input);

  /// 打開購買連結（Windows 預設瀏覽器），並告訴盤點台剛點開這一筆，之後的截圖才會對到這筆商品
  Future<void> _openBuyUrl(StockItem item, String url) async {
    final trimmed = url.trim();
    if (trimmed.isEmpty) {
      _message('這筆沒有填購買網址');
      return;
    }
    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
      _message('購買網址要從 http:// 或 https:// 開始');
      return;
    }
    try {
      await Process.run('rundll32', ['url.dll,FileProtocolHandler', trimmed]);
      try {
        await WorkbenchApi.call({
          'action': 'recordShotLink',
          'itemId': item.id,
          'code': item.code,
          'at': DateTime.now().millisecondsSinceEpoch,
        });
      } catch (_) {
        // 記錄失敗不影響已經打開的網頁
      }
      _message('已打開連結；截好畫面後按「抓截圖」，或按截圖熱鍵（Ctrl+Shift+S）後按「收回截圖並讀價」。');
    } catch (error) {
      _message('打不開連結：$error');
    }
  }

  /// 收回截圖並讀價：把電腦截圖熱鍵傳到雲端的截圖收回來，看圖讀價、比對規格後寫回盤點台
  Future<String> _syncShotsFromCloud() async {
    try {
      final result = await WorkbenchApi.call({'action': 'syncShots'});
      if (result['ok'] != true) throw StateError('${result['error'] ?? '收回截圖失敗'}');
      final added = _asInt(result['added']);
      final filled = _asInt(result['filled']);
      final specPending = _asInt(result['specPending']);
      final unmatched = _asInt(result['unmatched']);
      final remaining = _asInt(result['remaining']);
      final updated = result['updated'];
      if (updated is List) {
        for (final raw in updated) {
          if (raw is! Map) continue;
          final row = Map<String, dynamic>.from(raw);
          final id = '${row['id'] ?? ''}'.trim();
          final code = '${row['code'] ?? ''}'.trim().toUpperCase();
          var index = id.isEmpty ? -1 : items.indexWhere((one) => one.id == id);
          if (index < 0 && code.isNotEmpty) index = items.indexWhere((one) => one.code.trim().toUpperCase() == code);
          if (index < 0) continue;
          final one = items[index];
          one
            ..buyPrice = _asDouble(row['buyPrice'])
            ..buyCurrency = '${row['buyCurrency'] ?? ''}'
            ..buyPriceStatus = '${row['buyPriceStatus'] ?? '未比價'}'
            ..buyPriceNote = '${row['buyPriceNote'] ?? ''}'
            ..buyPriceCheckedAt = _asInt(row['buyPriceCheckedAt']);
        }
        await _saveLocal();
        if (mounted) setState(() {});
      }
      final parts = <String>['新收回 $added 張'];
      if (filled > 0) parts.add('讀到價 $filled 筆');
      if (specPending > 0) parts.add('$specPending 筆規格不符未寫入');
      if (unmatched > 0) parts.add('$unmatched 張對不到商品');
      if (remaining > 0) parts.add('還有 $remaining 張，再按一次');
      if (added == 0 && unmatched == 0) parts.add('目前沒有新截圖');
      return parts.join('，');
    } catch (error) {
      return '收回截圖失敗：$error';
    }
  }

  /// 在自己電腦抓目前畫面（全部螢幕）成 JPEG：用 Windows 內建的 PowerShell 截圖，不裝額外套件
  Future<List<int>?> _captureScreenJpeg() async {
    final ts = DateTime.now().millisecondsSinceEpoch;
    final path = '${Directory.systemTemp.path}\\cubelv_shot_$ts.jpg';
    final script = <String>[
      'Add-Type -AssemblyName System.Windows.Forms',
      'Add-Type -AssemblyName System.Drawing',
      'try {',
      "  Add-Type @'",
      'using System.Runtime.InteropServices;',
      'public class CubelvDpi { [DllImport("user32.dll")] public static extern bool SetProcessDPIAware(); }',
      "'@",
      '  [CubelvDpi]::SetProcessDPIAware() | Out-Null',
      '} catch {}',
      r'$bounds = [System.Windows.Forms.SystemInformation]::VirtualScreen',
      r'$bmp = New-Object System.Drawing.Bitmap $bounds.Width, $bounds.Height',
      r'$g = [System.Drawing.Graphics]::FromImage($bmp)',
      r'$g.CopyFromScreen($bounds.Location, [System.Drawing.Point]::Empty, $bounds.Size)',
      r'$g.Dispose()',
      r'$max = 1600',
      r'$w = $bmp.Width; $h = $bmp.Height',
      r'if ([Math]::Max($w, $h) -gt $max) {',
      r'  $ratio = $max / [Math]::Max($w, $h)',
      r'  $nw = [int]($w * $ratio); $nh = [int]($h * $ratio)',
      r'  $resized = New-Object System.Drawing.Bitmap $nw, $nh',
      r'  $g2 = [System.Drawing.Graphics]::FromImage($resized)',
      r'  $g2.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic',
      r'  $g2.DrawImage($bmp, 0, 0, $nw, $nh)',
      r'  $g2.Dispose(); $bmp.Dispose(); $bmp = $resized',
      r'}',
      r"$codec = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object { $_.MimeType -eq 'image/jpeg' }",
      r'$params = New-Object System.Drawing.Imaging.EncoderParameters 1',
      r'$params.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter ([System.Drawing.Imaging.Encoder]::Quality, [long]85)',
      r"$bmp.Save('__PATH__', $codec, $params)",
      r'$bmp.Dispose()',
      r"Write-Output 'ok'",
    ].join('\n').replaceAll('__PATH__', path.replaceAll("'", "''"));
    try {
      final result = await Process.run('powershell', ['-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-Command', script]);
      if (result.exitCode != 0) return null;
      final file = File(path);
      if (!file.existsSync()) return null;
      final bytes = await file.readAsBytes();
      try { await file.delete(); } catch (_) {}
      if (bytes.isEmpty) return null;
      return bytes;
    } catch (_) {
      return null;
    }
  }

  /// 抓截圖：先把這筆商品記成剛點開（截圖才會對到它），截目前畫面、傳到雲端截圖佇列，再收回來讀價
  Future<String> _captureAndRead(StockItem item) async {
    try {
      final linkedAt = DateTime.now().millisecondsSinceEpoch;
      try {
        await WorkbenchApi.call({'action': 'recordShotLink', 'itemId': item.id, 'code': item.code, 'at': linkedAt});
      } catch (_) {
        // 記錄對應失敗不擋截圖
      }
      final shot = await _captureScreenJpeg();
      if (shot == null) return '抓截圖失敗：畫面截不下來（請確認這台電腦不是鎖定畫面）';
      final now = DateTime.now().millisecondsSinceEpoch;
      final upload = await WorkbenchApi.call({
        'action': 'uploadShot',
        'imageBase64': base64Encode(shot),
        'mimeType': 'image/jpeg',
        'ts': now > linkedAt ? now : linkedAt + 1,
        'source': 'windows',
        'name': 'shot_windows_$now.jpg',
        'pageTitle': item.name,
        'operator': 'Windows作業台',
      });
      if (upload['ok'] != true) return '抓截圖失敗：${upload['error'] ?? '截圖沒存進雲端'}';
      final message = await _syncShotsFromCloud();
      if (message.startsWith('收回截圖失敗')) return message;
      return '已抓截圖並讀價：$message';
    } catch (error) {
      return '抓截圖失敗：$error';
    }
  }

  Future<void> _editItem(StockItem item) async {
    final name = TextEditingController(text: item.name);
    final model = TextEditingController(text: item.model);
    final keywords = TextEditingController(text: item.keywords);
    final brand = TextEditingController(text: item.brandName);
    final zone = TextEditingController(text: item.stockZone);
    final location = TextEditingController(text: item.location);
    final qty = TextEditingController(text: '${item.systemQty}');
    final cost = TextEditingController(text: item.cost == 0 ? '' : '${item.cost}');
    final price = TextEditingController(text: item.price == 0 ? '' : '${item.price}');
    final minPrice = TextEditingController(text: item.minPrice == 0 ? '' : '${item.minPrice}');
    final status = TextEditingController(text: item.status);
    final barcodeGroups = barcodeEntriesOf(item)
        .map((entry) => (
              source: TextEditingController(text: entry.source),
              barcode: TextEditingController(text: entry.barcode),
            ))
        .toList();
    final note = TextEditingController(text: item.note);
    final buyUrl = TextEditingController(text: item.buyUrl);
    final shopee = ValueNotifier<bool>(item.shopeeListed);
    final ruten = ValueNotifier<bool>(item.rutenListed);
    final ok = await showDialog<dynamic>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(builder: (context, updateDialog) => AlertDialog(
        title: Text('編輯 ${item.code}'),
        content: SizedBox(width: 560, child: SingleChildScrollView(child: Column(children: [
          TextField(controller: name, decoration: const InputDecoration(labelText: '品名', border: OutlineInputBorder())),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: TextField(controller: model, decoration: const InputDecoration(labelText: '型號', border: OutlineInputBorder()))),
            const SizedBox(width: 8),
            Expanded(child: TextField(controller: brand, decoration: const InputDecoration(labelText: '廠牌', border: OutlineInputBorder()))),
          ]),
          const SizedBox(height: 8),
          TextField(controller: keywords, decoration: const InputDecoration(labelText: '關鍵詞', border: OutlineInputBorder())),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: TextField(controller: zone, decoration: const InputDecoration(labelText: '庫存區', border: OutlineInputBorder()))),
            const SizedBox(width: 8),
            Expanded(child: TextField(controller: location, decoration: const InputDecoration(labelText: '庫存位置', border: OutlineInputBorder()))),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: TextField(controller: qty, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '系統庫存', border: OutlineInputBorder()))),
            const SizedBox(width: 8),
            Expanded(child: TextField(controller: cost, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '採購價', border: OutlineInputBorder()))),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: TextField(controller: price, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '售價', border: OutlineInputBorder()))),
            const SizedBox(width: 8),
            Expanded(child: TextField(controller: minPrice, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '最低售價', border: OutlineInputBorder()))),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: TextField(controller: status, decoration: const InputDecoration(labelText: '狀態', border: OutlineInputBorder()))),
            ValueListenableBuilder<bool>(
              valueListenable: shopee,
              builder: (_, value, __) => Row(mainAxisSize: MainAxisSize.min, children: [
                Checkbox(value: value, onChanged: (next) => updateDialog(() => shopee.value = next == true)),
                const Text('蝦皮'),
              ]),
            ),
            ValueListenableBuilder<bool>(
              valueListenable: ruten,
              builder: (_, value, __) => Row(mainAxisSize: MainAxisSize.min, children: [
                Checkbox(value: value, onChanged: (next) => updateDialog(() => ruten.value = next == true)),
                const Text('露天'),
              ]),
            ),
          ]),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: Text('進貨來源條碼', style: TextStyle(fontWeight: FontWeight.w600)),
          ),
          const SizedBox(height: 6),
          for (var index = 0; index < barcodeGroups.length; index++)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(children: [
                Expanded(
                  child: TextField(
                    controller: barcodeGroups[index].source,
                    decoration: InputDecoration(
                      labelText: barcodeGroups.length > 1 ? '來源店家 ${index + 1}' : '來源店家',
                      hintText: '例如 泉友五金',
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: barcodeGroups[index].barcode,
                    decoration: InputDecoration(
                      labelText: barcodeGroups.length > 1 ? '店家條碼 ${index + 1}' : '店家條碼',
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ),
                if (barcodeGroups.length > 1)
                  IconButton(
                    tooltip: '移除這組',
                    onPressed: () {
                      updateDialog(() => barcodeGroups.removeAt(index));
                    },
                    icon: const Icon(Icons.delete_outline),
                  ),
              ]),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: () => updateDialog(() {
                barcodeGroups.add((
                  source: TextEditingController(),
                  barcode: TextEditingController(),
                ));
              }),
              icon: const Icon(Icons.add),
              label: const Text('新增來源店家'),
            ),
          ),
          const SizedBox(height: 8),
          TextField(controller: note, decoration: const InputDecoration(labelText: '備註', border: OutlineInputBorder())),
          const SizedBox(height: 8),
          TextField(controller: buyUrl, decoration: const InputDecoration(labelText: '購買網址', border: OutlineInputBorder())),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            OutlinedButton.icon(
              onPressed: () => _openBuyUrl(item, buyUrl.text),
              icon: const Icon(Icons.open_in_new, size: 18),
              label: const Text('打開購買連結'),
            ),
            OutlinedButton.icon(
              onPressed: () async {
                final message = await _captureAndRead(item);
                updateDialog(() {});
                _message(message);
              },
              icon: const Icon(Icons.screenshot_monitor, size: 18),
              label: const Text('抓截圖'),
            ),
            OutlinedButton.icon(
              onPressed: () async {
                final message = await _syncShotsFromCloud();
                updateDialog(() {});
                _message(message);
              },
              icon: const Icon(Icons.photo_camera_back_outlined, size: 18),
              label: const Text('收回截圖並讀價'),
            ),
          ]),
          const SizedBox(height: 4),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              item.buyPrice > 0 || item.buyPriceStatus != '未比價'
                  ? '通路價：${item.buyPrice > 0 ? '${item.buyCurrency.isEmpty ? '' : '${item.buyCurrency} '}${item.buyPrice % 1 == 0 ? item.buyPrice.toStringAsFixed(0) : item.buyPrice}' : '—'}｜${item.buyPriceStatus}${item.buyPriceNote.isEmpty ? '' : '\n${item.buyPriceNote}'}'
                  : '尚未比價；打開連結後按「抓截圖」抓目前畫面（或用截圖熱鍵 Ctrl+Shift+S），再按「收回截圖並讀價」。',
              style: const TextStyle(fontSize: 12, color: Colors.black54),
            ),
          ),
          const SizedBox(height: 8),
          Align(alignment: Alignment.centerLeft, child: Text('照片：雲端 ${item.photos.length} 張 · 待上傳 ${item.photosLocal.length} 張')),
          const SizedBox(height: 4),
          Wrap(spacing: 8, children: [
            OutlinedButton.icon(onPressed: () => Navigator.pop(dialogContext, 'photos'), icon: const Icon(Icons.add_photo_alternate_outlined), label: const Text('選擇照片')),
            if (item.photosLocal.isNotEmpty)
              TextButton(onPressed: () => Navigator.pop(dialogContext, 'clear-photos'), child: const Text('清除待上傳照片')),
          ]),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: () => Navigator.pop(dialogContext, 'price-checked'),
              icon: const Icon(Icons.price_check),
              label: Text(item.priceCheckedAt > 0 ? '已盤價完成（再按更新時間並儲存）' : '盤價完成'),
            ),
          ),
          if (item.priceCheckedAt > 0)
            Align(
              alignment: Alignment.centerLeft,
              child: Text('盤價完成：${fmtDateTime(item.priceCheckedAt)}${item.priceCheckedBy.isEmpty ? '' : ' · ${item.priceCheckedBy}'}', style: const TextStyle(fontSize: 12, color: Colors.black54)),
            ),
        ]))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('儲存')),
        ],
      )),
    );
    if (ok == 'photos') {
      final picked = await FilePicker.platform.pickFiles(type: FileType.image, allowMultiple: true);
      if (picked != null) {
        final paths = picked.files.map((file) => file.path ?? '').where((path) => path.isNotEmpty).toList();
        if (paths.isNotEmpty) {
          item.photosLocal = [...item.photosLocal, ...paths];
          await _saveLocal();
          if (mounted) setState(() => pendingCount = computeItemDiffs(items, baseline).length);
          _message('已加入 ${paths.length} 張待上傳照片。');
        }
      }
      return;
    }
    if (ok == 'clear-photos') {
      item.photosLocal = [];
      await _saveLocal();
      if (mounted) setState(() => pendingCount = computeItemDiffs(items, baseline).length);
      return;
    }
    final priceChecked = ok == 'price-checked';
    if (ok != true && !priceChecked) return;
    final mergedBarcodes = mergeBarcodeEntries(barcodeGroups
        .map((group) => BarcodeEntry(barcode: group.barcode.text, source: group.source.text)));
    item
      ..name = name.text.trim()
      ..model = model.text.trim()
      ..keywords = keywords.text.trim()
      ..brandName = brand.text.trim()
      ..stockZone = zone.text.trim()
      ..location = location.text.trim()
      ..systemQty = int.tryParse(qty.text.trim()) ?? item.systemQty
      ..cost = double.tryParse(cost.text.trim()) ?? 0
      ..price = double.tryParse(price.text.trim()) ?? 0
      ..minPrice = double.tryParse(minPrice.text.trim()) ?? 0
      ..status = status.text.trim().isEmpty ? '正常' : status.text.trim()
      ..barcodes = mergedBarcodes.barcodes
      ..note = note.text.trim()
      ..buyUrl = buyUrl.text.trim()
      ..shopeeListed = shopee.value
      ..rutenListed = ruten.value
      ..barcodeSources = mergedBarcodes.sources;
    if (priceChecked) {
      item.priceCheckedAt = DateTime.now().millisecondsSinceEpoch;
      item.priceCheckedBy = 'Windows作業台';
    }
    await _saveLocal();
    if (mounted) setState(() => pendingCount = computeItemDiffs(items, baseline).length);
    _message(priceChecked ? '已記下 ${item.code} 盤價完成；按「比對上傳」可先看差異再上傳。' : '已儲存 ${item.code} 的修改；按「比對上傳」可先看差異再上傳。');
  }

  Future<void> _batchEdit() async {
    if (selected.isEmpty) {
      _message('請先勾選要批次修改的商品');
      return;
    }
    const options = ['庫存位置', '狀態', '系統庫存', '採購價', '售價', '最低售價'];
    var field = options[0];
    final value = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(builder: (context, updateDialog) => AlertDialog(
        title: Text('批次修改 ${selected.length} 筆'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<String>(
            initialValue: field,
            items: options.map((entry) => DropdownMenuItem(value: entry, child: Text(entry))).toList(),
            onChanged: (next) { if (next != null) updateDialog(() => field = next); },
          ),
          const SizedBox(height: 8),
          TextField(controller: value, decoration: const InputDecoration(labelText: '套用值', border: OutlineInputBorder())),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('套用')),
        ],
      )),
    );
    if (ok != true) return;
    final text = value.text.trim();
    for (final item in items) {
      if (!selected.contains(item.code.toUpperCase())) continue;
      switch (field) {
        case '庫存位置':
          item.location = text;
          break;
        case '狀態':
          item.status = text.isEmpty ? '正常' : text;
          break;
        case '系統庫存':
          item.systemQty = int.tryParse(text) ?? item.systemQty;
          break;
        case '採購價':
          item.cost = double.tryParse(text) ?? item.cost;
          break;
        case '售價':
          item.price = double.tryParse(text) ?? item.price;
          break;
        case '最低售價':
          item.minPrice = double.tryParse(text) ?? item.minPrice;
          break;
      }
    }
    await _saveLocal();
    if (mounted) setState(() => pendingCount = computeItemDiffs(items, baseline).length);
    _message('已修改 ${selected.length} 筆商品的「$field」。');
  }

  Future<void> _openDiffAndUpload() async {
    if (busy || !ready) return;
    final diffs = computeItemDiffs(items, baseline);
    if (diffs.isEmpty) {
      _message('本次還沒有任何修改。');
      return;
    }
    for (final diff in diffs) {
      diff.selected = true;
    }
    var prefill = true;
    final picked = await showDialog<Set<String>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(builder: (context, updateDialog) => AlertDialog(
        title: Text('本次差異 ${diffs.length} 筆'),
        content: SizedBox(width: 640, height: 480, child: Column(children: [
          Row(children: [
            TextButton(onPressed: () { for (final diff in diffs) { diff.selected = true; } updateDialog(() {}); }, child: const Text('全選')),
            TextButton(onPressed: () { for (final diff in diffs) { diff.selected = false; } updateDialog(() {}); }, child: const Text('全不選')),
            const Spacer(),
            Row(children: [
              Checkbox(value: prefill, onChanged: (next) => updateDialog(() => prefill = next == true)),
              const Text('新商品預填選品資料卡'),
            ]),
          ]),
          Expanded(child: ListView.builder(
            itemCount: diffs.length,
            itemBuilder: (context, index) {
              final diff = diffs[index];
              return CheckboxListTile(
                value: diff.selected,
                onChanged: (next) => updateDialog(() => diff.selected = next == true),
                title: Text('${diff.isNew ? '【新增】' : ''}${diff.code} ${diff.item.name}'),
                subtitle: Text(diff.isNew ? '新商品，上傳後會建檔' : diff.fields.map((field) => '${field.label}：${field.from} → ${field.to}').join('\n')),
                isThreeLine: !diff.isNew && diff.fields.length > 1,
              );
            },
          )),
        ])),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(dialogContext, <String>{});
            },
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              final codes = <String>{};
              for (final diff in diffs) {
                if (diff.selected) codes.add(diff.code.toUpperCase());
              }
              Navigator.pop(dialogContext, codes);
            },
            child: const Text('上傳勾選的商品'),
          ),
        ],
      )),
    );
    if (picked == null || picked.isEmpty) {
      if (picked != null) _message('已取消，這次沒有上傳任何修改。');
      return;
    }
    await _uploadSelected(picked, prefillCard: prefill);
  }

  List<Object?> _rowWithPhotos(StockItem item, List<String> photos) {
    final row = item.toRow();
    row[20] = photos.join('|');
    return row;
  }

  Future<bool> _confirmCloudItem(StockItem expected) async {
    try {
      final result = await WorkbenchApi.call({'action': 'itemStatus', 'code': expected.code});
      if (result['ok'] != true || result['found'] != true || result['row'] is! List) return false;
      final actual = StockItem.fromRow((result['row'] as List).cast<Object?>());
      bool textMatches(String wanted, String received) => wanted.trim().isEmpty || wanted == received;
      final expectedBarcodes = expected.barcodes.toSet();
      final actualBarcodes = actual.barcodes.toSet();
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
          actual.lastCountedQty == expected.lastCountedQty &&
          actual.lastCountedAt == expected.lastCountedAt;
    } catch (_) {}
    return false;
  }

  Future<String?> _uploadOnePhoto(String path) async {
    final file = File(path);
    if (!file.existsSync()) throw StateError('找不到照片檔案：$path');
    final bytes = await file.readAsBytes();
    final dot = path.split('.').isNotEmpty ? path.split('.').last : 'jpg';
    final ext = dot.length <= 5 ? dot : 'jpg';

    final prepare = await WorkbenchApi.call({
      'action': 'photoPrepare',
      'name': '商品照片-${DateTime.now().millisecondsSinceEpoch}.$ext',
      'contentType': ext.toLowerCase() == 'png' ? 'image/png' : 'image/jpeg',
      'size': bytes.length,
    });
    if (prepare['ok'] != true) throw StateError('${prepare['error'] ?? '照片上傳位址取得失敗'}');
    final put = await http.put(
      Uri.parse('${prepare['uploadUrl']}'),
      headers: {'Content-Type': '${prepare['contentType'] ?? 'image/jpeg'}'},
      body: bytes,
    );
    if (put.statusCode < 200 || put.statusCode >= 300) throw StateError('照片上傳失敗（${put.statusCode}）');
    final done = await WorkbenchApi.call({'action': 'photoComplete', 'fileId': '${prepare['fileId']}'});
    if (done['ok'] != true) throw StateError('${done['error'] ?? '照片存檔失敗'}');
    return '${done['downloadURL']}';
  }

  Future<void> _uploadSelected(Set<String> codes, {bool prefillCard = true}) async {
    if (busy) return;
    final queue = codes.toList();
    setState(() => busy = true);
    var doneCount = 0;
    var photoCount = 0;
    String? failure;
    String? stoppedCode;
    BuildContext? dialogContext;
    final progress = ValueNotifier<String>('準備上傳…');
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        dialogContext = context;
        return AlertDialog(
          title: const Text('上傳到盤點台'),
          content: ValueListenableBuilder<String>(
            valueListenable: progress,
            builder: (_, value, __) => Text(value),
          ),
        );
      },
    );
    try {
      for (final code in queue) {
        StockItem? current;
        for (final item in items) {
          if (item.code.toUpperCase() == code) { current = item; break; }
        }
        if (current == null) { failure = '找不到這筆商品資料'; stoppedCode = code; break; }
        final label = current.name.isEmpty ? current.code : current.name;
        progress.value = '正在上傳「$label」（$doneCount／${queue.length}）…';
        try {
          final added = <String>[];
          final paths = current.photosLocal.where((path) => File(path).existsSync()).toList();
          for (var index = 0; index < paths.length; index++) {
            progress.value = '正在上傳「$label」照片 ${index + 1}／${paths.length}…';
            final url = await _uploadOnePhoto(paths[index]);
            if (url != null && url.isNotEmpty && !current.photos.contains(url)) added.add(url);
          }
          final allPhotos = [...current.photos, ...added];
          if (current.isLocalOnly) {
            final barcode = current.barcodes.isNotEmpty ? current.barcodes.first : '';
            final result = await WorkbenchApi.call({
              'action': 'createItem',
              'code': current.code,
              'barcode': barcode,
              'name': current.name,
              'cost': current.cost,
              'price': current.price,
              'source': barcode.isEmpty ? '' : (current.barcodeSources[barcode] ?? ''),
              'location': current.location,
              'model': current.model,
              'note': current.note,
              'photos': allPhotos,
            });
            if (result['ok'] != true) throw StateError('${result['error'] ?? '建檔失敗'}');
            final map = result['item'];
            if (map is Map) {
              final saved = StockItem.fromMap(Map<String, dynamic>.from(map));
              current.id = saved.id;
              current.photos = allPhotos;
              current.photosLocal = [];
            } else {
              current.photos = allPhotos;
              current.photosLocal = [];
            }
            if (prefillCard) {
              try { await WorkbenchApi.call({'action': 'prefillCard', 'code': current.code}); } catch (_) {}
            }
          } else {
            final result = await WorkbenchApi.call({
              'action': 'apply',
              'rows': [_rowWithPhotos(current, allPhotos)],
              'createMissing': true,
              'suppressMail': true,
              'prefillCard': prefillCard,
            });
            if (result['ok'] != true) throw StateError('${result['error'] ?? '寫回失敗'}');
            current.photos = allPhotos;
            current.photosLocal = [];
            if (!await _confirmCloudItem(current)) throw StateError('伺服器尚未確認商品已寫入');
          }
          final at = items.indexWhere((item) => item.code.toUpperCase() == code);
          if (at >= 0) {
            baseline.removeWhere((item) => item.code.toUpperCase() == code);
            baseline.add(StockItem.fromMap(Map<String, dynamic>.from(items[at].toJson())));
          }
          await _saveLocal();
          doneCount++;
          photoCount += added.length;
          if (mounted) setState(() => pendingCount = computeItemDiffs(items, baseline).length);
        } catch (e) {
          failure = '$e'.replaceFirst('Bad state: ', '');
          stoppedCode = code;
          break;
        }
      }
      if (failure == null) {
        try {
          await WorkbenchApi.call({
            'action': 'uploadComplete',
            'codes': queue,
            'batchId': '${DateTime.now().millisecondsSinceEpoch}-${queue.length}',
          });
        } catch (_) {}
      }
    } finally {
      progress.dispose();
      final context = dialogContext;
      if (context != null && Navigator.of(context).canPop()) Navigator.of(context).pop();
      if (mounted) setState(() => busy = false);
    }
    if (!mounted) return;
    if (failure != null) {
      _message('上傳停在「${stoppedCode ?? ''}」：$failure\n已完成 $doneCount 筆；再按一次會從未完成的商品接著傳。');
    } else {
      _message('上傳完成：$doneCount 筆商品、照片 $photoCount 張已同步到盤點台。');
    }
  }

  Future<void> _pickCreatePhotos() async {
    final picked = await FilePicker.platform.pickFiles(type: FileType.image, allowMultiple: true);
    if (picked == null) return;
    final paths = picked.files.map((file) => file.path ?? '').where((path) => path.isNotEmpty).toList();
    if (paths.isEmpty) return;
    setState(() => createPhotos = [...createPhotos, ...paths]);
  }

  Future<void> _submitCreate() async {
    final name = createName.text.trim();
    if (name.isEmpty) { _message('請填品名'); return; }
    final barcode = createBarcode.text.trim();
    if (barcode.isNotEmpty) {
      final hit = _find(barcode);
      if (hit != null) { _message('條碼已經綁在「${hit.name}」上，請改用綁條碼或直接編輯那一筆。'); return; }
    }
    setState(() { busy = true; notice = '正在建檔…'; });
    try {
      final uploaded = <String>[];
      for (final path in createPhotos.where((path) => File(path).existsSync()).toList()) {
        final url = await _uploadOnePhoto(path);
        if (url != null && url.isNotEmpty) uploaded.add(url);
      }
      final result = await WorkbenchApi.call({
        'action': 'createItem',
        'barcode': barcode,
        'name': name,
        'cost': double.tryParse(createCost.text.trim()) ?? 0,
        'price': double.tryParse(createPrice.text.trim()) ?? 0,
        'source': createSource.text.trim(),
        'location': createLocation.text.trim(),
        'model': createModel.text.trim(),
        'note': createNote.text.trim(),
        'buyUrl': createBuyUrl.text.trim(),
        'photos': uploaded,
      });
      if (result['ok'] != true) throw StateError('${result['error'] ?? '建檔失敗'}');
      final map = result['item'];
      if (map is Map) {
        final saved = StockItem.fromMap(Map<String, dynamic>.from(map));
        saved.photos = uploaded;
        items.insert(0, saved);
        baseline.add(StockItem.fromMap(Map<String, dynamic>.from(saved.toJson())));
      }
      await _saveLocal();
      createBarcode.clear();
      createName.clear();
      createModel.clear();
      createLocation.clear();
      createCost.clear();
      createPrice.clear();
      createNote.clear();
      createBuyUrl.clear();
      createSource.clear();
      if (mounted) setState(() { createPhotos = []; pendingCount = computeItemDiffs(items, baseline).length; });
      _message('已建檔「$name」；記得到選品資料卡把六項填齊。');
      _loadCards();
    } catch (e) {
      _message('建檔失敗：$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _submitBind() async {
    final code = bindCode.text.trim();
    final barcode = bindBarcode.text.trim();
    if (code.isEmpty || barcode.isEmpty) { _message('請填商品編號與條碼'); return; }
    setState(() { busy = true; notice = '正在綁定條碼…'; });
    try {
      final result = await WorkbenchApi.call({
        'action': 'bindBarcode', 'code': code, 'barcode': barcode, 'source': bindSource.text.trim(),
      });
      if (result['ok'] != true) throw StateError('${result['error'] ?? '綁定失敗'}');
      final map = result['item'];
      if (map is Map) {
        final updated = StockItem.fromMap(Map<String, dynamic>.from(map));
        final at = items.indexWhere((item) => item.code.toUpperCase() == code.toUpperCase());
        if (at >= 0) {
          items[at] = updated;
          baseline.removeWhere((item) => item.code.toUpperCase() == code.toUpperCase());
          baseline.add(StockItem.fromMap(Map<String, dynamic>.from(updated.toJson())));
          await _saveLocal();
        }
      }
      bindCode.clear();
      bindBarcode.clear();
      bindSource.clear();
      if (mounted) setState(() => pendingCount = computeItemDiffs(items, baseline).length);
      _message('已把 $barcode 綁到 $code。');
    } catch (e) {
      _message('綁定失敗：$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _lookupAndFillBind(String input) async {
    final hit = _find(input);
    if (hit == null) { _message('找不到「$input」，請確認編號或條碼。'); return; }
    setState(() => bindCode.text = hit.code);
    _message('找到商品「${hit.name}」。');
  }

  Future<void> _lookupAndEdit(String input) async {
    final hit = _find(input);
    if (hit == null) {
      final create = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('查無這組條碼'),
          content: Text('「$input」在商品庫裡找不到，要現場建檔嗎？'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('去建檔')),
          ],
        ),
      );
      if (create == true && mounted) {
        setState(() { createBarcode.text = input; page = 1; });
      }
      return;
    }
    _message('找到商品「${hit.name}」。');
    await _editItem(hit);
  }

  Future<void> _loadCards() async {
    if (!ready) return;
    setState(() { cardsLoading = true; cardsNotice = ''; });
    try {
      final result = await WorkbenchApi.call({'action': 'listCards'});
      if (result['ok'] != true) throw StateError('${result['error'] ?? '讀取失敗'}');
      final list = ((result['cards'] as List?) ?? <dynamic>[])
          .map((row) => SelectionCard.fromMap(Map<String, dynamic>.from(row as Map)))
          .toList();
      if (!mounted) return;
      setState(() {
        cards = list;
        cardsNotice = list.isEmpty ? '目前沒有需要填卡的新商品。' : '';
      });
    } catch (e) {
      if (mounted) setState(() => cardsNotice = '讀取資料卡失敗：$e');
    } finally {
      if (mounted) setState(() => cardsLoading = false);
    }
  }

  Future<void> _loadCounts() async {
    if (countsLoading) return;
    setState(() { countsLoading = true; countsNotice = ''; });
    try {
      final result = await WorkbenchApi.call({'action': 'counts'});
      if (result['ok'] != true) throw StateError('${result['error'] ?? '讀取失敗'}');
      final list = ((result['counts'] as List?) ?? <dynamic>[])
          .map((row) => StockCountSheet.fromMap(Map<String, dynamic>.from(row as Map)))
          .toList();
      final seasonRaw = result['season'];
      final season = seasonRaw is Map ? Map<String, dynamic>.from(seasonRaw) : <String, dynamic>{};
      if (!mounted) return;
      setState(() {
        countSheets = list;
        countsSeason = '${season['label'] ?? ''}';
        countsNotice = list.isEmpty ? '目前沒有盤點單。' : '';
      });
    } catch (e) {
      if (mounted) setState(() => countsNotice = '讀取盤點單失敗：$e');
    } finally {
      if (mounted) setState(() => countsLoading = false);
    }
  }

  Future<void> _openCount(StockCountSheet sheet) async {
    setState(() {
      openCount = sheet;
      countLines = [];
      countDetailSearch = '';
      countDetailFilter = 'all';
      countDetailNotice = '';
    });
    await _loadCountDetail();
  }

  Future<void> _loadCountDetail() async {
    final sheet = openCount;
    if (sheet == null) return;
    setState(() { countDetailLoading = true; countDetailNotice = ''; });
    try {
      final result = await WorkbenchApi.call({'action': 'countDetail', 'countId': sheet.id});
      if (result['ok'] != true) throw StateError('${result['error'] ?? '讀取失敗'}');
      final countRaw = result['count'];
      final parsedSheet = countRaw is Map ? StockCountSheet.fromMap(Map<String, dynamic>.from(countRaw)) : sheet;
      final parsedLines = ((result['items'] as List?) ?? <dynamic>[])
          .map((row) => StockCountLine.fromMap(Map<String, dynamic>.from(row as Map)))
          .toList();
      if (!mounted) return;
      setState(() {
        openCount = parsedSheet;
        countLines = parsedLines;
      });
    } catch (e) {
      if (mounted) setState(() => countDetailNotice = '讀取盤點單失敗：$e');
    } finally {
      if (mounted) setState(() => countDetailLoading = false);
    }
  }

  /// 從盤點單列表點一件商品：開它的商品資料卡（同一套編輯對話框，可以盤價完成、選照片、改資料）。
  Future<void> _openCountItem(StockCountLine line) async {
    final code = line.code.trim().toUpperCase();
    StockItem? item;
    for (final one in items) {
      if (one.id.isNotEmpty && one.id == line.id) { item = one; break; }
    }
    if (item == null && code.isNotEmpty) {
      for (final one in items) {
        if (one.code.trim().toUpperCase() == code) { item = one; break; }
      }
    }
    if (item == null) {
      _message('本機商品庫找不到「${line.name.isEmpty ? line.code : line.name}」，請先按「下載最新資料」再試。');
      return;
    }
    await _editItem(item);
    if (openCount != null && mounted) await _loadCountDetail();
  }

  Future<void> _editCountQty(StockCountLine line) async {
    final sheet = openCount;
    if (sheet == null) return;
    if (sheet.status != '進行中') {
      _message('這張盤點單目前是「${sheet.status}」，不能再改數量');
      return;
    }
    final controller = TextEditingController(text: '${line.countedQty ?? line.systemQty}');
    final action = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('填數量／標記已盤點'),
        content: SizedBox(width: 360, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(line.name.isEmpty ? line.code : line.name, style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 2),
          Text('${line.code}${line.location.isEmpty ? '' : ' · ${line.location}'} · 系統數量 ${line.systemQty}',
              style: const TextStyle(fontSize: 12, color: Colors.black54)),
          const SizedBox(height: 12),
          TextField(
            controller: controller,
            autofocus: true,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: '實盤數量', hintText: '0', border: OutlineInputBorder()),
            onSubmitted: (_) => Navigator.pop(dialogContext, 'save'),
          ),
          const SizedBox(height: 6),
          Text(line.countedQty == null ? '已先帶入系統數量 ${line.systemQty}，直接按儲存就標記已盤點。' : '改完數量按儲存。',
              style: const TextStyle(fontSize: 12, color: Colors.black54)),
        ])),
        actions: [
          if (line.countedQty != null)
            TextButton(onPressed: () => Navigator.pop(dialogContext, 'clear'), child: const Text('清除（回到未盤）')),
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, 'save'), child: const Text('儲存')),
        ],
      ),
    );
    if (action == null) { controller.dispose(); return; }
    int? qty;
    if (action == 'save') {
      final parsed = int.tryParse(controller.text.trim());
      controller.dispose();
      if (parsed == null || parsed < 0) {
        _message('實盤數量要填 0 或正整數');
        return;
      }
      qty = parsed;
    } else {
      controller.dispose();
    }
    setState(() => savingCountLineId = line.id);
    try {
      final result = await WorkbenchApi.call({
        'action': 'saveCountQty',
        'countId': sheet.id,
        'itemId': line.id,
        'qty': qty,
      });
      if (result['ok'] != true) throw StateError('${result['error'] ?? '儲存失敗'}');
      if (!mounted) return;
      setState(() {
        line.applyCounted(qty);
        final summaryRaw = result['summary'];
        if (summaryRaw is Map) sheet.applySummary(Map<String, dynamic>.from(summaryRaw));
      });
      _message(qty == null ? '已清除，回到未盤' : '已盤點 ${line.name.isEmpty ? line.code : line.name}：實盤 $qty');
    } catch (e) {
      _message('儲存失敗：$e');
    } finally {
      if (mounted) setState(() => savingCountLineId = null);
    }
  }

  String _countPercent(int counted, int total) {
    if (total <= 0 || counted <= 0) return '0%';
    final value = counted / total * 100;
    if (value < 0.1) return '<0.1%';
    return '${(value * 10).round() / 10}%';
  }

  List<StockCountLine> get _filteredCountLines {
    final keyword = countDetailSearch.trim().toLowerCase();
    final audit = openCount?.isAuditMode == true;
    return countLines.where((line) {
      if (countDetailFilter == 'incomplete' || countDetailFilter == 'uncounted') {
        if (line.countedQty != null || line.completionLevel >= 4) return false;
      } else if (countDetailFilter == 'counted' || countDetailFilter == 'complete') {
        if (line.countedQty == null && line.completionLevel < 4) return false;
      } else if (countDetailFilter == 'level0') {
        if (line.completionLevel != 0) return false;
      } else if (countDetailFilter == 'level1') {
        if (line.completionLevel != 1) return false;
      } else if (countDetailFilter == 'level2') {
        if (line.completionLevel != 2) return false;
      } else if (countDetailFilter == 'level3') {
        if (line.completionLevel != 3) return false;
      } else if (countDetailFilter == 'level4') {
        if (line.completionLevel < 4) return false;
      } else if (countDetailFilter == 'diff') {
        if (audit || line.diff == null || line.diff == 0) return false;
      } else if (countDetailFilter == 'audited') {
        if (!line.audited) return false;
      } else if (countDetailFilter == 'unaudited') {
        if (line.audited) return false;
      }
      if (keyword.isEmpty) return true;
      return '${line.code} ${line.name} ${line.location} ${line.barcodes.join(' ')}'.toLowerCase().contains(keyword);
    }).toList();
  }

  Future<void> _openCard(SelectionCard card) async {
    final category = TextEditingController(text: card.category);
    final priceRange = TextEditingController(text: card.priceRange);
    final spec = TextEditingController(text: card.spec.isEmpty ? card.model : card.spec);
    final supplier = TextEditingController(text: card.supplier.isEmpty ? card.supplierSource : card.supplier);
    final url = TextEditingController(text: card.url);
    final sellingPoints = TextEditingController(text: card.sellingPoints);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('選品資料卡 ${card.code}'),
        content: SizedBox(width: 560, child: SingleChildScrollView(child: Column(children: [
          Text(card.name, style: const TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          TextField(controller: category, decoration: const InputDecoration(labelText: '商品分類', border: OutlineInputBorder())),
          const SizedBox(height: 8),
          TextField(controller: priceRange, decoration: const InputDecoration(labelText: '市場價格區間', border: OutlineInputBorder())),
          const SizedBox(height: 8),
          TextField(controller: spec, decoration: const InputDecoration(labelText: '核心規格', border: OutlineInputBorder())),
          const SizedBox(height: 8),
          TextField(controller: supplier, decoration: const InputDecoration(labelText: '供應商資訊', border: OutlineInputBorder())),
          const SizedBox(height: 8),
          TextField(controller: url, decoration: const InputDecoration(labelText: '參考網址', border: OutlineInputBorder())),
          const SizedBox(height: 8),
          TextField(controller: sellingPoints, minLines: 2, maxLines: 5, decoration: const InputDecoration(labelText: '痛點賣點', border: OutlineInputBorder())),
        ]))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('儲存')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final result = await WorkbenchApi.call({
        'action': 'saveCard',
        'code': card.code,
        'cardCategory': category.text.trim(),
        'cardPriceRange': priceRange.text.trim(),
        'cardSpec': spec.text.trim(),
        'cardSupplier': supplier.text.trim(),
        'cardUrl': url.text.trim(),
        'cardSellingPoints': sellingPoints.text.trim(),
      });
      if (result['ok'] != true) throw StateError('${result['error'] ?? '儲存失敗'}');
      card
        ..category = category.text.trim()
        ..priceRange = priceRange.text.trim()
        ..spec = spec.text.trim()
        ..supplier = supplier.text.trim()
        ..url = url.text.trim()
        ..sellingPoints = sellingPoints.text.trim();
      if (mounted) setState(() {});
      _message(result['done'] == true ? '資料卡已填齊，商品建檔員會去建 TickTick 卡。' : '資料卡已儲存，還差 ${6 - card.filledCount} 項才填齊。');
      _loadCards();
    } catch (e) {
      _message('儲存失敗：$e');
    }
  }

  Future<void> _restoreAll() async {
    if (busy || !ready) return;
    final diffs = computeItemDiffs(items, baseline).where((diff) => !diff.isNew).toList();
    if (diffs.isEmpty) { _message('沒有可復原的修改。'); return; }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('復原 ${diffs.length} 筆到下載當時'),
        content: const Text('會把雲端這幾筆的品名、型號、庫位、數量、價格、狀態、備註寫回下載當時的值，並留一筆復原紀錄。確定要復原嗎？'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('復原')),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() { busy = true; notice = '正在復原…'; });
    try {
      final byCode = <String, StockItem>{for (final entry in baseline) entry.code.trim().toUpperCase(): entry};
      final payload = <Map<String, dynamic>>[];
      for (final diff in diffs) {
        final base = byCode[diff.code.trim().toUpperCase()];
        if (base == null) continue;
        payload.add({
          'code': base.code,
          'name': base.name,
          'model': base.model,
          'location': base.location,
          'note': base.note,
          'status': base.status,
          'systemQty': base.systemQty,
          'cost': base.cost,
          'price': base.price,
          'minPrice': base.minPrice,
          'lastCountedQty': base.lastCountedQty,
          'lastCountedAt': base.lastCountedAt,
        });
      }
      final result = await WorkbenchApi.call({'action': 'restore', 'items': payload, 'reason': 'Windows作業台復原'});
      if (result['ok'] != true) throw StateError('${result['error'] ?? '復原失敗'}');
      await _download();
      _message('已復原 ${result['updated'] ?? payload.length} 筆，並重新下載最新資料。');
    } catch (e) {
      _message('復原失敗：$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pages = [_workPage(), _createPage(), _bindPage(), _cardsPage(), _countsPage(), _shipPage(), _comparePage(), _restorePage()];
    return Scaffold(
      body: Row(children: [
        NavigationRail(
          extended: true,
          selectedIndex: page,
          onDestinationSelected: (index) {
            setState(() => page = index);
            if (index == 4 && !countsLoading) _loadCounts();
            if (index == 5 && !shipLoading) _loadShipOrders();
            if (index == 6 && !compareLoaded && !compareLoading) _loadCompare();
          },
          leading: const Padding(
            padding: EdgeInsets.all(20),
            child: Text('商品作業台', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 19, color: brand)),
          ),
          destinations: [
            NavigationRailDestination(icon: const Icon(Icons.inventory_2_outlined), label: Text(pendingCount > 0 ? '商品作業（$pendingCount）' : '商品作業')),
            const NavigationRailDestination(icon: Icon(Icons.add_box_outlined), label: Text('現場建檔')),
            const NavigationRailDestination(icon: Icon(Icons.link), label: Text('綁條碼')),
            const NavigationRailDestination(icon: Icon(Icons.assignment_outlined), label: Text('選品資料卡')),
            const NavigationRailDestination(icon: Icon(Icons.fact_check_outlined), label: Text('盤點單')),
            const NavigationRailDestination(icon: Icon(Icons.local_shipping_outlined), label: Text('出貨單')),
            const NavigationRailDestination(icon: Icon(Icons.price_change_outlined), label: Text('價格比對')),
            const NavigationRailDestination(icon: Icon(Icons.history), label: Text('復原')),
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
            child: Text('${widget.account['name']} · Windows 作業台 $appVersion　　$notice', maxLines: 2, overflow: TextOverflow.ellipsis),
          ),
        ])),
      ]),
    );
  }

  Widget _workPage() {
    final query = search.text.trim().toLowerCase();
    final rows = items.where((item) {
      if (query.isEmpty) return true;
      return '${item.code} ${item.name} ${item.model} ${item.location} ${item.barcodes.join(' ')}'.toLowerCase().contains(query);
    }).toList()
      ..sort((left, right) => left.location.compareTo(right.location));
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text('商品作業', style: Theme.of(context).textTheme.headlineMedium),
          const Spacer(),
          OutlinedButton.icon(onPressed: busy ? null : _download, icon: const Icon(Icons.download), label: const Text('下載最新')),
          const SizedBox(width: 8),
          FilledButton.icon(
            onPressed: busy || !ready || pendingCount == 0 ? null : _openDiffAndUpload,
            icon: const Icon(Icons.upload),
            label: Text(pendingCount > 0 ? '比對上傳（$pendingCount）' : '比對上傳'),
          ),
        ]),
        const SizedBox(height: 8),
        Text(ready
            ? '「$sourcePlatform${sourceDatabase.isEmpty ? '' : ' · $sourceDatabase'}」${items.length} 筆${loadedAt == null ? '' : ' · 下載於 ${fmtDateTime(loadedAt!)}'} · 待上傳 $pendingCount 筆'
            : '還沒下載商品庫，請按右上「下載最新」。'),
        const SizedBox(height: 12),
        Row(children: [
          SizedBox(width: 300, child: TextField(
            controller: search,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: '搜尋品名、編號、型號、條碼、庫位', border: OutlineInputBorder()),
          )),
          const SizedBox(width: 8),
          OutlinedButton.icon(onPressed: () => _lookupAndEdit(search.text.trim()), icon: const Icon(Icons.barcode_reader), label: const Text('查條碼／編號')),
          const SizedBox(width: 8),
          FilledButton.tonalIcon(onPressed: _batchEdit, icon: const Icon(Icons.edit), label: const Text('批次修改')),
        ]),
        const SizedBox(height: 12),
        Expanded(child: Card(child: !ready
            ? const Center(child: Text('請先下載最新商品庫資料'))
            : rows.isEmpty
                ? const Center(child: Text('沒有符合的商品'))
                : ListView.builder(
                    itemCount: rows.length,
                    itemBuilder: (context, index) {
                      final item = rows[index];
                      final key = item.code.toUpperCase();
                      final checked = selected.contains(key);
                      return CheckboxListTile(
                        value: checked,
                        onChanged: (next) => setState(() {
                          if (next == true) { selected.add(key); } else { selected.remove(key); }
                        }),
                        title: Text('${item.code} ${item.display}'),
                        subtitle: Text('${item.location.isEmpty ? '未填庫位' : item.location} · 庫存 ${item.systemQty} · 採購 ${fmtMoney(item.cost)} · 售價 ${item.priceText}${item.photosLocal.isNotEmpty ? ' · 待上傳照片 ${item.photosLocal.length} 張' : ''}'),
                        secondary: TextButton(onPressed: () => _editItem(item), child: const Text('編輯')),
                      );
                    },
                  ))),
      ]),
    );
  }

  Widget _createPage() => Padding(
        padding: const EdgeInsets.all(24),
        child: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('現場建檔', style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 8),
          const Text('掃到未建檔條碼時直接建一筆；照片用檔案選擇上傳。建檔後記得到選品資料卡填六項。'),
          const SizedBox(height: 16),
          TextField(controller: createBarcode, decoration: const InputDecoration(labelText: '條碼（選填）', border: OutlineInputBorder())),
          const SizedBox(height: 8),
          TextField(controller: createName, decoration: const InputDecoration(labelText: '品名（必填）', border: OutlineInputBorder())),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: TextField(controller: createModel, decoration: const InputDecoration(labelText: '型號', border: OutlineInputBorder()))),
            const SizedBox(width: 8),
            Expanded(child: TextField(controller: createLocation, decoration: const InputDecoration(labelText: '庫存位置', border: OutlineInputBorder()))),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: TextField(controller: createCost, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '採購價', border: OutlineInputBorder()))),
            const SizedBox(width: 8),
            Expanded(child: TextField(controller: createPrice, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '售價', border: OutlineInputBorder()))),
          ]),
          const SizedBox(height: 8),
          TextField(controller: createSource, decoration: const InputDecoration(labelText: '進貨店家（寫進條碼來源）', border: OutlineInputBorder())),
          const SizedBox(height: 8),
          TextField(controller: createNote, decoration: const InputDecoration(labelText: '備註', border: OutlineInputBorder())),
          const SizedBox(height: 8),
          TextField(controller: createBuyUrl, decoration: const InputDecoration(labelText: '購買網址', border: OutlineInputBorder())),
          const SizedBox(height: 12),
          Row(children: [
            OutlinedButton.icon(onPressed: _pickCreatePhotos, icon: const Icon(Icons.add_photo_alternate_outlined), label: Text('選擇照片（${createPhotos.length} 張）')),
            const SizedBox(width: 8),
            if (createPhotos.isNotEmpty) TextButton(onPressed: () => setState(() => createPhotos = []), child: const Text('清除')),
          ]),
          if (createPhotos.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(createPhotos.join('\n'), style: const TextStyle(fontSize: 12, color: Colors.black54)),
            ),
          const SizedBox(height: 16),
          FilledButton.icon(onPressed: busy ? null : _submitCreate, icon: const Icon(Icons.add), label: const Text('建立商品')),
        ])),
      );

  Widget _bindPage() => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('綁條碼', style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 8),
          const Text('已經建過檔但沒綁條碼：把這次的條碼補到那筆商品上，順便記來源店家。'),
          const SizedBox(height: 16),
          TextField(controller: bindBarcode, decoration: const InputDecoration(labelText: '條碼', border: OutlineInputBorder())),
          const SizedBox(height: 8),
          TextField(controller: bindCode, decoration: const InputDecoration(labelText: '商品編號（例如 AMAHAD0631）', border: OutlineInputBorder())),
          const SizedBox(height: 8),
          TextField(controller: bindSource, decoration: const InputDecoration(labelText: '這組條碼的進貨店家（選填）', border: OutlineInputBorder())),
          const SizedBox(height: 16),
          Row(children: [
            OutlinedButton.icon(onPressed: () => _lookupAndFillBind(bindBarcode.text.trim()), icon: const Icon(Icons.search), label: const Text('查條碼')),
            const SizedBox(width: 8),
            FilledButton.icon(onPressed: busy ? null : _submitBind, icon: const Icon(Icons.link), label: const Text('綁定')),
          ]),
        ]),
      );

  Widget _cardsPage() => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Text('選品資料卡', style: Theme.of(context).textTheme.headlineMedium),
            const Spacer(),
            OutlinedButton.icon(onPressed: cardsLoading ? null : _loadCards, icon: const Icon(Icons.refresh), label: const Text('重新讀取')),
          ]),
          const SizedBox(height: 8),
          Text(cardsNotice.isEmpty ? '新商品 ${cards.length} 筆；點一筆把分類、價格區間、規格、供應商、網址、賣點六項填齊。' : cardsNotice),
          const SizedBox(height: 12),
          Expanded(child: Card(child: cardsLoading
              ? const Center(child: CircularProgressIndicator())
              : cards.isEmpty
                  ? const Center(child: Text('目前沒有需要填卡的新商品'))
                  : ListView.builder(
                      itemCount: cards.length,
                      itemBuilder: (context, index) {
                        final card = cards[index];
                        return ListTile(
                          leading: Icon(card.done ? Icons.check_circle : Icons.radio_button_unchecked, color: card.done ? Colors.green : brand),
                          title: Text('${card.code} ${card.name}'),
                          subtitle: Text('已填 ${card.filledCount}／6${card.done ? ' · 已完成' : ''}'),
                          trailing: const Text('填卡'),
                          onTap: () => _openCard(card),
                        );
                      },
                    ))),
        ]),
      );


  // ================= 出貨對點 =================

  Future<void> _loadShipOrders() async {
    if (shipLoading) return;
    setState(() { shipLoading = true; shipNotice = ''; });
    try {
      final result = await WorkbenchApi.call({'action': 'shipList', if (shipDate.isNotEmpty) 'date': shipDate});
      if (result['ok'] != true) throw StateError('${result['error'] ?? '讀取失敗'}');
      final list = ((result['orders'] as List?) ?? <dynamic>[]).map((row) => Map<String, dynamic>.from(row as Map)).toList();
      if (!mounted) return;
      setState(() {
        shipOrders = list;
        shipDate = '${result['date'] ?? shipDate}';
        shipNotice = list.isEmpty ? '這天還沒有出貨單，請按「上傳出貨單」。' : '';
      });
    } catch (e) {
      if (mounted) setState(() => shipNotice = '讀取出貨單失敗：$e');
    } finally {
      if (mounted) setState(() => shipLoading = false);
    }
  }

  /// 把 PDF 的每一頁轉成 JPEG（用 Windows 內建 PDF 引擎），再交給後端讀單
  Future<List<List<int>>> _renderPdfPages(String pdfPath) async {
    final outDir = '${Directory.systemTemp.path}\\cubelv_pdf_${DateTime.now().millisecondsSinceEpoch}';
    final script = ([
      r"$ErrorActionPreference = 'Stop'",
      r"Add-Type -AssemblyName System.Runtime.WindowsRuntime",
      r"$asTaskGeneric = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' })[0]",
      r"$asTaskAction = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncAction' })[0]",
      r"function AwaitOp($op, $type) { $t = $asTaskGeneric.MakeGenericMethod($type).Invoke($null, @($op)); $t.Wait(-1) | Out-Null; return $t.Result }",
      r"function AwaitAct($op) { $t = $asTaskAction.Invoke($null, @($op)); $t.Wait(-1) | Out-Null }",
      r"[Windows.Storage.StorageFile,Windows.Storage,ContentType=WindowsRuntime] | Out-Null",
      r"[Windows.Data.Pdf.PdfDocument,Windows.Data.Pdf,ContentType=WindowsRuntime] | Out-Null",
      r"[Windows.Storage.StorageFolder,Windows.Storage,ContentType=WindowsRuntime] | Out-Null",
      r"$file = AwaitOp ([Windows.Storage.StorageFile]::GetFileFromPathAsync('__PDF__')) ([Windows.Storage.StorageFile])",
      r"$pdf = AwaitOp ([Windows.Data.Pdf.PdfDocument]::LoadFromFileAsync($file)) ([Windows.Data.Pdf.PdfDocument])",
      r"New-Item -ItemType Directory -Force -Path '__OUT__' | Out-Null",
      r"$folder = AwaitOp ([Windows.Storage.StorageFolder]::GetFolderFromPathAsync('__OUT__')) ([Windows.Storage.StorageFolder])",
      r"for ($i = 0; $i -lt $pdf.PageCount; $i++) {",
      r"  $page = $pdf.GetPage($i)",
      r"  $name = 'page_' + ($i + 1).ToString('000') + '.jpg'",
      r"  $outFile = AwaitOp ($folder.CreateFileAsync($name, [Windows.Storage.CreationCollisionOption]::ReplaceExisting)) ([Windows.Storage.StorageFile])",
      r"  $stream = AwaitOp ($outFile.OpenAsync([Windows.Storage.FileAccessMode]::ReadWrite)) ([Windows.Storage.Streams.IRandomAccessStream])",
      r"  $opts = New-Object Windows.Data.Pdf.PdfPageRenderOptions",
      r"  $opts.DestinationWidth = 1600",
      r"  AwaitAct ($page.RenderToStreamAsync($stream, $opts))",
      r"  AwaitAct ($stream.FlushAsync())",
      r"  $stream.Dispose()",
      r"  $page.Dispose()",
      r"}",
    ].join('\n')).replaceAll('__PDF__', pdfPath.replaceAll("'", "''")).replaceAll('__OUT__', outDir.replaceAll("'", "''"));
    try {
      final result = await Process.run('powershell', ['-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-Command', script]);
      if (result.exitCode != 0) return [];
      final dir = Directory(outDir);
      if (!dir.existsSync()) return [];
      final files = dir.listSync().whereType<File>().where((f) => f.path.toLowerCase().endsWith('.jpg')).toList()
        ..sort((a, b) => a.path.compareTo(b.path));
      final pages = <List<int>>[];
      for (final f in files) {
        pages.add(await f.readAsBytes());
      }
      try { dir.deleteSync(recursive: true); } catch (_) {}
      return pages;
    } catch (_) {
      return [];
    }
  }

  Future<void> _pushShipDoc(String fileName, String mimeType, List<int> bytes) async {
    final result = await WorkbenchApi.call({
      'action': 'shipUploadDoc',
      'fileName': fileName,
      'mimeType': mimeType,
      'contentBase64': base64Encode(bytes),
    });
    if (result['ok'] != true) throw StateError('${result['error'] ?? '上傳失敗'}');
  }

  Future<void> _uploadShipFiles() async {
    if (shipUploading) return;
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['xlsx', 'pdf', 'png', 'jpg', 'jpeg'],
        allowMultiple: true,
      );
      if (picked == null || picked.files.isEmpty) return;
      setState(() { shipUploading = true; shipNotice = '正在讀取出貨單…'; });
      final lines = <String>[];
      final errors = <String>[];
      for (final file in picked.files) {
        final path = file.path;
        if (path == null || path.isEmpty) continue;
        final ext = (file.extension ?? '').toLowerCase();
        final name = file.name;
        try {
          if (ext == 'pdf') {
            final pages = await _renderPdfPages(path);
            if (pages.isEmpty) {
              errors.add('$name：PDF 轉圖片失敗，請改上傳列印前的畫面截圖');
              continue;
            }
            for (var i = 0; i < pages.length; i++) {
              await _pushShipDoc('$name 第${i + 1}頁', 'image/jpeg', pages[i]);
            }
            lines.add('$name：讀了 ${pages.length} 頁');
          } else if (ext == 'xlsx') {
            final bytes = await File(path).readAsBytes();
            await _pushShipDoc(name, 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', bytes);
            lines.add('$name');
          } else {
            final bytes = await File(path).readAsBytes();
            await _pushShipDoc(name, ext == 'png' ? 'image/png' : 'image/jpeg', bytes);
            lines.add('$name');
          }
        } catch (e) {
          errors.add('$name：$e');
        }
      }
      await _loadShipOrders();
      if (!mounted) return;
      final message = [
        if (lines.isNotEmpty) '已上傳：${lines.join('、')}',
        if (errors.isNotEmpty) '沒讀成的：${errors.join('；')}',
      ].join('　');
      setState(() => shipNotice = message);
      _message(message);
    } catch (e) {
      if (mounted) setState(() => shipNotice = '上傳失敗：$e');
    } finally {
      if (mounted) setState(() => shipUploading = false);
    }
  }

  Future<void> _captureShipScreen() async {
    if (shipUploading) return;
    setState(() { shipUploading = true; shipNotice = '正在截取目前畫面…'; });
    try {
      final shot = await _captureScreenJpeg();
      if (shot == null) {
        setState(() => shipNotice = '抓截圖失敗：畫面截不下來（請確認這台電腦不是鎖定畫面）');
        return;
      }
      final now = DateTime.now();
      final stamp = '${now.month}${now.day}_${now.hour}${now.minute}${now.second}';
      await _pushShipDoc('出貨單畫面_$stamp.jpg', 'image/jpeg', shot);
      await _loadShipOrders();
      if (mounted) setState(() => shipNotice = '已上傳目前的出貨單畫面，請確認清單。');
    } catch (e) {
      if (mounted) setState(() => shipNotice = '上傳截圖失敗：$e');
    } finally {
      if (mounted) setState(() => shipUploading = false);
    }
  }

  Color _shipStatusTint(String status) {
    switch (status) {
      case '確認可出貨': return Colors.green;
      case '有差異': return Colors.red;
      case '待確認': return Colors.orange;
      default: return brand;
    }
  }

  String _shipLineWord(Map<String, dynamic> line) {
    final status = '${line['status'] ?? 'pending'}';
    switch (status) {
      case 'ok': return '符合';
      case 'mismatch': return '不符';
      case 'uncertain': return '待補確認';
      default: return '待核對';
    }
  }

  String shipTitle(Map<String, dynamic> order) {
    final sn = '${order['orderSn'] ?? ''}';
    final pkg = '${order['packageNo'] ?? ''}';
    return pkg.isEmpty ? '出貨單 $sn' : '出貨單 $sn package $pkg';
  }

  void _showShipOrder(Map<String, dynamic> order) {
    final lines = ((order['lines'] as List?) ?? <dynamic>[]).map((one) => Map<String, dynamic>.from(one as Map)).toList();
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(shipTitle(order)),
        content: SizedBox(
          width: 720,
          child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(color: _shipStatusTint('${order['status']}').withValues(alpha: 0.12), borderRadius: BorderRadius.circular(999)),
                  child: Text('${order['status']}', style: TextStyle(fontSize: 12, color: _shipStatusTint('${order['status']}'), fontWeight: FontWeight.w600)),
                ),
                const SizedBox(width: 8),
                Text('出貨日 ${order['shipDate'] ?? ''}', style: const TextStyle(fontSize: 12, color: Colors.black54)),
              ]),
              if ('${order['buyerNote'] ?? ''}'.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text('買家備註：${order['buyerNote']}', style: const TextStyle(fontSize: 13))),
              const SizedBox(height: 12),
              ...lines.map((line) {
                final code = '${line['optionCode'] ?? line['code'] ?? ''}';
                final matched = '${line['matchedCode'] ?? ''}';
                final before = line['stockBefore'];
                final after = line['stockAfter'];
                final stockText = before == null ? '' : '　庫存 $before → $after';
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${line['name'] ?? ''}　×${line['qty'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text('貨號 $code' + (('${line['spec'] ?? ''}').isEmpty ? '' : ' · ${line['spec']}') + ' · 商品檔：${matched.isEmpty ? '找不到' : matched}', style: const TextStyle(fontSize: 12, color: Colors.black54)),
                    Builder(builder: (_) {
                      final reason = '${line['reason'] ?? ''}';
                      final st = '${line['status'] ?? ''}';
                      final color = st == 'ok' ? Colors.green : (st == 'mismatch' ? Colors.red : Colors.orange);
                      return Text('核對：${_shipLineWord(line)}${reason.isEmpty ? '' : '（$reason）'}$stockText', style: TextStyle(fontSize: 12, color: color));
                    }),
                  ]),
                );
              }),
              if (line0Safe(order).isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(line0Safe(order), style: const TextStyle(fontSize: 12, color: Colors.black54))),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () { Navigator.pop(dialogContext); _loadShipOrders().then((_) { if (mounted) setState(() {}); }); }, child: const Text('重新整理')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('關閉')),
        ],
      ),
    );
  }

  String line0Safe(Map<String, dynamic> order) {
    final verify = order['verify'];
    if (verify is Map) return '${verify['summary'] ?? ''}';
    return '';
  }

  Widget _shipPage() => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Text('出貨單', style: Theme.of(context).textTheme.headlineMedium),
            const SizedBox(width: 12),
            Text('${shipDate.isEmpty ? '' : '出貨日 $shipDate · '}手機拍照對點、全部符合會自動標「確認可出貨」並扣庫存', style: const TextStyle(color: Colors.black54)),
            const Spacer(),
            OutlinedButton.icon(onPressed: shipLoading ? null : _loadShipOrders, icon: const Icon(Icons.refresh), label: const Text('重新整理')),
            const SizedBox(width: 8),
            OutlinedButton.icon(onPressed: shipUploading ? null : _captureShipScreen, icon: const Icon(Icons.screenshot_monitor), label: const Text('抓目前畫面')),
            const SizedBox(width: 8),
            FilledButton.icon(onPressed: shipUploading ? null : _uploadShipFiles, icon: const Icon(Icons.upload_file), label: const Text('上傳出貨單（Excel／PDF／圖片）')),
          ]),
          const SizedBox(height: 8),
          if (shipUploading) const LinearProgressIndicator(),
          if (shipNotice.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(shipNotice, style: const TextStyle(color: Colors.black54))),
          const SizedBox(height: 10),
          Expanded(child: Card(child: shipLoading && shipOrders.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : shipOrders.isEmpty
                  ? const Center(child: Text('今天還沒有出貨單。上傳蝦皮匯出的出貨單 Excel、PDF，或出貨單列印前的截圖。'))
                  : ListView.separated(
                      padding: const EdgeInsets.all(12),
                      itemCount: shipOrders.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final order = shipOrders[index];
                        final lines = ((order['lines'] as List?) ?? <dynamic>[]).map((one) => Map<String, dynamic>.from(one as Map)).toList();
                        final status = '${order['status'] ?? ''}';
                        final tint = _shipStatusTint(status);
                        final summary = lines.map((line) => '${line['name'] ?? ''} ×${line['qty'] ?? ''}（${_shipLineWord(line)}）').join('、');
                        return InkWell(
                          onTap: () => _showShipOrder(order),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
                            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Icon(status == '確認可出貨' ? Icons.check_circle : status == '有差異' ? Icons.error_outline : Icons.local_shipping_outlined, color: tint),
                              const SizedBox(width: 10),
                              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Row(children: [
                                  Text(shipTitle(order).replaceFirst('出貨單 ', ''), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                    decoration: BoxDecoration(color: tint.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(999)),
                                    child: Text(status, style: TextStyle(fontSize: 12, color: tint, fontWeight: FontWeight.w600)),
                                  ),
                                ]),
                                const SizedBox(height: 4),
                                Text(summary, style: const TextStyle(fontSize: 12, color: Colors.black54)),
                                if ('${order['buyerNote'] ?? ''}'.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 2), child: Text('買家備註：${order['buyerNote']}', style: const TextStyle(fontSize: 12, color: Colors.black54))),
                              ])),
                              const Icon(Icons.chevron_right, size: 18, color: Colors.black45),
                            ]),
                          ),
                        );
                      },
                    ))),
        ]),
      );

  Widget _countsPage() => openCount == null ? _countListPage() : _countDetailPage();

  Widget _countListPage() => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Text('盤點單', style: Theme.of(context).textTheme.headlineMedium),
            const SizedBox(width: 12),
            if (countsSeason.isNotEmpty)
              Text('本季：$countsSeason · 與手機 App 同步', style: const TextStyle(color: Colors.black54)),
            const Spacer(),
            OutlinedButton.icon(onPressed: countsLoading ? null : _loadCounts, icon: const Icon(Icons.refresh), label: const Text('重新整理')),
          ]),
          const SizedBox(height: 8),
          if (countsNotice.isNotEmpty) Text(countsNotice, style: const TextStyle(color: Colors.black54)),
          const SizedBox(height: 10),
          Expanded(child: Card(child: countsLoading && countSheets.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : countSheets.isEmpty
                  ? const Center(child: Text('還沒有盤點單'))
                  : ListView.separated(
                      padding: const EdgeInsets.all(12),
                      itemCount: countSheets.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final sheet = countSheets[index];
                        return InkWell(
                          onTap: () => _openCount(sheet),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Row(children: [
                                Expanded(child: Text(sheet.name, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600))),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: brand.withValues(alpha: 0.10),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(sheet.status, style: const TextStyle(fontSize: 12, color: brand, fontWeight: FontWeight.w600)),
                                ),
                              ]),
                              const SizedBox(height: 4),
                              Text(
                                '${sheet.season.isEmpty ? '' : '${sheet.season} · '}${sheet.scopeText}${sheet.isCurrentSeason ? ' · 本季' : ''}',
                                style: const TextStyle(fontSize: 12, color: Colors.black54),
                              ),
                              const SizedBox(height: 8),
                              Row(children: [
                                Expanded(
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(4),
                                    child: LinearProgressIndicator(
                                      value: sheet.totalItems > 0 ? (sheet.countedCount / sheet.totalItems).clamp(0.0, 1.0) : 0,
                                      minHeight: 7,
                                      backgroundColor: const Color(0xFFE4E9E7),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Text(
                                  '${sheet.countedCount} / ${sheet.totalItems}（${_countPercent(sheet.countedCount, sheet.totalItems)}）',
                                  style: const TextStyle(fontWeight: FontWeight.w600, color: brand),
                                ),
                              ]),
                              const SizedBox(height: 6),
                              Text(
                                '已盤點 ${sheet.countedCount} / ${sheet.totalItems}（${_countPercent(sheet.countedCount, sheet.totalItems)}）· 按過已盤點 ${sheet.markedCount}',
                                style: const TextStyle(fontSize: 12, color: Colors.black54),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '第0級 ${sheet.levelCount(0)} · 第1級 ${sheet.levelCount(1)} · 第2級 ${sheet.levelCount(2)} · 第3級 ${sheet.levelCount(3)} · 第4級 ${sheet.levelCount(4)}',
                                style: const TextStyle(fontSize: 12, color: Colors.black54),
                              ),
                              if (sheet.isAuditMode) ...[
                                const SizedBox(height: 2),
                                Text(
                                  '已盤查 ${sheet.auditedCount} 件（有照片且本季按過盤價完成）',
                                  style: const TextStyle(fontSize: 12, color: Colors.black54),
                                ),
                              ],
                              const SizedBox(height: 2),
                              Text(
                                '未補齊 ${sheet.uncounted} 件${sheet.isAuditMode ? '' : ' · 差異 ${sheet.diffCount} 筆'}'
                                '${!sheet.isAuditMode && sheet.diffCount > 0 ? '（合計 ${sheet.diffTotal > 0 ? '+' : ''}${sheet.diffTotal}）' : ''}'
                                '${sheet.startedAt > 0 ? ' · 開單 ${fmtDateTime(sheet.startedAt)}' : ''}',
                                style: const TextStyle(fontSize: 12, color: Colors.black54),
                              ),
                            ]),
                          ),
                        );
                      },
                    ))),
        ]),
      );

  Widget _countDetailPage() {
    final sheet = openCount!;
    final shown = _filteredCountLines;
    final editable = sheet.status == '進行中';
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          TextButton.icon(
            onPressed: () {
              setState(() {
                openCount = null;
                countLines = [];
                countDetailNotice = '';
              });
              _loadCounts();
            },
            icon: const Icon(Icons.arrow_back),
            label: const Text('回盤點單列表'),
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(sheet.name, style: Theme.of(context).textTheme.headlineMedium, overflow: TextOverflow.ellipsis)),
          if (countDetailNotice.isNotEmpty)
            Padding(padding: const EdgeInsets.only(right: 12), child: Text(countDetailNotice, style: const TextStyle(color: Colors.redAccent))),
          OutlinedButton.icon(onPressed: countDetailLoading ? null : _loadCountDetail, icon: const Icon(Icons.refresh), label: const Text('重新整理')),
        ]),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Text('${sheet.season.isEmpty ? '' : '${sheet.season} · '}${sheet.scopeText}', style: const TextStyle(color: Colors.black54)),
                const Spacer(),
                Text('狀態：${sheet.status}${editable ? (sheet.isAuditMode ? '（可確認盤查）' : '（可填數量）') : '（唯讀）'}', style: const TextStyle(fontWeight: FontWeight.w600)),
              ]),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: sheet.totalItems > 0 ? (sheet.countedCount / sheet.totalItems).clamp(0.0, 1.0) : 0,
                  minHeight: 8,
                  backgroundColor: const Color(0xFFE4E9E7),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '已盤點 ${sheet.countedCount} / ${sheet.totalItems}（${_countPercent(sheet.countedCount, sheet.totalItems)}） · 未盤點 ${sheet.uncounted}'
                '${sheet.isAuditMode ? ' · 已盤查 ${countLines.where((one) => one.audited).length}' : ' · 按過已盤點 ${sheet.markedCount} · 第4級資料齊全 ${sheet.level4Count} · 差異 ${sheet.diffCount} 筆${sheet.diffCount > 0 ? '，合計 ${sheet.diffTotal > 0 ? '+' : ''}${sheet.diffTotal}' : ''}'}',
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 4),
              Text(
                '第0級 ${sheet.levelCount(0)} · 第1級 ${sheet.levelCount(1)} · 第2級 ${sheet.levelCount(2)} · 第3級 ${sheet.levelCount(3)} · 第4級 ${sheet.levelCount(4)}',
                style: const TextStyle(fontSize: 12, color: Colors.black54),
              ),
              const SizedBox(height: 4),
              Text(
                '已盤點＝按過「已盤點」記下實盤數量，或資料補齊到第4級（任一算已盤點）。完成度分級：第0級盤價完成（沒有編號）；第1級有商品編號；第2級有條碼＋商品編號；第3級有條碼＋商品編號＋照片；第4級所有資料補齊（編號、條碼、照片、品名、型號、採購價、售價、最低售價、購買連結）。'
                '${sheet.isAuditMode ? '\n外店盤查：已盤查＝有照片可以對到本季採購價，且本季按過商品頁的「盤價完成」；不用填數量' : ''}',
                style: const TextStyle(fontSize: 12, color: Colors.black54),
              ),
            ]),
          ),
        ),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          SizedBox(width: 360, child: TextField(
            onChanged: (value) => setState(() => countDetailSearch = value),
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: '搜尋品名、編號、庫位、條碼', border: OutlineInputBorder()),
          )),
          ChoiceChip(label: Text('全部 ${countLines.length}'), selected: countDetailFilter == 'all', onSelected: (_) => setState(() => countDetailFilter = 'all')),
          ChoiceChip(
            label: Text('已盤點 ${countLines.where((one) => one.countedQty != null || one.completionLevel >= 4).length}'),
            selected: countDetailFilter == 'counted',
            onSelected: (_) => setState(() => countDetailFilter = 'counted'),
          ),
          ChoiceChip(
            label: Text('未盤點 ${countLines.where((one) => one.countedQty == null && one.completionLevel < 4).length}'),
            selected: countDetailFilter == 'incomplete',
            onSelected: (_) => setState(() => countDetailFilter = 'incomplete'),
          ),
          ChoiceChip(label: Text('第0級 ${countLines.where((one) => one.completionLevel == 0).length}'), selected: countDetailFilter == 'level0', onSelected: (_) => setState(() => countDetailFilter = 'level0')),
          ChoiceChip(label: Text('第1級 ${countLines.where((one) => one.completionLevel == 1).length}'), selected: countDetailFilter == 'level1', onSelected: (_) => setState(() => countDetailFilter = 'level1')),
          ChoiceChip(label: Text('第2級 ${countLines.where((one) => one.completionLevel == 2).length}'), selected: countDetailFilter == 'level2', onSelected: (_) => setState(() => countDetailFilter = 'level2')),
          ChoiceChip(label: Text('第3級 ${countLines.where((one) => one.completionLevel == 3).length}'), selected: countDetailFilter == 'level3', onSelected: (_) => setState(() => countDetailFilter = 'level3')),
          ChoiceChip(label: Text('第4級 ${countLines.where((one) => one.completionLevel >= 4).length}'), selected: countDetailFilter == 'level4', onSelected: (_) => setState(() => countDetailFilter = 'level4')),
          if (sheet.isAuditMode) ...[
            ChoiceChip(
              label: Text('已盤查 ${countLines.where((one) => one.audited).length}'),
              selected: countDetailFilter == 'audited',
              onSelected: (_) => setState(() => countDetailFilter = 'audited'),
            ),
            ChoiceChip(
              label: Text('未盤查 ${countLines.where((one) => !one.audited).length}'),
              selected: countDetailFilter == 'unaudited',
              onSelected: (_) => setState(() => countDetailFilter = 'unaudited'),
            ),
          ] else
            ChoiceChip(label: Text('有差異 ${countLines.where((one) => one.diff != null && one.diff != 0).length}'), selected: countDetailFilter == 'diff', onSelected: (_) => setState(() => countDetailFilter = 'diff')),
        ]),
        const SizedBox(height: 6),
        const Text('點商品列可進入商品資料卡：看照片、按「盤價完成」、補照片、改資料；存好後按「比對上傳」才會同步到盤點台。',
            style: TextStyle(fontSize: 12, color: Colors.black54)),
        const SizedBox(height: 6),
        Expanded(child: Card(child: countDetailLoading && countLines.isEmpty
            ? const Center(child: CircularProgressIndicator())
            : shown.isEmpty
                ? const Center(child: Text('沒有符合的商品'))
                : ListView.builder(
                    itemCount: shown.length,
                    itemBuilder: (context, index) {
                      final line = shown[index];
                      if (sheet.isAuditMode) {
                        final atText = line.priceCheckedAt > 0
                            ? '盤價完成 ${fmtDateTime(line.priceCheckedAt)}${line.priceCheckedBy.isEmpty ? '' : ' · ${line.priceCheckedBy}'}'
                            : '';
                        return ListTile(
                          dense: true,
                          title: Text(line.name.isEmpty ? line.code : line.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text(
                            '${line.completionLevelBadge} ${line.missingText}\n'
                            '${line.code}${line.location.isEmpty ? '' : ' · ${line.location}'}'
                            '${line.status.isNotEmpty && line.status != '正常' ? ' · ${line.status}' : ''}'
                            '${atText.isEmpty ? '' : ' · $atText'}',
                            style: const TextStyle(fontSize: 12),
                          ),
                          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                            Text(
                              line.audited ? '已盤查' : '未盤查',
                              style: TextStyle(fontWeight: FontWeight.w600, color: line.audited ? brand : Colors.black45),
                            ),
                            const SizedBox(width: 4),
                            const Icon(Icons.chevron_right, size: 18, color: Colors.black45),
                          ]),
                          onTap: () => _openCountItem(line),
                        );
                      }
                      final diff = line.diff;
                      final diffText = diff == null ? '' : (diff == 0 ? '無差異' : '差異 ${diff > 0 ? '+' : ''}$diff');
                      return ListTile(
                        dense: true,
                        title: Text(line.name.isEmpty ? line.code : line.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text(
                          '${line.completionLevelBadge} ${line.missingText}\n'
                          '${line.code}${line.location.isEmpty ? '' : ' · ${line.location}'}'
                          ' · 系統 ${line.systemQty}${line.countedQty == null ? '' : ' · $diffText'}',
                          style: const TextStyle(fontSize: 12),
                        ),
                        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                          Text(
                            line.countedQty == null ? '未盤' : '已盤點 ${line.countedQty}',
                            style: TextStyle(fontWeight: FontWeight.w600, color: line.countedQty == null ? Colors.black45 : brand),
                          ),
                          const SizedBox(width: 12),
                          SizedBox(
                            width: 78,
                            child: savingCountLineId == line.id
                                ? const Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)))
                                : OutlinedButton(
                                    onPressed: savingCountLineId == null && editable ? () => _editCountQty(line) : null,
                                    child: Text(line.countedQty == null ? '標記已盤點' : '改數量'),
                                  ),
                          ),
                        ]),
                        onTap: savingCountLineId == null ? () => _openCountItem(line) : null,
                      );
                    },
                  ))),
      ]),
    );
  }

  /* ------------------------------ 價格即時比對表 ------------------------------ */

  void _applyCompareResult(Map<String, dynamic> result) {
    final shopeeRaw = result['shopee'];
    final originalRaw = result['original'];
    final summaryRaw = result['summary'];
    final rowsRaw = result['rows'];
    compareShopeeMeta = shopeeRaw is Map ? Map<String, dynamic>.from(shopeeRaw) : null;
    compareOriginalMeta = originalRaw is Map ? Map<String, dynamic>.from(originalRaw) : null;
    compareSummary = summaryRaw is Map ? Map<String, dynamic>.from(summaryRaw) : {};
    compareRows = ((rowsRaw as List?) ?? const [])
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
    compareLoaded = true;
  }

  Future<void> _loadCompare() async {
    if (compareLoading) return;
    setState(() { compareLoading = true; compareNotice = ''; });
    try {
      final result = await WorkbenchApi.call({'action': 'priceCompareState'});
      if (result['ok'] != true) throw StateError('${result['error'] ?? '讀取失敗'}');
      if (!mounted) return;
      setState(() => _applyCompareResult(result));
    } catch (e) {
      if (mounted) setState(() => compareNotice = '讀取價格比對失敗：$e');
    } finally {
      if (mounted) setState(() => compareLoading = false);
    }
  }

  Future<void> _uploadCompareFile(String kind) async {
    if (compareUploading.isNotEmpty) return;
    final label = kind == 'shopee' ? '蝦皮下載的 Excel（或 CSV）' : '一開始的原始 Excel（商品主檔）';
    try {
      final picked = await FilePicker.platform.pickFiles(
        dialogTitle: '選擇$label',
        type: FileType.custom,
        allowedExtensions: ['xlsx', 'csv', 'txt'],
        withData: true,
      );
      if (picked == null || picked.files.isEmpty) return;
      final pickedFile = picked.files.single;
      List<int>? bytes = pickedFile.bytes;
      if (bytes == null && pickedFile.path != null && pickedFile.path!.isNotEmpty) {
        bytes = await File(pickedFile.path!).readAsBytes();
      }
      if (bytes == null || bytes.isEmpty) {
        _message('這個檔案讀不到內容，請重新選擇。');
        return;
      }
      setState(() { compareUploading = kind; compareNotice = ''; });
      final result = await WorkbenchApi.call({
        'action': 'priceCompareUpload',
        'kind': kind,
        'fileName': pickedFile.name,
        'contentBase64': base64Encode(bytes),
      });
      if (result['ok'] != true) throw StateError('${result['error'] ?? '讀取失敗'}');
      if (!mounted) return;
      setState(() {
        _applyCompareResult(result);
        compareFilter = 'diff';
        compareLimit = 200;
      });
      final count = int.tryParse('${result['uploadedCount'] ?? ''}') ?? 0;
      _message(kind == 'shopee' ? '蝦皮檔讀到 $count 列商品' : '原始 Excel 讀到 $count 列商品');
    } catch (e) {
      _message('$label沒讀進來：${e.toString().replaceFirst('Bad state: ', '')}');
    } finally {
      if (mounted) setState(() => compareUploading = '');
    }
  }

  Future<void> _applyComparePrice(Map<String, dynamic> row) async {
    if (compareBusyKey.isNotEmpty) return;
    final systemId = '${row['systemId'] ?? ''}';
    final price = _compareNum(row['shopeePrice']);
    if (systemId.isEmpty || price == null) return;
    final code = '${row['systemCode'] ?? ''}';
    final key = '${row['key'] ?? ''}';
    setState(() => compareBusyKey = key);
    try {
      final result = await WorkbenchApi.call({'action': 'priceCompareApply', 'itemId': systemId, 'price': price});
      if (result['ok'] != true) throw StateError('${result['error'] ?? '寫入失敗'}');
      // 本機商品庫一起改，之後按「比對上傳」才不會拿舊價蓋掉新價
      final historyRaw = result['priceHistory'];
      final history = historyRaw is List
          ? historyRaw.whereType<Map>().map((entry) => Map<String, dynamic>.from(entry)).toList()
          : <Map<String, dynamic>>[];
      final upper = code.trim().toUpperCase();
      for (final list in [items, baseline]) {
        for (final item in list) {
          if (item.code.trim().toUpperCase() == upper) {
            item.price = price;
            if (history.isNotEmpty) item.priceHistory = history;
          }
        }
      }
      await _saveLocal();
      if (mounted) setState(() => pendingCount = computeItemDiffs(items, baseline).length);
      final fresh = await WorkbenchApi.call({'action': 'priceCompareState'});
      if (fresh['ok'] == true && mounted) setState(() => _applyCompareResult(fresh));
      _message('已把「$code」售價改成 ${_compareFmtPrice(price)}');
    } catch (e) {
      _message('沒寫進去：${e.toString().replaceFirst('Bad state: ', '')}');
    } finally {
      if (mounted) setState(() => compareBusyKey = '');
    }
  }

  Future<void> _exportCompare() async {
    if (compareExporting) return;
    setState(() => compareExporting = true);
    try {
      final result = await WorkbenchApi.call({
        'action': 'priceCompareExport',
        'filter': compareFilter,
        'query': compareQuery,
      });
      if (result['ok'] != true) throw StateError('${result['error'] ?? '匯出失敗'}');
      final bytes = base64Decode('${result['base64'] ?? ''}');
      final fileName = '${result['fileName'] ?? '價格比對.xlsx'}';
      final path = await FilePicker.platform.saveFile(
        dialogTitle: '匯出價格比對 Excel',
        fileName: fileName,
        type: FileType.custom,
        allowedExtensions: ['xlsx'],
      );
      if (path == null || path.isEmpty) return;
      final target = path.toLowerCase().endsWith('.xlsx') ? path : '$path.xlsx';
      await File(target).writeAsBytes(bytes, flush: true);
      final count = int.tryParse('${result['count'] ?? ''}') ?? 0;
      _message('已匯出 $count 列比對結果到 $target');
    } catch (e) {
      _message('匯出失敗：${e.toString().replaceFirst('Bad state: ', '')}');
    } finally {
      if (mounted) setState(() => compareExporting = false);
    }
  }

  double? _compareNum(dynamic value) {
    if (value is num) return value.toDouble();
    if (value == null) return null;
    return double.tryParse('$value');
  }

  String _compareThousands(String digits) {
    final parts = digits.split('.');
    final whole = parts[0];
    final buffer = StringBuffer();
    for (var i = 0; i < whole.length; i++) {
      if (i > 0 && (whole.length - i) % 3 == 0) buffer.write(',');
      buffer.write(whole[i]);
    }
    return parts.length > 1 ? '${buffer.toString()}.${parts[1]}' : buffer.toString();
  }

  String _compareFmtPrice(dynamic value) {
    final number = _compareNum(value);
    if (number == null) return '—';
    final isWhole = number == number.roundToDouble();
    final raw = isWhole ? number.round().toString() : number.toStringAsFixed(2);
    final negative = raw.startsWith('-');
    final digits = negative ? raw.substring(1) : raw;
    return 'NT\$ ${negative ? '-' : ''}${_compareThousands(digits)}';
  }

  String _compareFmtDiff(dynamic value) {
    final number = _compareNum(value);
    if (number == null || number == 0) return '';
    final abs = number.abs();
    final isWhole = abs == abs.roundToDouble();
    final raw = isWhole ? abs.round().toString() : abs.toStringAsFixed(2);
    return '${number > 0 ? '+' : '−'}${_compareThousands(raw)}';
  }

  List<Map<String, dynamic>> get _filteredCompareRows {
    final keyword = compareQuery.trim().toLowerCase();
    return compareRows.where((row) {
      final diff = _compareNum(row['diffSystem']);
      final origDiff = _compareNum(row['diffOriginalSystem']);
      final hasSystem = '${row['systemId'] ?? ''}'.isNotEmpty;
      if (compareFilter == 'diff' && !(diff != null && diff != 0)) return false;
      if (compareFilter == 'up' && !(diff != null && diff > 0)) return false;
      if (compareFilter == 'down' && !(diff != null && diff < 0)) return false;
      if (compareFilter == 'missing' && hasSystem) return false;
      if (compareFilter == 'origdiff' && !(origDiff != null && origDiff != 0)) return false;
      if (keyword.isEmpty) return true;
      for (final field in ['systemCode', 'systemName', 'name', 'sku', 'spec', 'productId']) {
        if ('${row[field] ?? ''}'.toLowerCase().contains(keyword)) return true;
      }
      return false;
    }).toList();
  }

  Widget _compareFileCard(String kind, String title, Map<String, dynamic>? meta, String emptyHint) {
    final name = '${meta?['name'] ?? ''}';
    final count = meta?['count'];
    final uploadedAt = int.tryParse('${meta?['uploadedAt'] ?? ''}') ?? 0;
    final has = meta != null;
    final uploading = compareUploading == kind;
    return Card(child: Padding(
      padding: const EdgeInsets.all(14),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(
            has
                ? '$name${count != null ? ' · $count 列' : ''}${uploadedAt > 0 ? ' · ${fmtDateTime(uploadedAt)}' : ''}'
                : emptyHint,
            style: const TextStyle(fontSize: 12, color: Colors.black54),
          ),
        ])),
        const SizedBox(width: 8),
        OutlinedButton(
          onPressed: compareUploading.isNotEmpty ? null : () => _uploadCompareFile(kind),
          child: Text(uploading ? '讀取中…' : (has ? '更換' : '上傳')),
        ),
      ]),
    ));
  }

  Widget _compareSummaryCard(String label, String value, String hint, Color valueColor) => Container(
        width: 230,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.black12)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: const TextStyle(fontSize: 12, color: Colors.black54)),
          const SizedBox(height: 2),
          Text(value, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: valueColor)),
          Text(hint, style: const TextStyle(fontSize: 11, color: Colors.black54)),
        ]),
      );

  Widget _comparePriceBox(String label, String value, Color color) => Container(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 6),
        decoration: BoxDecoration(color: const Color(0xFFF1F4F3), borderRadius: BorderRadius.circular(8)),
        child: Column(children: [
          Text(label, style: const TextStyle(fontSize: 10, color: Colors.black54)),
          const SizedBox(height: 2),
          Text(value, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: color)),
        ]),
      );

  Widget _compareRowCard(Map<String, dynamic> row) {
    final systemId = '${row['systemId'] ?? ''}';
    final diff = _compareNum(row['diffSystem']);
    final origDiffSystem = _compareNum(row['diffOriginalSystem']);
    final shopeePrice = _compareNum(row['shopeePrice']);
    final systemPrice = _compareNum(row['systemPrice']);
    final code = '${row['systemCode'] ?? ''}';
    final systemName = '${row['systemName'] ?? ''}';
    final shopeeName = '${row['name'] ?? ''}';
    final sku = '${row['sku'] ?? ''}';
    final spec = '${row['spec'] ?? ''}';
    final matchBy = '${row['matchBy'] ?? ''}';
    final key = '${row['key'] ?? ''}';
    Color tone = Colors.transparent;
    var badgeText = '一致';
    Color badgeColor = Colors.black54;
    if (systemId.isEmpty) {
      tone = compareWarnColor;
      badgeText = '盤點表對不到';
      badgeColor = compareWarnColor;
    } else if (shopeePrice == null || systemPrice == null) {
      badgeText = '缺價格';
    } else if (diff != null && diff > 0) {
      tone = compareUpColor;
      badgeText = '蝦皮貴 ${_compareFmtDiff(diff)}';
      badgeColor = compareUpColor;
    } else if (diff != null && diff < 0) {
      tone = compareDownColor;
      badgeText = '蝦皮便宜 ${_compareFmtDiff(diff)}';
      badgeColor = compareDownColor;
    }
    final metaParts = <String>[];
    metaParts.add('蝦皮貨號 ${sku.isEmpty ? '—' : sku}');
    if (spec.isNotEmpty) metaParts.add('規格 $spec');
    if (matchBy.isNotEmpty && matchBy != '貨號') metaParts.add('用$matchBy對到');
    final busy = compareBusyKey == key;
    final canApply = systemId.isNotEmpty && shopeePrice != null && diff != null && diff != 0;
    final titleName = systemName.isNotEmpty ? systemName : (shopeeName.isNotEmpty ? shopeeName : '（沒有品名）');
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.black12),
      ),
      child: IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(width: 4, color: tone),
        Expanded(child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${code.isEmpty ? '' : '$code '}$titleName', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 2),
                Text(metaParts.join(' · '), style: const TextStyle(fontSize: 11, color: Colors.black54), maxLines: 1, overflow: TextOverflow.ellipsis),
                if (shopeeName.isNotEmpty && systemName.isNotEmpty && shopeeName != systemName)
                  Text('蝦皮品名：$shopeeName', style: const TextStyle(fontSize: 11, color: Colors.black54), maxLines: 1, overflow: TextOverflow.ellipsis),
              ])),
              const SizedBox(width: 8),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(badgeText, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: badgeColor)),
                if (origDiffSystem != null && origDiffSystem != 0)
                  Padding(padding: const EdgeInsets.only(top: 2), child: Text('原始 Excel 差 ${_compareFmtDiff(origDiffSystem)}', style: const TextStyle(fontSize: 10, color: Colors.black54))),
              ]),
            ]),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: _comparePriceBox('原始 Excel', _compareFmtPrice(row['originalPrice']), Colors.black87)),
              const SizedBox(width: 6),
              Expanded(child: _comparePriceBox('現在盤點表', _compareFmtPrice(systemPrice), Colors.black87)),
              const SizedBox(width: 6),
              Expanded(child: _comparePriceBox('蝦皮', _compareFmtPrice(shopeePrice), diff != null && diff > 0 ? compareUpColor : (diff != null && diff < 0 ? compareDownColor : Colors.black87))),
            ]),
            if (canApply)
              Align(alignment: Alignment.centerRight, child: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: OutlinedButton(
                  onPressed: busy ? null : () => _applyComparePrice(row),
                  child: Text(busy ? '寫入中…' : '把盤點表售價改成 ${_compareFmtPrice(shopeePrice)}'),
                ),
              )),
          ]),
        )),
      ])),
    );
  }

  Widget _comparePage() {
    final hasShopee = compareShopeeMeta != null || compareRows.isNotEmpty;
    int countOf(String key) => int.tryParse('${compareSummary[key] ?? ''}') ?? 0;
    final filters = <Map<String, dynamic>>[
      {'key': 'diff', 'label': '只看有差異', 'count': countOf('diffCount'), 'color': Colors.black87},
      {'key': 'up', 'label': '蝦皮漲價', 'count': countOf('upCount'), 'color': compareUpColor},
      {'key': 'down', 'label': '蝦皮降價', 'count': countOf('downCount'), 'color': compareDownColor},
      {'key': 'missing', 'label': '盤點表對不到', 'count': countOf('unmatched'), 'color': compareWarnColor},
      {'key': 'origdiff', 'label': '原始 Excel 有差', 'count': countOf('origDiffCount'), 'color': Colors.black87},
      {'key': 'all', 'label': '全部', 'count': countOf('shopeeRows'), 'color': Colors.black87},
    ];
    final filtered = _filteredCompareRows;
    final shown = filtered.take(compareLimit).toList();
    final originalCount = int.tryParse('${compareOriginalMeta?['count'] ?? ''}') ?? 0;
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text('價格即時比對表', style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(width: 12),
          const Expanded(child: Text('上傳蝦皮下載的 Excel 和原始 Excel，三份價格並排：原始 Excel、現在盤點表售價、蝦皮售價。', style: TextStyle(color: Colors.black54))),
          const SizedBox(width: 8),
          OutlinedButton.icon(onPressed: compareLoading ? null : _loadCompare, icon: const Icon(Icons.refresh), label: Text(compareLoading ? '讀取中…' : '重新整理')),
          const SizedBox(width: 8),
          FilledButton.icon(
            onPressed: compareExporting || !hasShopee || compareUploading.isNotEmpty ? null : _exportCompare,
            icon: const Icon(Icons.download),
            label: Text(compareExporting ? '匯出中…' : '匯出 Excel'),
          ),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: _compareFileCard('shopee', '① 蝦皮下載的 Excel', compareShopeeMeta, '還沒上傳（蝦皮賣家中心 → 我的商品 → 匯出，或批次修改表的 Excel／CSV）')),
          const SizedBox(width: 12),
          Expanded(child: _compareFileCard('original', '② 原始 Excel（商品主檔）', compareOriginalMeta, '還沒上傳（一開始給的「蝦皮商品主檔」Excel，要有商品編號、售價欄位）')),
        ]),
        if (compareUploading.isNotEmpty) const Padding(padding: EdgeInsets.only(top: 10), child: LinearProgressIndicator()),
        if (compareNotice.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(compareNotice, style: const TextStyle(color: Colors.redAccent))),
        const SizedBox(height: 12),
        if (!hasShopee)
          const Expanded(child: Center(child: Text('先上傳蝦皮下載的 Excel，比對表就會出現在這裡。')))
        else ...[
          Wrap(spacing: 10, runSpacing: 10, children: [
            _compareSummaryCard('蝦皮列數', '${countOf('shopeeRows')}', '比對到盤點表 ${countOf('matched')} 列', Colors.black87),
            _compareSummaryCard('價格有差異', '${countOf('diffCount')}', '漲 ${countOf('upCount')} · 降 ${countOf('downCount')}', compareUpColor),
            _compareSummaryCard('盤點表對不到', '${countOf('unmatched')}', '蝦皮有、盤點表找不到這筆', compareWarnColor),
            _compareSummaryCard(
              '原始 Excel',
              '$originalCount',
              compareOriginalMeta == null ? '還沒上傳原始 Excel' : '跟盤點表不同價 ${countOf('origDiffCount')} 筆${countOf('origMissing') > 0 ? ' · 對不到 ${countOf('origMissing')}' : ''}',
              Colors.black87,
            ),
          ]),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 6, children: filters.map((entry) {
            final key = '${entry['key']}';
            final selected = compareFilter == key;
            final tone = entry['color'] as Color;
            return ChoiceChip(
              label: Text('${entry['label']} ${entry['count']}'),
              selected: selected,
              onSelected: (_) => setState(() { compareFilter = key; compareLimit = 200; }),
              labelStyle: TextStyle(color: selected ? Colors.white : tone, fontSize: 12, fontWeight: FontWeight.w600),
              selectedColor: brand,
              backgroundColor: Colors.grey.shade100,
              showCheckmark: false,
            );
          }).toList()),
          const SizedBox(height: 10),
          Row(children: [
            SizedBox(width: 320, child: TextField(
              controller: compareSearch,
              onChanged: (value) => setState(() { compareQuery = value; compareLimit = 200; }),
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: '搜尋編號、品名、蝦皮貨號', border: OutlineInputBorder(), isDense: true),
            )),
            const SizedBox(width: 10),
            Text('符合 ${filtered.length} 列', style: const TextStyle(color: Colors.black54)),
          ]),
          const SizedBox(height: 10),
          Expanded(child: filtered.isEmpty
              ? const Center(child: Text('這個條件下沒有商品。'))
              : ListView.builder(
                  itemCount: shown.length + (filtered.length > compareLimit ? 1 : 0),
                  itemBuilder: (context, index) {
                    if (index >= shown.length) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Center(child: OutlinedButton(
                          onPressed: () => setState(() => compareLimit += 300),
                          child: Text('顯示更多（還有 ${filtered.length - compareLimit} 列）'),
                        )),
                      );
                    }
                    return _compareRowCard(shown[index]);
                  },
                )),
        ],
      ]),
    );
  }

  Widget _restorePage() => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('復原', style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 8),
          const Text('把雲端商品寫回下載當時的值，價格變動會留一筆復原紀錄。新增的商品不會被刪除。'),
          const SizedBox(height: 16),
          FilledButton.icon(onPressed: busy ? null : _restoreAll, icon: const Icon(Icons.history), label: const Text('復原全部修改到下載當時')),
          const SizedBox(height: 16),
          Card(child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('版本：Windows 作業台 $appVersion · 已連接盤點台雲端資料庫。'),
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
                OutlinedButton.icon(
                  onPressed: () => showUpdateLogDialog(context),
                  icon: const Icon(Icons.receipt_long),
                  label: const Text('查看更新紀錄'),
                ),
                OutlinedButton.icon(
                  onPressed: () => _uploadUpdateLog(),
                  icon: const Icon(Icons.cloud_upload_outlined),
                  label: const Text('上傳更新紀錄'),
                ),
              ]),
            ]),
          )),
        ]),
      );
}

/// 更新紀錄檢視：顯示 update.log 最後幾萬字，可複製全部。
Future<void> showUpdateLogDialog(BuildContext context) async {
  final text = await WorkbenchUpdater.readLog();
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('更新紀錄'),
      content: SizedBox(
        width: 760,
        height: 440,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: const Color(0xFFF1F4F3), borderRadius: BorderRadius.circular(8)),
            child: SingleChildScrollView(child: SelectableText(
              text.trim().isEmpty ? '目前還沒有更新紀錄。' : text,
              style: const TextStyle(fontSize: 12, height: 1.4),
            )),
          )),
          const SizedBox(height: 8),
          SelectableText('紀錄檔位置：${WorkbenchUpdater.logPath}', style: const TextStyle(fontSize: 12, color: Colors.black54)),
        ]),
      ),
      actions: [
        TextButton(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: text));
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已複製更新紀錄')));
            }
          },
          child: const Text('複製全部'),
        ),
        FilledButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('關閉')),
      ],
    ),
  );
}

/// 一鍵更新的進度對話框：五個步驟 + 進度條 + 目前訊息；失敗時可看紀錄、關閉。
class _UpdateProgressDialog extends StatelessWidget {
  const _UpdateProgressDialog({required this.version, required this.progress, required this.onClose});
  final String version;
  final ValueListenable<UpdateProgress> progress;
  final VoidCallback onClose;

  static const steps = ['檢查更新檔', '下載更新檔', '驗證檔案完整', '解開更新檔', '套用更新並重新開啟'];

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('更新到 $version'),
      content: SizedBox(
        width: 480,
        child: ValueListenableBuilder<UpdateProgress>(
          valueListenable: progress,
          builder: (context, value, _) {
            final failed = value.failed;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < steps.length; i++) ...[
                  Row(children: [
                    Icon(
                      i < value.stage
                          ? Icons.check_circle
                          : (i == value.stage ? (failed ? Icons.error : Icons.timelapse) : Icons.radio_button_unchecked),
                      size: 18,
                      color: i < value.stage
                          ? brand
                          : (i == value.stage ? (failed ? Colors.redAccent : brand) : Colors.black26),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      steps[i],
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: i == value.stage ? FontWeight.w700 : FontWeight.w400,
                        color: i <= value.stage ? Colors.black87 : Colors.black45,
                      ),
                    ),
                  ]),
                  const SizedBox(height: 6),
                ],
                const SizedBox(height: 4),
                LinearProgressIndicator(value: value.fraction),
                const SizedBox(height: 8),
                Text(
                  value.message,
                  style: TextStyle(fontSize: 12, color: failed ? Colors.redAccent : Colors.black54),
                ),
                if (failed) ...[
                  const SizedBox(height: 12),
                  Row(children: [
                    OutlinedButton(
                      onPressed: () => showUpdateLogDialog(context),
                      child: const Text('查看更新紀錄'),
                    ),
                    const Spacer(),
                    FilledButton(onPressed: onClose, child: const Text('關閉')),
                  ]),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}
