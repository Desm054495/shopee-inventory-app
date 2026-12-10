package com.shunsyuan.shopee.shopee_inventory_app

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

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
