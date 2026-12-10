import 'dart:convert';
import 'dart:io';

/// Windows 商品作業台一鍵更新：檢查 GitHub Release，發現新版就下載安裝。
/// 版本來源是 GitHub Release（repo 公開時免登入即可檢查）。
class WorkbenchAsset {
  const WorkbenchAsset({required this.name, required this.url, required this.size});
  final String name;
  final String url;
  final int size;
}

class WorkbenchUpdateInfo {
  const WorkbenchUpdateInfo({
    required this.tag,
    required this.version,
    required this.name,
    required this.notes,
    required this.htmlUrl,
    required this.assets,
  });
  final String tag;
  final String version;
  final String name;
  final String notes;
  final String htmlUrl;
  final List<WorkbenchAsset> assets;

  /// 優先找安裝版 exe（檔名 Windows-Workbench-Setup），找不到就找任何 exe，都沒有就拿第一個附件。
  WorkbenchAsset? get installer {
    for (final asset in assets) {
      final lower = asset.name.toLowerCase();
      if (lower.endsWith('.exe') && lower.contains('workbench')) return asset;
    }
    for (final asset in assets) {
      if (asset.name.toLowerCase().endsWith('.exe')) return asset;
    }
    return assets.isEmpty ? null : assets.first;
  }
}

class WorkbenchUpdater {
  /// 目前版本：發新版時跟著改，CI 打 tag 用 workbench-v<這裡的版本>。
  static const currentVersion = '0.3.1';
  static const releasesPage =
      'https://github.com/Desm054495/shopee-inventory-app/releases/latest';
  static const _api =
      'https://api.github.com/repos/Desm054495/shopee-inventory-app/releases/latest';

  /// 從 tag 取出 X.Y.Z，例如 workbench-v0.3.1 -> 0.3.1。
  static String normalize(String raw) {
    final match = RegExp(r'(\d+)\.(\d+)\.(\d+)').firstMatch(raw);
    if (match == null) return raw.trim();
    return '${match.group(1)}.${match.group(2)}.${match.group(3)}';
  }

  /// 回傳正數表示 a 比 b 新，0 相等，負數表示 a 較舊。
  static int compare(String a, String b) {
    List<int> parts(String v) =>
        normalize(v).split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final x = parts(a);
    final y = parts(b);
    for (var i = 0; i < 3; i++) {
      final l = i < x.length ? x[i] : 0;
      final r = i < y.length ? y[i] : 0;
      if (l != r) return l.compareTo(r);
    }
    return 0;
  }

  /// 讀最新 Release。repo 是私人庫時 GitHub 會回 404，這裡會丟出中文說明。
  static Future<WorkbenchUpdateInfo> checkLatest() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = await client.getUrl(Uri.parse(_api));
      request.headers.set('Accept', 'application/vnd.github+json');
      request.headers.set('User-Agent', 'windows-product-workbench');
      final response = await request.close().timeout(const Duration(seconds: 25));
      final raw = await response.transform(utf8.decoder).join();
      if (response.statusCode == 404 || response.statusCode == 401) {
        throw Exception('讀不到 GitHub Release：repo 可能是私人庫，請先將 repo 改公開，或請管理者提供安裝檔。');
      }
      if (response.statusCode >= 400) {
        throw Exception('檢查更新失敗（HTTP ${response.statusCode}）。');
      }
      final json = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      final tag = '${json['tag_name'] ?? ''}';
      final assets = ((json['assets'] as List?) ?? []).map((entry) {
        final m = Map<String, dynamic>.from(entry as Map);
        return WorkbenchAsset(
          name: '${m['name'] ?? ''}',
          url: '${m['browser_download_url'] ?? ''}',
          size: (m['size'] as num?)?.toInt() ?? 0,
        );
      }).where((asset) => asset.url.isNotEmpty).toList();
      return WorkbenchUpdateInfo(
        tag: tag,
        version: normalize(tag),
        name: '${json['name'] ?? tag}',
        notes: '${json['body'] ?? ''}',
        htmlUrl: '${json['html_url'] ?? releasesPage}',
        assets: assets,
      );
    } finally {
      client.close(force: true);
    }
  }

  /// 下載安裝檔到系統暫存目錄，回傳存檔路徑。
  static Future<String> download(WorkbenchAsset asset,
      {void Function(int received, int total)? onProgress}) async {
    final dir = await Directory.systemTemp.createTemp('workbench_update_');
    final savePath = '${dir.path}${Platform.pathSeparator}${asset.name}';
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 30);
    try {
      final request = await client.getUrl(Uri.parse(asset.url));
      request.headers.set('User-Agent', 'windows-product-workbench');
      request.headers.set('Accept', 'application/octet-stream');
      final response = await request.close();
      if (response.statusCode >= 400) {
        throw Exception('下載失敗（HTTP ${response.statusCode}）。');
      }
      final total = response.contentLength;
      final sink = File(savePath).openWrite();
      var received = 0;
      try {
        await for (final chunk in response) {
          final bytes = chunk;
          received += bytes.length;
          sink.add(bytes);
          onProgress?.call(received, total);
        }
      } finally {
        await sink.close();
      }
      return savePath;
    } finally {
      client.close(force: true);
    }
  }

  /// 啟動安裝程式並關閉目前的作業台（讓安裝程式可以覆蓋安裝）。
  static Future<void> launchInstaller(String path) async {
    await Process.start(path, [], mode: ProcessStartMode.detached);
    exit(0);
  }

  static Future<void> openReleasesPage() async {
    if (Platform.isWindows) {
      await Process.run('cmd', ['/c', 'start', '', releasesPage]);
    }
  }
}
