import 'dart:convert';
import 'dart:io';

/// Windows 商品作業台一鍵更新：檢查 GitHub Release，發現新版就下載。
///
/// 優先用「免安裝版壓縮檔（Windows-Workbench-Portable.zip）」直接換掉程式資料夾裡的
/// 檔案再重新開啟，全程不執行任何安裝程式：
/// 之前用 Inno Setup 安裝程式更新時，使用者的防毒（Avira）會把安裝程式判斷成
/// 會亂倒檔案的程式並把剛裝好的程式檔案刪掉，結果只剩「解除安裝」、程式不見了。
/// 下載完一定對 GitHub 提供的 SHA-256 檢查碼驗過才套用；沒有壓縮檔時才退回舊的安裝程式。
class WorkbenchAsset {
  const WorkbenchAsset({
    required this.name,
    required this.url,
    required this.size,
    this.digest = '',
  });
  final String name;
  final String url;
  final int size;

  /// GitHub Release 附的檔案檢查碼，格式 sha256:<hex>；舊的 Release 可能沒有。
  final String digest;

  /// 檢查碼裡的 SHA-256（小寫十六進位），沒有就是空字串。
  String get sha256 {
    final text = digest.trim().toLowerCase();
    if (text.startsWith('sha256:')) return text.substring(7).trim();
    return '';
  }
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

  /// 一鍵更新用的免安裝版壓縮檔：先找檔名含 portable 的 zip，再找任何 zip。
  WorkbenchAsset? get portable {
    for (final asset in assets) {
      final lower = asset.name.toLowerCase();
      if (lower.endsWith('.zip') && lower.contains('portable')) return asset;
    }
    for (final asset in assets) {
      if (asset.name.toLowerCase().endsWith('.zip')) return asset;
    }
    return null;
  }

  /// 安裝版 exe：舊版更新程式與全新安裝時使用。
  WorkbenchAsset? get installer {
    for (final asset in assets) {
      final lower = asset.name.toLowerCase();
      if (lower.endsWith('.exe')) return asset;
    }
    return null;
  }

  /// 這次更新要下載的檔案：有壓縮檔就用壓縮檔，沒有才用安裝程式。
  WorkbenchAsset? get preferred => portable ?? installer;
}

class WorkbenchUpdater {
  /// 目前版本：發新版時跟著改，CI 打 tag 用 workbench-v<這裡的版本>。
  static const currentVersion = '0.3.10';
  static const releasesPage =
      'https://github.com/Desm054495/shopee-inventory-app/releases/latest';
  static const _api =
      'https://api.github.com/repos/Desm054495/shopee-inventory-app/releases/latest';
  static const exeName = 'windows_product_workbench.exe';

  /// 從 tag 取出 X.Y.Z，例如 workbench-v0.3.2 -> 0.3.2。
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
          digest: '${m['digest'] ?? ''}',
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

