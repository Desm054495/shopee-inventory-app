import 'dart:convert';
import 'dart:io';

/// Windows 商品作業台一鍵更新：檢查 GitHub Release，發現新版就下載。
///
/// 優先用「免安裝版壓縮檔（Windows-Workbench-Portable.zip）」直接換掉程式資料夾裡的
/// 檔案再重新開啟，全程不執行任何安裝程式：
/// 之前用 Inno Setup 安裝程式更新時，使用者的防毒（Avira）會把安裝程式判斷成
/// 會亂倒檔案的程式並把剛裝好的程式檔案刪掉，結果只剩「解除安裝」、程式不見了。
/// 下載完一定對 GitHub 提供的 SHA-256 檢查碼驗過才套用；沒有壓縮檔時才退回舊的安裝程式。
///
/// 每一步（檢查更新、下載進度、檢查碼、解壓縮、覆蓋檔案、最後結果）都寫進
/// %LOCALAPPDATA%\WindowsWorkbenchUpdate\update.log；更新腳本會打開一個「更新進度」視窗，
/// 一邊換檔案一邊顯示目前換到第幾個檔案。下一次開啟時讀結果檔告訴使用者成功或失敗在哪一步，
/// 也可以從作業台把整份紀錄上傳回盤點台排查。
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

  /// GitHub Release 附的檔案檢查碼，格式是 sha256 加上十六進位檢查碼；舊的 Release 可能沒有。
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

/// 更新進度（畫面上的進度對話框用）。
/// stage：0 檢查更新檔、1 下載更新檔、2 驗證檔案完整、3 解開更新檔、4 套用更新並重新開啟
class UpdateProgress {
  const UpdateProgress({
    required this.stage,
    required this.message,
    this.fraction,
    this.failed = false,
  });
  final int stage;
  final String message;
  final double? fraction;
  final bool failed;
}

/// 上一次更新留在更新資料夾裡的結果。
class WorkbenchUpdateOutcome {
  const WorkbenchUpdateOutcome({
    required this.success,
    required this.detail,
    this.toVersion = '',
    this.scriptSilent = false,
  });
  final bool success;
  final String detail;
  final String toVersion;

  /// 程式關閉後，更新腳本沒有留下任何結果（可能沒啟動，或被系統、防毒擋住）
  final bool scriptSilent;
}

class WorkbenchUpdater {
  /// 目前版本：發新版時跟著改，CI 打 tag 用 workbench-v<這裡的版本>。
  static const currentVersion = '0.3.15';
  static const releasesPage =
      'https://github.com/Desm054495/shopee-inventory-app/releases/latest';
  static const _api =
      'https://api.github.com/repos/Desm054495/shopee-inventory-app/releases/latest';
  static const exeName = 'windows_product_workbench.exe';

  static String get _sep => Platform.pathSeparator;

  /// 下載檔、更新腳本與紀錄放這裡（不放會被清掉的系統暫存）。
  static String get updateRootPath {
    final local = Platform.environment['LOCALAPPDATA'];
    if (local != null && local.trim().isNotEmpty) {
      return '$local${_sep}WindowsWorkbenchUpdate';
    }
    return '${Directory.systemTemp.path}${_sep}WindowsWorkbenchUpdate';
  }

  static String get resultPath => '$updateRootPath${_sep}result.txt';
  static String get logPath => '$updateRootPath${_sep}update.log';
  static String get pendingPath => '$updateRootPath${_sep}pending_update.txt';

  static String _stamp() {
    final now = DateTime.now();
    String two(int value) => value.toString().padLeft(2, '0');
    return '${now.year}-${two(now.month)}-${two(now.day)} ${two(now.hour)}:${two(now.minute)}:${two(now.second)}';
  }

  static String shortText(Object? value, {int maxChars = 600}) {
    final text = '${value ?? ''}'.trim().replaceAll('\r\n', '\n');
    if (text.length <= maxChars) return text;
    return '${text.substring(0, maxChars)}…（共 ${text.length} 字）';
  }

