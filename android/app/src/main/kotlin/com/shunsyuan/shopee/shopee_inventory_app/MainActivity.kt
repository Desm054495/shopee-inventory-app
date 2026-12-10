package com.shunsyuan.shopee.shopee_inventory_app

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.net.HttpURLConnection
import java.net.URL

class MainActivity : FlutterActivity() {
    private val channelName = "cubelv/shots"
    private var pending: Map<String, String>? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        val url = call.argument<String>("url").orEmpty()
                        val secret = call.argument<String>("secret").orEmpty()
                        val operator = call.argument<String>("operator").orEmpty()
                        if (url.isEmpty() || secret.isEmpty()) {
                            result.error("config", "缺少雲端網址或密碼", null)
                            return@setMethodCallHandler
                        }
                        if (!hasMediaPermission()) {
                            pending = mapOf("url" to url, "secret" to secret, "operator" to operator)
                            ActivityCompat.requestPermissions(this, mediaPermissions(), REQUEST_MEDIA)
                            result.success("permission")
                            return@setMethodCallHandler
                        }
                        ShotWatchService.start(this, url, secret, operator)
                        result.success("started")
                    }
                    "stop" -> {
                        ShotWatchService.stop(this)
                        result.success("stopped")
                    }
                    "status" -> result.success(ShotWatchService.statusText)
                    else -> result.notImplemented()
                }
            }

        // App 內建更新：下載新版 APK 後開安裝畫面（同一把金鑰覆蓋安裝，資料不會消失）
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cubelv/update")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "downloadAndInstall" -> {
                        val url = call.argument<String>("url").orEmpty()
                        if (url.isEmpty()) {
                            result.error("config", "缺少下載網址", null)
                            return@setMethodCallHandler
                        }
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packageManager.canRequestPackageInstalls()) {
                            val intent = Intent(
                                android.provider.Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                android.net.Uri.parse("package:$packageName"),
                            )
                            startActivity(intent)
                            result.error("permission", "請允許安裝不明應用程式，再按一次檢查更新", null)
                            return@setMethodCallHandler
                        }
                        downloadAndInstall(url, result)
                    }
                    else -> result.notImplemented()
                }
            }

        // 商品照片存放位置：新商品和照片先存在這支手機，按「上傳」才一次同步到 CubeLV
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cubelv/storage")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "appDir" -> {
                        try {
                            val base = getExternalFilesDir(null) ?: filesDir
                            val dir = File(base, "photos")
                            if (!dir.exists()) dir.mkdirs()
                            result.success(dir.absolutePath)
                        } catch (e: Exception) {
                            result.error("storage", e.message ?: "找不到手機儲存空間", null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun downloadAndInstall(url: String, result: MethodChannel.Result) {
        Thread {
            try {
                val dir = File(getExternalFilesDir(null), "updates")
                if (!dir.exists()) dir.mkdirs()
                val file = File(dir, "update.apk")
                val connection = URL(url).openConnection() as HttpURLConnection
                connection.connectTimeout = 20000
                connection.readTimeout = 120000
                connection.instanceFollowRedirects = true
                connection.inputStream.use { input ->
                    file.outputStream().use { output -> input.copyTo(output) }
                }
                connection.disconnect()
                runOnUiThread {
                    try {
                        val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
                        val intent = Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(uri, "application/vnd.android.package-archive")
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(intent)
                        result.success(file.absolutePath)
                    } catch (e: Exception) {
                        result.error("install_failed", e.message ?: "安裝畫面打不開", null)
                    }
                }
            } catch (e: Exception) {
                runOnUiThread { result.error("download_failed", e.message ?: "下載失敗", null) }
            }
        }.start()
    }

    private fun mediaPermissions(): Array<String> =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            arrayOf(Manifest.permission.READ_MEDIA_IMAGES, Manifest.permission.POST_NOTIFICATIONS)
        } else {
            arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)
        }

    private fun hasMediaPermission(): Boolean {
        val permission = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            Manifest.permission.READ_MEDIA_IMAGES
        } else {
            Manifest.permission.READ_EXTERNAL_STORAGE
        }
        return ContextCompat.checkSelfPermission(this, permission) == PackageManager.PERMISSION_GRANTED
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != REQUEST_MEDIA) return
        val config = pending ?: return
        pending = null
        if (hasMediaPermission()) {
            ShotWatchService.start(this, config["url"].orEmpty(), config["secret"].orEmpty(), config["operator"].orEmpty())
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (resultCode == Activity.RESULT_OK) Unit
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
    }

    companion object {
        private const val REQUEST_MEDIA = 4821
    }
}