  /// 下載更新檔到系統暫存目錄，回傳存檔路徑。
  /// 下載完會核對檔案大小與 GitHub 附的 SHA-256 檢查碼，對不上就丟出錯誤、不套用。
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
      if (asset.size > 0 && received != asset.size) {
        throw Exception('下載的檔案不完整（收到 $received，應該是 ${asset.size} bytes），請再試一次。');
      }
      final wanted = asset.sha256;
      if (wanted.isNotEmpty) {
        final actual = await sha256Of(savePath);
        if (actual.toLowerCase() != wanted.toLowerCase()) {
          throw Exception('下載的檔案檢查碼不符，檔案可能損壞或被換掉，已停止更新。');
        }
      }
      return savePath;
    } finally {
      client.close(force: true);
    }
  }

  /// 算檔案的 SHA-256：用 Windows 內建的 certutil，沒有時改用 PowerShell Get-FileHash。
  static Future<String> sha256Of(String path) async {
    if (!Platform.isWindows) {
      throw Exception('只有 Windows 可以用這個更新方式。');
    }
    final cert = await Process.run('certutil', ['-hashfile', path, 'SHA256']);
    if (cert.exitCode == 0) {
      final hex = '${cert.stdout}'
          .split(RegExp(r'[\r\n]+'))
          .map((line) => line.replaceAll(' ', '').trim())
          .firstWhere((line) => RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(line), orElse: () => '');
      if (hex.isNotEmpty) return hex.toLowerCase();
    }
    final escaped = path.replaceAll("'", "''");
    final ps = await Process.run('powershell', [
      '-NoProfile',
      '-Command',
      "(Get-FileHash -Algorithm SHA256 -LiteralPath '$escaped').Hash",
    ]);
    final hex = '${ps.stdout}'.trim();
    if (ps.exitCode != 0 || hex.isEmpty) {
      throw Exception('算不出下載檔案的檢查碼。');
    }
    return hex.toLowerCase();
  }

  /// 把更新壓縮檔解到暫存資料夾，回傳放著新版程式的資料夾。
  static Future<String> extractPortable(String zipPath) async {
    final parent = File(zipPath).parent;
    final dest = Directory('${parent.path}${Platform.pathSeparator}extracted');
    if (dest.existsSync()) dest.deleteSync(recursive: true);
    dest.createSync(recursive: true);
    final escapedZip = zipPath.replaceAll("'", "''");
    final escapedDest = dest.path.replaceAll("'", "''");
    final result = await Process.run('powershell', [
      '-NoProfile',
      '-ExecutionPolicy',
      'Bypass',
      '-Command',
      "Expand-Archive -LiteralPath '$escapedZip' -DestinationPath '$escapedDest' -Force",
    ]);
    if (result.exitCode != 0) {
      throw Exception('解開更新檔失敗：${result.stderr}');
    }
    final root = Directory(dest.path);
    if (File('${root.path}${Platform.pathSeparator}$exeName').existsSync()) {
      return root.path;
    }
    // 壓縮檔裡多包了一層資料夾時，往裡面找主程式。
    for (final entity in root.listSync()) {
      if (entity is Directory) {
        final candidate = '${entity.path}${Platform.pathSeparator}$exeName';
        if (File(candidate).existsSync()) return entity.path;
      }
    }
    throw Exception('更新檔裡找不到 $exeName。');
  }

  /// 用解開的新版檔案覆蓋目前程式資料夾，再重新開啟作業台。
  ///
  /// 會先寫一支 PowerShell 腳本到暫存資料夾，等這個程式結束後才覆蓋檔案
  ///（程式還開著時 exe 與 DLL 被鎖住，不能直接蓋），蓋完自動啟動新版。
  static Future<void> applyPortableUpdate(String sourceDir) async {
    final sep = Platform.pathSeparator;
    final exePath = Platform.resolvedExecutable;
    final appDir = File(exePath).parent.path;
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final scriptDir = await Directory.systemTemp.createTemp('workbench_apply_');
    final scriptPath = '${scriptDir.path}${sep}apply_update_$stamp.ps1';
    final logPath = '${scriptDir.path}${sep}update.log';
    final script = '''
\$ErrorActionPreference = 'Continue'
\$log = '$logPath'
Add-Content -LiteralPath \$log -Value ("[{0}] 開始套用更新（等待程式關閉）pid={1}" -f (Get-Date), \$args[0])
\$deadline = (Get-Date).AddSeconds(60)
while ((Get-Date) -lt \$deadline) {
  \$p = Get-Process -Id ([int]\$args[0]) -ErrorAction SilentlyContinue
  if (-not \$p) { break }
  Start-Sleep -Milliseconds 300
}
Start-Sleep -Milliseconds 1000
robocopy \$args[1] \$args[2] /E /R:5 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null
\$code = \$LASTEXITCODE
Add-Content -LiteralPath \$log -Value ("[{0}] robocopy exit={1}" -f (Get-Date), \$code)
Start-Process -FilePath (Join-Path \$args[2] \$args[3]) -WorkingDirectory \$args[2]
if (\$code -lt 8) {
  Start-Sleep -Seconds 3
  Remove-Item -LiteralPath \$args[1] -Recurse -Force -ErrorAction SilentlyContinue
  Add-Content -LiteralPath \$log -Value "更新完成"
} else {
  Add-Content -LiteralPath \$log -Value "覆蓋檔案失敗，已重新開啟原本的程式"
}
''';
    // 加 UTF-8 BOM，Windows 內建的 PowerShell 5 才不會把中文當成別的編碼讀壞。
    await File(scriptPath).writeAsString('\uFEFF$script', flush: true);
    await Process.start(
      'powershell.exe',
      [
        '-NoProfile',
        '-ExecutionPolicy',
        'Bypass',
        '-WindowStyle',
        'Hidden',
        '-File',
        scriptPath,
        '$pid',
        sourceDir,
        appDir,
        exeName,
      ],
      mode: ProcessStartMode.detached,
    );
    exit(0);
  }

  /// 舊的更新方式：啟動安裝程式並關閉目前的作業台（只在沒有免安裝版壓縮檔時用）。
  static Future<void> launchInstaller(String path) async {
    await Process.start(path, ['/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART'],
        mode: ProcessStartMode.detached);
    exit(0);
  }

  static Future<void> openReleasesPage() async {
    if (Platform.isWindows) {
      await Process.run('cmd', ['/c', 'start', '', releasesPage]);
    }
  }
}