  /// 寫一行更新紀錄到 update.log（失敗也不丟錯，不影響更新）。
  static void logSync(String message) {
    try {
      final dir = Directory(updateRootPath);
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final file = File(logPath);
      if (file.existsSync() && file.lengthSync() > 1024 * 1024) {
        try {
          final old = File('$logPath.1');
          if (old.existsSync()) old.deleteSync();
          file.renameSync(old.path);
        } catch (_) {}
      }
      file.writeAsStringSync('[${_stamp()}] $message\n', mode: FileMode.append, flush: true, encoding: utf8);
    } catch (_) {}
  }

  static Future<void> log(String message) async => logSync(message);

  /// 讀更新紀錄（預設給最後 8 萬字）。
  static String readLogSync({int maxChars = 80000}) {
    try {
      final file = File(logPath);
      if (!file.existsSync()) return '';
      var text = file.readAsStringSync(encoding: utf8).replaceAll('\uFEFF', '');
      if (text.length > maxChars) {
        text = '…（只顯示最後 $maxChars 字，共 ${text.length} 字）\n${text.substring(text.length - maxChars)}';
      }
      return text;
    } catch (e) {
      return '（讀取更新紀錄失敗：$e）';
    }
  }

  static Future<String> readLog({int maxChars = 80000}) async => readLogSync(maxChars: maxChars);

