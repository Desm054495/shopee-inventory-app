package com.shunsyuan.shopee.shopee_inventory_app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.database.ContentObserver
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.provider.MediaStore
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import java.text.SimpleDateFormat
import android.util.Base64
import java.util.Date
import java.util.Locale

/**
 * 手機截圖自動上傳：盯著相簿，出現新截圖就縮小、送到盤點台的雲端佇列。
 * 盤點台再把它收回來掛在剛點開的商品上。
 */
class ShotWatchService : Service() {
    private lateinit var observer: ContentObserver
    private lateinit var handler: Handler
    private lateinit var thread: HandlerThread
    private var lastUploadedId: Long = 0

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        thread = HandlerThread("shot-watch").also { it.start() }
        handler = Handler(thread.looper)
        observer = object : ContentObserver(handler) {
            override fun onChange(selfChange: Boolean, uri: Uri?) {
                handler.post { scanLatest() }
            }
        }
        contentResolver.registerContentObserver(
            MediaStore.Images.Media.EXTERNAL_CONTENT_URI, true, observer,
        )
        lastUploadedId = prefs().getLong(KEY_LAST_ID, 0L)
        lastUploadedAt = prefs().getLong(KEY_LAST_AT, 0L)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            stopSelf()
            return START_NOT_STICKY
        }
        gasUrl = intent?.getStringExtra(EXTRA_URL) ?: gasUrl
        gasSecret = intent?.getStringExtra(EXTRA_SECRET) ?: gasSecret
        operator = intent?.getStringExtra(EXTRA_OPERATOR) ?: operator
        startForeground(NOTIFICATION_ID, notification("價格截圖自動上傳中", "截圖後會自動傳回盤點台"))
        return START_STICKY
    }

    override fun onDestroy() {
        try {
            contentResolver.unregisterContentObserver(observer)
        } catch (_: Throwable) {
        }
        thread.quitSafely()
        super.onDestroy()
    }

    private fun prefs() = getSharedPreferences(PREFS, MODE_PRIVATE)

    private fun scanLatest() {
        if (gasUrl.isEmpty() || gasSecret.isEmpty()) return
        val since = maxOf(lastUploadedAt, startedAt) - 5000
        val projection = arrayOf(
            MediaStore.Images.Media._ID,
            MediaStore.Images.Media.DISPLAY_NAME,
            MediaStore.Images.Media.DATE_ADDED,
        )
        val selection = "${MediaStore.Images.Media.DATE_ADDED} >= ?"
        val args = arrayOf((since / 1000).toString())
        val cursor = contentResolver.query(
            MediaStore.Images.Media.EXTERNAL_CONTENT_URI, projection, selection, args,
            "${MediaStore.Images.Media.DATE_ADDED} DESC",
        ) ?: return
        try {
            while (cursor.moveToNext()) {
                val id = cursor.getLong(0)
                val name = cursor.getString(1) ?: ""
                if (id <= lastUploadedId && lastUploadedId > 0) continue
                if (!isScreenshot(name)) continue
                val uri = ContentUris.withAppendedId(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, id)
                upload(uri, name, id)
            }
        } finally {
            cursor.close()
        }
    }

    private fun isScreenshot(name: String): Boolean {
        val lower = name.lowercase(Locale.TAIWAN)
        return lower.contains("screenshot") || lower.contains("screen_shot") ||
            name.contains("截圖") || name.contains("螢幕擷取") || name.contains("螢幕快照")
    }

    private fun upload(uri: Uri, name: String, id: Long) {
        try {
            val bitmap = readScaled(uri) ?: return
            val out = ByteArrayOutputStream()
            bitmap.compress(Bitmap.CompressFormat.JPEG, 82, out)
            val base64 = Base64.encodeToString(out.toByteArray(), Base64.NO_WRAP)
            val ts = System.currentTimeMillis()
            val fileName = "shot_android_${id}.jpg"
            val payload = JSONObject().apply {
                put("action", "appendShot")
                put("secret", gasSecret)
                put("ts", ts)
                put("source", "android")
                put("operator", operator)
                put("mimeType", "image/jpeg")
                put("name", fileName)
                put("contentBase64", base64)
                put("pageTitle", name)
            }
            val response = post(payload.toString())
            if (response.contains("\"ok\":true")) {
                lastUploadedId = id
                lastUploadedAt = ts
                uploaded += 1
                prefs().edit().putLong(KEY_LAST_ID, id).putLong(KEY_LAST_AT, ts).apply()
                statusText = "已上傳 $uploaded 張 · ${timeText(ts)}"
                notify("已傳一張截圖", statusText)
            } else {
                statusText = "上傳失敗：${response.take(80)}"
            }
        } catch (error: Throwable) {
            statusText = "上傳失敗：${error.message ?: "網路問題"}"
        }
    }

    private fun readScaled(uri: Uri): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, bounds) }
        var sample = 1
        val maxSide = maxOf(bounds.outWidth, bounds.outHeight)
        while (maxSide / sample > 1500) sample *= 2
        val options = BitmapFactory.Options().apply { inSampleSize = sample }
        val stream: InputStream = contentResolver.openInputStream(uri) ?: return null
        return stream.use { BitmapFactory.decodeStream(it, null, options) }
    }

    private fun post(body: String): String {
        var connection = URL(gasUrl).openConnection() as HttpURLConnection
        connection.requestMethod = "POST"
        connection.doOutput = true
        connection.instanceFollowRedirects = false
        connection.setRequestProperty("Content-Type", "text/plain;charset=utf-8")
        connection.connectTimeout = 20000
        connection.readTimeout = 40000
        connection.outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
        val code = connection.responseCode
        if (code in 300..399) {
            val location = connection.getHeaderField("Location")
            connection.disconnect()
            if (location.isNullOrEmpty()) return ""
            connection = URL(location).openConnection() as HttpURLConnection
            connection.requestMethod = "GET"
            connection.instanceFollowRedirects = true
            connection.connectTimeout = 20000
            connection.readTimeout = 40000
        }
        val stream = if (connection.responseCode >= 400) connection.errorStream else connection.inputStream
        val text = stream?.bufferedReader()?.use { it.readText() } ?: ""
        connection.disconnect()
        return text
    }

    private fun notification(title: String, text: String): Notification {
        ensureChannel()
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        return builder
            .setContentTitle(title)
            .setContentText(text)
            .setSmallIcon(android.R.drawable.ic_menu_camera)
            .setOngoing(true)
            .build()
    }

    private fun notify(title: String, text: String) {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.notify(NOTIFICATION_ID, notification(title, text))
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (manager.getNotificationChannel(CHANNEL) == null) {
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL, "價格截圖", NotificationManager.IMPORTANCE_LOW),
            )
        }
    }

    private fun timeText(ms: Long): String =
        SimpleDateFormat("HH:mm", Locale.TAIWAN).format(Date(ms))

    companion object {
        private const val CHANNEL = "cubelv_shots"
        private const val NOTIFICATION_ID = 9421
        private const val PREFS = "cubelv_shots"
        private const val KEY_LAST_ID = "last_id"
        private const val KEY_LAST_AT = "last_at"
        private const val ACTION_STOP = "com.shunsyuan.shotwatch.STOP"
        private const val EXTRA_URL = "url"
        private const val EXTRA_SECRET = "secret"
        private const val EXTRA_OPERATOR = "operator"

        private var gasUrl: String = ""
        private var gasSecret: String = ""
        private var operator: String = ""
        private var startedAt: Long = System.currentTimeMillis()
        private var lastUploadedAt: Long = 0
        private var uploaded: Int = 0

        @Volatile
        var statusText: String = "尚未啟動"

        fun start(context: Context, url: String, secret: String, person: String) {
            gasUrl = url
            gasSecret = secret
            operator = person
            startedAt = System.currentTimeMillis()
            statusText = "已啟動，等新截圖"
            val intent = Intent(context, ShotWatchService::class.java).apply {
                putExtra(EXTRA_URL, url)
                putExtra(EXTRA_SECRET, secret)
                putExtra(EXTRA_OPERATOR, person)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun stop(context: Context) {
            statusText = "已停止"
            context.stopService(Intent(context, ShotWatchService::class.java))
        }
    }
}