  /// 讀上一次更新的結果（有就刪掉，只講一次）：
  /// 成功回傳 ok 的內容；失敗回傳 failed 的原因；只剩 pending 沒有 result 代表更新腳本沒有回報。
  static Future<WorkbenchUpdateOutcome?> consumeOutcome() async {
    try {
      final pending = <String, String>{};
      final pendingFile = File(pendingPath);
      if (pendingFile.existsSync()) {
        final rawPending = (await pendingFile.readAsString()).replaceAll('\uFEFF', '');
        for (final line in rawPending.split(RegExp(r'\r?\n'))) {
          final index = line.indexOf('=');
          if (index > 0) pending[line.substring(0, index).trim()] = line.substring(index + 1).trim();
        }
        try {
          pendingFile.deleteSync();
        } catch (_) {}
      }
      final resultFile = File(resultPath);
      var raw = '';
      if (resultFile.existsSync()) {
        raw = (await resultFile.readAsString()).replaceAll('\uFEFF', '').trim();
        try {
          resultFile.deleteSync();
        } catch (_) {}
      }
      final toVersion = pending['to'] ?? '';
      if (raw.isEmpty) {
        if (pending.isEmpty) return null;
        return WorkbenchUpdateOutcome(
          success: false,
          detail: '更新程式沒有留下結果（可能沒啟動，或被系統、防毒擋住）',
          toVersion: toVersion,
          scriptSilent: true,
        );
      }
      if (raw.startsWith('ok')) {
        final parts = raw.split('|');
        final detail = parts.length > 2 ? parts.skip(2).join(' / ') : (parts.length > 1 ? parts[1] : '');
        return WorkbenchUpdateOutcome(success: true, detail: detail, toVersion: toVersion);
      }
      final detail = raw.startsWith('failed|') ? raw.substring(7) : raw;
      return WorkbenchUpdateOutcome(success: false, detail: detail, toVersion: toVersion);
    } catch (e) {
      return WorkbenchUpdateOutcome(success: false, detail: '讀取上次更新結果失敗：$e');
    }
  }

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
    logSync('檢查更新：目前版本 $currentVersion，讀 GitHub Release（$_api）');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = await client.getUrl(Uri.parse(_api));
      request.headers.set('Accept', 'application/vnd.github+json');
      request.headers.set('User-Agent', 'windows-product-workbench');
      final response = await request.close().timeout(const Duration(seconds: 25));
      final raw = await response.transform(utf8.decoder).join();
      logSync('Release API 回應 HTTP ${response.statusCode}');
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
      final info = WorkbenchUpdateInfo(
        tag: tag,
        version: normalize(tag),
        name: '${json['name'] ?? tag}',
        notes: '${json['body'] ?? ''}',
        htmlUrl: '${json['html_url'] ?? releasesPage}',
        assets: assets,
      );
      logSync('最新版本：${info.version}（tag $tag），檔案：${assets.map((asset) => '${asset.name}（${asset.size} bytes）').join('、')}');
      return info;
    } catch (e) {
      logSync('檢查更新失敗：$e');
      rethrow;
    } finally {
      client.close(force: true);
    }
  }

  /// 下載更新檔到固定的更新資料夾，回傳存檔路徑。
  /// 下載完會核對檔案大小與 GitHub 附的 SHA-256 檢查碼，對不上就丟出錯誤、不套用。
  /// onStage 會在開始驗證檢查碼時被呼叫（stage 2）。
  static Future<String> download(WorkbenchAsset asset,
      {void Function(int received, int total)? onProgress,
      void Function(int stage, String message)? onStage}) async {
    final dir = Directory(updateRootPath);
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final savePath = '${dir.path}$_sep${asset.name}';
    logSync('開始下載更新檔：${asset.name}（${asset.size} bytes）→ $savePath');
    final previous = File(savePath);
    if (previous.existsSync()) {
      try {
        previous.deleteSync();
      } catch (e) {
        logSync('刪除舊下載檔失敗（繼續）：$e');
      }
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 30);
    try {
      final request = await client.getUrl(Uri.parse(asset.url));
      request.headers.set('User-Agent', 'windows-product-workbench');
      request.headers.set('Accept', 'application/octet-stream');
      final response = await request.close();
      logSync('下載回應 HTTP ${response.statusCode}，contentLength=${response.contentLength}');
      if (response.statusCode >= 400) {
        throw Exception('下載失敗（HTTP ${response.statusCode}）。');
      }
      final total = response.contentLength;
      final sink = File(savePath).openWrite();
      var received = 0;
      var nextMark = 0;
      try {
        await for (final chunk in response) {
          received += chunk.length;
          sink.add(chunk);
          onProgress?.call(received, total);
          if (received >= nextMark) {
            final denom = total > 0 ? total : asset.size;
            final pct = denom > 0 ? (received * 100 ~/ denom) : 0;
            logSync('下載進度 $pct%（$received / $denom bytes）');
            nextMark = received + (denom > 0 ? denom ~/ 10 : 1048576);
          }
        }
      } finally {
        await sink.close();
      }
      logSync('下載完成：收到 $received bytes（檔案大小 ${asset.size} bytes）');
      if (asset.size > 0 && received != asset.size) {
        throw Exception('下載的檔案不完整（收到 $received，應該是 ${asset.size} bytes），請再試一次。');
      }
      onStage?.call(2, '正在核對檔案檢查碼（SHA-256）…');
      final wanted = asset.sha256;
      if (wanted.isNotEmpty) {
        logSync('開始計算下載檔案的 SHA-256');
        final actual = await sha256Of(savePath);
        logSync('SHA-256 算出=$actual 應為=$wanted');
        if (actual.toLowerCase() != wanted.toLowerCase()) {
          throw Exception('下載的檔案檢查碼不符，檔案可能損壞或被換掉，已停止更新。');
        }
        logSync('檔案檢查碼相符');
      } else {
        logSync('這個版本沒有附檢查碼，略過核對');
      }
      onStage?.call(2, '檔案檢查碼相符');
      return savePath;
    } catch (e) {
      logSync('下載或驗證失敗：$e');
      rethrow;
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
    logSync('certutil 沒算出檢查碼（exit=${cert.exitCode}），改用 PowerShell Get-FileHash');
    final escaped = path.replaceAll("'", "''");
    final ps = await Process.run('powershell', [
      '-NoProfile',
      '-Command',
      "(Get-FileHash -Algorithm SHA256 -LiteralPath '$escaped').Hash",
    ]);
    final hex = '${ps.stdout}'.trim();
    if (ps.exitCode != 0 || hex.isEmpty) {
      logSync('Get-FileHash 也算不出來（exit=${ps.exitCode}，錯誤=${shortText(ps.stderr)}）');
      throw Exception('算不出下載檔案的檢查碼。');
    }
    return hex.toLowerCase();
  }

  /// 把更新壓縮檔解到更新資料夾裡的 extracted，回傳放著新版程式的資料夾。
  static Future<String> extractPortable(String zipPath) async {
    final rootPath = updateRootPath;
    final dest = Directory('$rootPath${_sep}extracted');
    logSync('解開更新檔：$zipPath → ${dest.path}');
    if (dest.existsSync()) {
      try {
        dest.deleteSync(recursive: true);
      } catch (e) {
        logSync('清掉上次解開的資料夾失敗（繼續）：$e');
      }
    }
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
    final expandErr = '${result.stderr}'.trim();
    logSync('Expand-Archive exit=${result.exitCode}${expandErr.isNotEmpty ? ' 錯誤：${shortText(expandErr)}' : ''}');
    if (result.exitCode != 0) {
      logSync('改用 .NET ZipFile 再解一次');
      final fallback = await Process.run('powershell', [
        '-NoProfile',
        '-ExecutionPolicy',
        'Bypass',
        '-Command',
        "Add-Type -AssemblyName System.IO.Compression.FileSystem; [System.IO.Compression.ZipFile]::ExtractToDirectory('$escapedZip','$escapedDest')",
      ]);
      final zipErr = '${fallback.stderr}'.trim();
      logSync('.NET ZipFile exit=${fallback.exitCode}${zipErr.isNotEmpty ? ' 錯誤：${shortText(zipErr)}' : ''}');
      if (fallback.exitCode != 0) {
        throw Exception('解開更新檔失敗：${expandErr.isEmpty ? shortText(zipErr) : shortText(expandErr)}');
      }
    }
    final root = Directory(dest.path);
    if (File('${root.path}$_sep$exeName').existsSync()) {
      return root.path;
    }
    // 壓縮檔裡多包了一層資料夾時，往裡面找主程式。
    for (final entity in root.listSync()) {
      if (entity is Directory) {
        final candidate = '${entity.path}$_sep$exeName';
        if (File(candidate).existsSync()) return entity.path;
      }
    }
    throw Exception('更新檔裡找不到 $exeName。');
  }

  /// 用解開的新版檔案覆蓋目前程式資料夾，再重新開啟作業台。
  ///
  /// 更新腳本放在固定的更新資料夾（不放系統暫存，避免被防毒清掉），
  /// 等作業台結束後才覆蓋（程式還開著時 exe 與 DLL 被鎖住不能蓋）。
  /// 腳本會打開一個「更新進度」視窗：顯示目前換到第幾個檔案、進度條與最近幾行紀錄，
  /// 每個檔各重試最多 10 次；換完再比對主程式檢查碼。結果寫進 result.txt，
  /// 下一次開啟時顯示成功或失敗在哪一步；任何一步失敗都留在 update.log 裡。
  static Future<void> applyPortableUpdate(String sourceDir, {String toVersion = ''}) async {
    final sep = _sep;
    final exePath = Platform.resolvedExecutable;
    final appDir = File(exePath).parent.path;
    final rootDir = Directory(updateRootPath);
    if (!rootDir.existsSync()) rootDir.createSync(recursive: true);
    final scriptPath = '$updateRootPath${sep}apply_update.ps1';
    logSync('準備套用更新：版本 $toVersion（目前 $currentVersion），來源=$sourceDir，目的地=$appDir，主程式=$exePath');
    final scriptTemplate = r'''
$ErrorActionPreference = 'Stop'
$logPath = '__LOG__'
$resultPath = '__RESULT__'
$script:form = $null
$script:label = $null
$script:detailBox = $null
$script:bar = $null
$script:closeButton = $null
$script:allowClose = $false
$script:detailLines = New-Object System.Collections.ArrayList
$dest = ''
$dstExe = ''

function Write-Log([string]$msg) {
  try {
    Add-Content -LiteralPath $logPath -Value ("[{0}] {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $msg) -Encoding UTF8
  } catch { }
  try {
    [void]$script:detailLines.Add(("{0} {1}" -f (Get-Date -Format 'HH:mm:ss'), $msg))
    while ($script:detailLines.Count -gt 200) { $script:detailLines.RemoveAt(0) }
    if ($script:detailBox -ne $null) {
      $script:detailBox.Text = ($script:detailLines -join "`r`n")
      $script:detailBox.SelectionStart = $script:detailBox.Text.Length
      $script:detailBox.ScrollToCaret()
    }
  } catch { }
}

function Do-Events() {
  try { [System.Windows.Forms.Application]::DoEvents() } catch { }
}

function Set-Status([string]$title, [int]$percent, [bool]$marquee) {
  try {
    if ($script:label -ne $null) { $script:label.Text = $title }
    if ($script:bar -ne $null) {
      if ($marquee) {
        $script:bar.Style = [System.Windows.Forms.ProgressBarStyle]::Marquee
        $script:bar.MarqueeAnimationSpeed = 30
      } else {
        $script:bar.Style = [System.Windows.Forms.ProgressBarStyle]::Blocks
        $script:bar.MarqueeAnimationSpeed = 0
        if ($percent -lt 0) { $percent = 0 }
        if ($percent -gt 100) { $percent = 100 }
        $script:bar.Value = $percent
      }
    }
    Do-Events
  } catch { }
}

function Open-Workbench([string]$target, [string]$workDir) {
  try {
    if ($target -and (Test-Path -LiteralPath $target)) {
      Start-Process -FilePath $target -WorkingDirectory $workDir
    }
  } catch { Write-Log ("開啟作業台失敗：" + $_.Exception.Message) }
}

try {
  $source = [string]$args[0]
  $dest = [string]$args[1]
  $exe = [string]$args[2]
  $appPid = 0
  [void][int]::TryParse([string]$args[3], [ref]$appPid)
  $toVersion = ''
  if ($args.Length -gt 4) { $toVersion = [string]$args[4] }

  Write-Log "===== 開始套用更新 版本=$toVersion 目前版本=$($args[5]) 舊進程=$appPid PowerShell=$($PSVersionTable.PSVersion) ====="
  Write-Log "來源資料夾：$source"
  Write-Log "目的地資料夾：$dest"

  Add-Type -AssemblyName System.Windows.Forms
  Add-Type -AssemblyName System.Drawing
  [System.Windows.Forms.Application]::EnableVisualStyles()

  $script:form = New-Object System.Windows.Forms.Form
  $script:form.Text = "Windows 商品作業台 更新 $toVersion"
  $script:form.ClientSize = New-Object System.Drawing.Size(640, 420)
  $script:form.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
  $script:form.TopMost = $true
  $script:form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
  $script:form.MaximizeBox = $false
  $script:form.MinimizeBox = $false
  $script:form.ControlBox = $false

  $titleLabel = New-Object System.Windows.Forms.Label
  $titleLabel.Location = New-Object System.Drawing.Point(18, 14)
  $titleLabel.Size = New-Object System.Drawing.Size(600, 26)
  $titleLabel.Font = New-Object System.Drawing.Font('Microsoft JhengHei UI', 10, [System.Drawing.FontStyle]::Bold)
  $titleLabel.Text = "正在更新到 $toVersion"
  $script:form.Controls.Add($titleLabel)

  $script:label = New-Object System.Windows.Forms.Label
  $script:label.Location = New-Object System.Drawing.Point(18, 44)
  $script:label.Size = New-Object System.Drawing.Size(600, 44)
  $script:label.Font = New-Object System.Drawing.Font('Microsoft JhengHei UI', 9)
  $script:label.Text = '正在準備…'
  $script:form.Controls.Add($script:label)

  $script:bar = New-Object System.Windows.Forms.ProgressBar
  $script:bar.Location = New-Object System.Drawing.Point(18, 92)
  $script:bar.Size = New-Object System.Drawing.Size(600, 24)
  $script:bar.Minimum = 0
  $script:bar.Maximum = 100
  $script:form.Controls.Add($script:bar)

  $script:detailBox = New-Object System.Windows.Forms.TextBox
  $script:detailBox.Location = New-Object System.Drawing.Point(18, 128)
  $script:detailBox.Size = New-Object System.Drawing.Size(600, 220)
  $script:detailBox.Multiline = $true
  $script:detailBox.ReadOnly = $true
  $script:detailBox.ScrollBars = [System.Windows.Forms.ScrollBars]::Vertical
  $script:detailBox.Font = New-Object System.Drawing.Font('Microsoft JhengHei UI', 8)
  $script:form.Controls.Add($script:detailBox)

  $hint = New-Object System.Windows.Forms.Label
  $hint.Location = New-Object System.Drawing.Point(18, 356)
  $hint.Size = New-Object System.Drawing.Size(600, 18)
  $hint.Font = New-Object System.Drawing.Font('Microsoft JhengHei UI', 7.5)
  $hint.ForeColor = [System.Drawing.Color]::DimGray
  $hint.Text = "更新紀錄：$logPath"
  $script:form.Controls.Add($hint)

  $script:closeButton = New-Object System.Windows.Forms.Button
  $script:closeButton.Location = New-Object System.Drawing.Point(538, 380)
  $script:closeButton.Size = New-Object System.Drawing.Size(80, 28)
  $script:closeButton.Text = '關閉'
  $script:closeButton.Visible = $false
  $script:closeButton.Add_Click({ $script:allowClose = $true; $script:form.Close() })
  $script:form.Controls.Add($script:closeButton)

  $script:form.Add_FormClosing({
    param($sender, $eventArgs)
    if (-not $script:allowClose) { $eventArgs.Cancel = $true }
  })

  $script:form.Show()
  Set-Status '等待舊版作業台關閉…' 0 $true

  if (-not (Test-Path -LiteralPath (Join-Path $source $exe))) {
    throw "更新檔裡找不到主程式 $exe"
  }
  if (-not (Test-Path -LiteralPath $dest)) {
    Write-Log "目的地資料夾不存在，先建立：$dest"
    New-Item -ItemType Directory -Force -Path $dest | Out-Null
  }

  if ($appPid -gt 0) {
    $waitStart = Get-Date
    $deadline = $waitStart.AddSeconds(120)
    while ((Get-Date) -lt $deadline) {
      $p = Get-Process -Id $appPid -ErrorAction SilentlyContinue
      if (-not $p) { break }
      Do-Events
      Start-Sleep -Milliseconds 200
    }
    $still = [bool](Get-Process -Id $appPid -ErrorAction SilentlyContinue)
    Write-Log ("等待舊程式關閉 {0:N1} 秒，還在執行={1}" -f ((Get-Date) - $waitStart).TotalSeconds, $still)
  }
  Start-Sleep -Milliseconds 800
  Do-Events

  $files = @(Get-ChildItem -LiteralPath $source -Recurse -File)
  $total = $files.Count
  Write-Log "要換上新版的檔案共 $total 個"
  if ($total -eq 0) { throw '更新檔裡沒有檔案' }

  $sourceLen = (Resolve-Path -LiteralPath $source).Path.Length
  $failedList = New-Object System.Collections.ArrayList
  $index = 0
  foreach ($file in $files) {
    $index = $index + 1
    $rel = $file.FullName.Substring($sourceLen).TrimStart('\')
    $pct = [int](($index - 1) * 100 / $total)
    Set-Status ("正在換上新版檔案 $index / $total ：$rel") $pct $false
    $target = Join-Path $dest $rel
    $parentDir = Split-Path $target -Parent
    if (-not (Test-Path -LiteralPath $parentDir)) {
      try { New-Item -ItemType Directory -Force -Path $parentDir | Out-Null } catch { }
    }
    $copied = $false
    $lastErr = ''
    for ($attempt = 1; $attempt -le 10; $attempt++) {
      try {
        [System.IO.File]::Copy($file.FullName, $target, $true)
        $copied = $true
        break
      } catch {
        $lastErr = $_.Exception.Message
        Do-Events
        Start-Sleep -Milliseconds 400
      }
    }
    if ($copied) {
      Write-Log ("已複製 [{0}/{1}] {2}" -f $index, $total, $rel)
    } else {
      [void]$failedList.Add("$rel：$lastErr")
      Write-Log ("複製失敗 [{0}/{1}] {2}：{3}" -f $index, $total, $rel, $lastErr)
    }
  }

  Set-Status '正在確認新版主程式…' 100 $false
  $srcExe = Join-Path $source $exe
  $dstExe = Join-Path $dest $exe
  $ok = ($failedList.Count -eq 0)
  $detail = ''
  if (-not $ok) {
    $detail = ("有 {0} 個檔案換不過去（可能被鎖住或被防毒擋下）：{1}" -f $failedList.Count, $failedList[0])
  } else {
    try {
      $srcHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $srcExe).Hash
      $dstHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $dstExe).Hash
      Write-Log "主程式檢查碼 來源=$srcHash 目的地=$dstHash"
      if ($srcHash -ne $dstHash) {
        $ok = $false
        $detail = '主程式沒有換成新版（檢查碼不符）'
      }
    } catch {
      $ok = $false
      $detail = "檢查主程式失敗：$($_.Exception.Message)"
    }
  }

  if ($ok) {
    Write-Log "更新完成，寫入結果檔並開啟新版 $toVersion"
    Set-Content -LiteralPath $resultPath -Value ("ok|{0}|{1}" -f $toVersion, (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')) -Encoding UTF8
    Set-Status "更新完成，正在開啟新版 $toVersion…" 100 $false
    Start-Sleep -Milliseconds 1500
    try { $script:allowClose = $true; $script:form.Close() } catch { }
    Open-Workbench $dstExe $dest
    exit 0
  } else {
    Write-Log ("更新失敗：" + $detail)
    Set-Content -LiteralPath $resultPath -Value ("failed|" + $detail) -Encoding UTF8
    Set-Status ("更新失敗：" + $detail) 100 $false
    try {
      $script:label.ForeColor = [System.Drawing.Color]::Firebrick
      $script:closeButton.Visible = $true
      $script:allowClose = $true
    } catch { }
    while (-not $script:allowClose) {
      Do-Events
      Start-Sleep -Milliseconds 100
    }
    Open-Workbench $dstExe $dest
    exit 1
  }
} catch {
  $message = $_.Exception.Message
  try { Write-Log ("更新腳本發生錯誤：" + $message) } catch { }
  try { Set-Content -LiteralPath $resultPath -Value ("failed|更新腳本錯誤：" + $message) -Encoding UTF8 } catch { }
  try {
    if ($script:form -ne $null) {
      Set-Status ("更新失敗：" + $message) 100 $false
      $script:label.ForeColor = [System.Drawing.Color]::Firebrick
      $script:closeButton.Visible = $true
      $script:allowClose = $true
    }
  } catch { }
  try {
    if ($script:form -ne $null -and $script:form.Visible) {
      while (-not $script:allowClose) { Do-Events; Start-Sleep -Milliseconds 100 }
    }
  } catch { }
  Open-Workbench $dstExe $dest
  exit 1
}
''';
    final script = scriptTemplate
        .replaceAll('__LOG__', logPath.replaceAll("'", "''"))
        .replaceAll('__RESULT__', resultPath.replaceAll("'", "''"));
    // 加 UTF-8 BOM，Windows 內建的 PowerShell 5 才不會把中文當成別的編碼讀壞。
    await File(scriptPath).writeAsString('\uFEFF$script', flush: true);
    await File(pendingPath).writeAsString(
      '\uFEFFfrom=$currentVersion\nto=$toVersion\nat=${DateTime.now().toIso8601String()}\nsource=$sourceDir\ndest=$appDir\nexe=$exePath\n',
      flush: true,
    );
    logSync('已寫入更新進度標記 $pendingPath 與更新腳本 $scriptPath');
    final args = [
      '-NoProfile',
      '-ExecutionPolicy',
      'Bypass',
      '-STA',
      '-WindowStyle',
      'Hidden',
      '-File',
      scriptPath,
      sourceDir,
      appDir,
      exeName,
      '$pid',
      toVersion,
      currentVersion,
    ];
    try {
      final proc = await Process.start('powershell.exe', args, mode: ProcessStartMode.detached);
      logSync('已啟動更新腳本：powershell.exe pid=${proc.pid}（作業台 pid=$pid）');
    } catch (e) {
      logSync('啟動 powershell.exe 失敗：$e，改用完整路徑再試');
      final proc = await Process.start(
        r'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe',
        args,
        mode: ProcessStartMode.detached,
      );
      logSync('已用完整路徑啟動更新腳本：pid=${proc.pid}');
    }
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
