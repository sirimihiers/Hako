package dev.hako.app

import android.app.Activity
import android.app.KeyguardManager
import android.content.Intent
import android.content.ContentValues
import android.content.Context
import android.media.AudioManager
import android.media.MediaScannerConnection
import android.net.ConnectivityManager
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.provider.Settings
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File
import java.io.IOException
import java.util.Locale
import java.util.concurrent.Executors
import kotlin.math.roundToInt

class MainActivity : FlutterActivity() {
  private val exportExecutor = Executors.newSingleThreadExecutor()
  private val mainHandler = Handler(Looper.getMainLooper())
  private data class BackupRequest(val file: File, val export: Boolean,
                                   val result: MethodChannel.Result)
  private var backupRequest: BackupRequest? = null
  private val backupRequestCode = 7329
  private val diagnosticLogRequestCode = 7330
  private var diagnosticLogRequest: Pair<ByteArray, MethodChannel.Result>? = null
  private val deviceAuthRequestCode = 7331
  private var deviceAuthRequest: MethodChannel.Result? = null
  private val maxBackupBytes = 2L * 1024 * 1024 * 1024

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    requestHighestRefreshRate()
  }

  override fun onWindowFocusChanged(hasFocus: Boolean) {
    super.onWindowFocusChanged(hasFocus)
    if (hasFocus) {
      requestHighestRefreshRate()
    }
  }

  @Suppress("DEPRECATION")
  private fun requestHighestRefreshRate() {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
    val currentDisplay = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
      display
    } else {
      windowManager.defaultDisplay
    } ?: return
    val currentMode = currentDisplay.mode
    val bestMode = currentDisplay.supportedModes
      .filter {
        it.physicalWidth == currentMode.physicalWidth &&
          it.physicalHeight == currentMode.physicalHeight
      }
      .maxByOrNull { it.refreshRate }
      ?: return
    val attrs = window.attributes
    if (attrs.preferredDisplayModeId != bestMode.modeId ||
      attrs.preferredRefreshRate != bestMode.refreshRate
    ) {
      attrs.preferredDisplayModeId = bestMode.modeId
      attrs.preferredRefreshRate = bestMode.refreshRate
      window.attributes = attrs
    }
  }

  override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "hako/x_public_links")
      .setMethodCallHandler { call, result ->
        val url = call.arguments as? String
        if (call.method != "open") {
          result.notImplemented()
        } else if (url == null || !Regex(
          "https://x[.]com/(?:i/lists/[1-9][0-9]{0,19}|[A-Za-z0-9_]{1,15}(?:/media|/lists/[A-Za-z0-9_-]{1,100})?)"
        ).matches(url)) {
          result.success(false)
        } else {
          try {
            startActivity(Intent(Intent.ACTION_VIEW, android.net.Uri.parse(url))
              .addCategory(Intent.CATEGORY_BROWSABLE))
            result.success(true)
          } catch (_: android.content.ActivityNotFoundException) {
            result.success(false)
          } catch (_: SecurityException) {
            result.success(false)
          }
        }
      }
    MethodChannel(
      flutterEngine.dartExecutor.binaryMessenger,
      "hako/local_media_export",
    ).setMethodCallHandler { call, result ->
      handleLocalMediaExport(call, result)
    }
    MethodChannel(
      flutterEngine.dartExecutor.binaryMessenger,
      "hako/network_proxy",
    ).setMethodCallHandler { call, result ->
      if (call.method == "getProxy") {
        result.success(resolveSystemProxy())
      } else {
        result.notImplemented()
      }
    }
    val messenger = flutterEngine.dartExecutor.binaryMessenger
    MethodChannel(messenger, "hako/backup_document")
      .setMethodCallHandler(::selectBackupDocument)
    MethodChannel(messenger, "hako/device_auth")
      .setMethodCallHandler { call, result ->
        when (call.method) {
          "isAvailable" -> result.success(isDeviceAuthAvailable())
          "authenticate" -> authenticateWithDeviceCredential(
            call.argument<String>("reason") ?: "解锁 Hako",
            result,
          )
          else -> result.notImplemented()
        }
      }
    MethodChannel(messenger, "hako/player_controls")
      .setMethodCallHandler(::handlePlayerControls)
    MethodChannel(
      messenger,
      "hako/source_sessions",
      StandardMethodCodec.INSTANCE,
      messenger.makeBackgroundTaskQueue(),
    ).setMethodCallHandler(SourceSessionStore(applicationContext)::handle)
  }

  /// 设备是否设置了锁屏凭据（PIN / 图案 / 密码）。没有锁屏时没有可用的系统验证。
  private fun isDeviceAuthAvailable(): Boolean {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return false
    val keyguard = getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
    return keyguard?.isDeviceSecure == true
  }

  /// 调起系统确认凭据界面：设备已登记指纹或人脸时由系统一并处理。
  /// 取消、未设置锁屏或无法调起时都返回 false，由 Dart 侧退回 PIN 解锁。
  private fun authenticateWithDeviceCredential(reason: String, result: MethodChannel.Result) {
    if (deviceAuthRequest != null) {
      result.error("DEVICE_AUTH_BUSY", null, null)
      return
    }
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
      result.success(false)
      return
    }
    val keyguard = getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
    if (keyguard == null || !keyguard.isDeviceSecure) {
      result.success(false)
      return
    }
    val intent = keyguard.createConfirmDeviceCredentialIntent("Hako", reason)
    if (intent == null) {
      result.success(false)
      return
    }
    deviceAuthRequest = result
    try {
      @Suppress("DEPRECATION")
      startActivityForResult(intent, deviceAuthRequestCode)
    } catch (_: Exception) {
      deviceAuthRequest = null
      result.success(false)
    }
  }

  private fun selectBackupDocument(call: MethodCall, result: MethodChannel.Result) {    if (call.method == "exportDiagnosticLog") {
      selectDiagnosticLogDocument(call, result)
      return
    }
    if (call.method != "export" && call.method != "import") {
      result.notImplemented()
      return
    }
    if (backupRequest != null || diagnosticLogRequest != null) {
      result.error("BACKUP_BUSY", null, null)
      return
    }
    val export = call.method == "export"
    val file = try {
      File(call.argument<String>("path") ?: throw IOException()).canonicalFile
    } catch (_: Exception) {
      result.error("BACKUP_PATH", null, null)
      return
    }
    if (file.name != "Hako.hakobak" ||
        file.parentFile?.name?.startsWith("backup-picker-") != true ||
        file.parentFile?.parentFile != File(io.flutter.util.PathUtils.getDataDirectory(this), "saved_tmp").canonicalFile ||
        (export && (!file.isFile || file.length() > maxBackupBytes)) ||
        (!export && file.exists())) {
      result.error("BACKUP_PATH", null, null)
      return
    }
    val action = if (export) Intent.ACTION_CREATE_DOCUMENT else Intent.ACTION_OPEN_DOCUMENT
    val intent = Intent(action).apply {
      addCategory(Intent.CATEGORY_OPENABLE)
      type = if (export) "application/octet-stream" else "*/*"
      if (export) putExtra(Intent.EXTRA_TITLE, file.name)
      addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
      if (export) addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
    }
    backupRequest = BackupRequest(file, export, result)
    try {
      @Suppress("DEPRECATION")
      startActivityForResult(intent, backupRequestCode)
    } catch (_: Exception) {
      backupRequest = null
      result.error("BACKUP_PICKER_UNAVAILABLE", null, null)
    }
  }

  private fun selectDiagnosticLogDocument(call: MethodCall, result: MethodChannel.Result) {
    if (backupRequest != null || diagnosticLogRequest != null) {
      result.error("DOCUMENT_BUSY", null, null)
      return
    }
    val bytes = call.argument<ByteArray>("bytes")
    if (bytes == null || bytes.isEmpty() || bytes.size > 256 * 1024) {
      result.error("LOG_SIZE", null, null)
      return
    }
    val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
      addCategory(Intent.CATEGORY_OPENABLE)
      type = "text/plain"
      putExtra(Intent.EXTRA_TITLE, "Hako-subscription-log.txt")
      addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
    }
    diagnosticLogRequest = Pair(bytes, result)
    try {
      @Suppress("DEPRECATION")
      startActivityForResult(intent, diagnosticLogRequestCode)
    } catch (_: Exception) {
      diagnosticLogRequest = null
      result.error("LOG_PICKER_UNAVAILABLE", null, null)
    }
  }

  private fun finishDiagnosticLogExport(resultCode: Int, data: Intent?) {
    val (bytes, result) = diagnosticLogRequest ?: return
    val uri = data?.data
    if (resultCode != Activity.RESULT_OK || uri == null) {
      diagnosticLogRequest = null
      result.success(false)
      return
    }
    exportExecutor.execute {
      val saved = try {
        if (uri.scheme != "content") throw IOException()
        val output = contentResolver.openOutputStream(uri, "wt") ?: throw IOException()
        output.use { it.write(bytes) }
        true
      } catch (_: Exception) {
        false
      }
      mainHandler.post {
        diagnosticLogRequest = null
        if (saved) result.success(true)
        else result.error("LOG_DOCUMENT_IO", null, null)
      }
    }
  }

  @Deprecated("Uses Android Storage Access Framework picker")
  override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
    super.onActivityResult(requestCode, resultCode, data)
    if (requestCode == deviceAuthRequestCode) {
      val pending = deviceAuthRequest
      deviceAuthRequest = null
      pending?.success(resultCode == Activity.RESULT_OK)
      return
    }
    if (requestCode == diagnosticLogRequestCode) {
      finishDiagnosticLogExport(resultCode, data)
      return
    }
    if (requestCode != backupRequestCode) return
    val request = backupRequest ?: return
    val uri = data?.data
    if (resultCode != Activity.RESULT_OK || uri == null) {
      backupRequest = null
      request.result.success(false)
      return
    }
    exportExecutor.execute {
      val error = try {
        if (uri.scheme != "content") throw IOException()
        if (request.export) {
          request.file.inputStream().use { input ->
            val output = contentResolver.openOutputStream(uri, "wt") ?: throw IOException()
            output.use { input.copyTo(it) }
          }
        } else {
          val input = contentResolver.openInputStream(uri) ?: throw IOException()
          input.use {
            if (!request.file.createNewFile()) throw IOException()
            request.file.outputStream().use { output ->
              val buffer = ByteArray(256 * 1024)
              var remaining = maxBackupBytes
              while (true) {
                val read = input.read(buffer)
                if (read < 0) break
                if (read > remaining) throw IOException("backup limit")
                output.write(buffer, 0, read)
                remaining -= read
              }
            }
          }
        }
        false
      } catch (_: Exception) {
        true
      }
      mainHandler.post {
        backupRequest = null
        if (error) request.result.error("BACKUP_DOCUMENT_IO", null, null)
        else request.result.success(true)
      }
    }
  }

  private fun handlePlayerControls(call: MethodCall, result: MethodChannel.Result) {
    when (call.method) {
      "getBrightness" -> result.success(getScreenBrightness())
      "setBrightness" -> {
        val raw = call.argument<Number>("value")?.toDouble()
        if (raw == null || !raw.isFinite()) {
          result.error("INVALID_ARGS", "亮度参数无效。", null)
          return
        }
        val attrs = window.attributes
        attrs.screenBrightness = raw.coerceIn(0.0, 1.0).toFloat()
        window.attributes = attrs
        result.success(null)
      }
      "resetBrightness" -> {
        val attrs = window.attributes
        attrs.screenBrightness = WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
        window.attributes = attrs
        result.success(null)
      }
      "getVolume" -> result.success(getMediaVolume())
      "setVolume" -> {
        val raw = call.argument<Number>("value")?.toDouble()
        if (raw == null || !raw.isFinite()) {
          result.error("INVALID_ARGS", "音量参数无效。", null)
          return
        }
        setMediaVolume(raw)
        result.success(null)
      }
      else -> result.notImplemented()
    }
  }

  private fun getScreenBrightness(): Double {
    val windowBrightness = window.attributes.screenBrightness
    if (windowBrightness in 0f..1f) {
      return windowBrightness.toDouble()
    }
    return try {
      val system = Settings.System.getInt(
        contentResolver,
        Settings.System.SCREEN_BRIGHTNESS,
      )
      (system / 255.0).coerceIn(0.0, 1.0)
    } catch (_: Exception) {
      0.5
    }
  }

  private fun getMediaVolume(): Double {
    val audioManager = getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return 0.5
    val max = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
    if (max <= 0) return 0.5
    val current = audioManager.getStreamVolume(AudioManager.STREAM_MUSIC)
    return (current.toDouble() / max.toDouble()).coerceIn(0.0, 1.0)
  }

  private fun setMediaVolume(value: Double) {
    val audioManager = getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
    val max = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
    if (max <= 0) return
    val target = (value.coerceIn(0.0, 1.0) * max).roundToInt().coerceIn(0, max)
    audioManager.setStreamVolume(AudioManager.STREAM_MUSIC, target, 0)
  }

  /// 读取系统当前生效的 HTTP 代理：
  /// 优先用 ConnectivityManager 的默认网络代理（Wi-Fi 里配置的代理），
  /// 读取不到时再回退到 http.proxyHost / http.proxyPort 系统属性（模拟器常见）。
  private fun resolveSystemProxy(): Map<String, Any>? {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
      try {
        val manager = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
        val proxy = manager?.defaultProxy
        val host = proxy?.host
        val port = proxy?.port ?: 0
        if (!host.isNullOrBlank() && port in 1..65535) {
          return mapOf("host" to host, "port" to port)
        }
      } catch (_: Throwable) {
        // 某些 ROM 不返回默认代理，继续回退系统属性。
      }
    }
    val host = System.getProperty("http.proxyHost")
    val port = System.getProperty("http.proxyPort")?.toIntOrNull() ?: 0
    if (!host.isNullOrBlank() && port in 1..65535) {
      return mapOf("host" to host, "port" to port)
    }
    return null
  }

  override fun onDestroy() {
    exportExecutor.shutdown()
    super.onDestroy()
  }

  private fun handleLocalMediaExport(call: MethodCall, result: MethodChannel.Result) {
    if (call.method != "saveToGallery") {
      result.notImplemented()
      return
    }

    val path = call.argument<String>("path")
    val isVideo = call.argument<Boolean>("isVideo") ?: false
    val rawFileName = call.argument<String>("fileName")

    if (path.isNullOrBlank()) {
      result.error("INVALID_ARGS", "缺少待导出的本地文件路径。", null)
      return
    }

    exportExecutor.execute {
      try {
        val sourceFile = File(path)
        if (!sourceFile.exists()) {
          postError(result, "FILE_NOT_FOUND", "待导出的本地文件不存在。")
          return@execute
        }

        val fileName = sanitizeFileName(rawFileName ?: sourceFile.name, isVideo)
        val mimeType = resolveMimeType(fileName, isVideo)
        val savedUri = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
          saveWithMediaStore(sourceFile, fileName, mimeType, isVideo)
        } else {
          saveToLegacyExternalDir(sourceFile, fileName, mimeType, isVideo)
        }
        mainHandler.post {
          result.success(mapOf("saved" to true, "uri" to savedUri))
        }
      } catch (e: SecurityException) {
        postError(
          result,
          "PERMISSION_DENIED",
          "没有存储写入权限，请前往系统设置开启存储权限。",
        )
      } catch (_: Exception) {
        postError(
          result,
          "SAVE_FAILED",
          "保存到相册失败，请稍后重试。",
        )
      }
    }
  }

  private fun saveWithMediaStore(
    sourceFile: File,
    fileName: String,
    mimeType: String,
    isVideo: Boolean,
  ): String {
    val resolver = applicationContext.contentResolver
    val collection = if (isVideo) {
      MediaStore.Video.Media.EXTERNAL_CONTENT_URI
    } else {
      MediaStore.Images.Media.EXTERNAL_CONTENT_URI
    }
    val relativePath = if (isVideo) {
      "${Environment.DIRECTORY_MOVIES}/Hako"
    } else {
      "${Environment.DIRECTORY_PICTURES}/Hako"
    }

    val values = ContentValues().apply {
      put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
      put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
      put(MediaStore.MediaColumns.RELATIVE_PATH, relativePath)
      put(MediaStore.MediaColumns.IS_PENDING, 1)
    }

    val uri = resolver.insert(collection, values)
      ?: throw IOException("无法创建相册媒体记录。")

    try {
      resolver.openOutputStream(uri)?.use { output ->
        sourceFile.inputStream().use { input ->
          input.copyTo(output)
        }
      } ?: throw IOException("无法打开相册输出流。")

      val doneValues = ContentValues().apply {
        put(MediaStore.MediaColumns.IS_PENDING, 0)
      }
      resolver.update(uri, doneValues, null, null)
      return uri.toString()
    } catch (e: Exception) {
      resolver.delete(uri, null, null)
      throw e
    }
  }

  @Suppress("DEPRECATION")
  private fun saveToLegacyExternalDir(
    sourceFile: File,
    fileName: String,
    mimeType: String,
    isVideo: Boolean,
  ): String {
    val rootDir = Environment.getExternalStoragePublicDirectory(
      if (isVideo) Environment.DIRECTORY_MOVIES else Environment.DIRECTORY_PICTURES,
    )
    val hakoDir = File(rootDir, "Hako")
    if (!hakoDir.exists() && !hakoDir.mkdirs()) {
      throw IOException("无法创建导出目录：${hakoDir.absolutePath}")
    }
    val targetFile = uniqueFile(hakoDir, fileName)
    sourceFile.copyTo(targetFile, overwrite = false)
    MediaScannerConnection.scanFile(
      applicationContext,
      arrayOf(targetFile.absolutePath),
      arrayOf(mimeType),
      null,
    )
    return targetFile.absolutePath
  }

  private fun uniqueFile(dir: File, fileName: String): File {
    val dotIndex = fileName.lastIndexOf('.')
    val base = if (dotIndex > 0) fileName.substring(0, dotIndex) else fileName
    val ext = if (dotIndex > 0) fileName.substring(dotIndex) else ""
    var candidate = File(dir, fileName)
    var index = 1
    while (candidate.exists()) {
      candidate = File(dir, "${base}_$index$ext")
      index++
    }
    return candidate
  }

  private fun sanitizeFileName(raw: String, isVideo: Boolean): String {
    val cleaned = raw.trim().replace(Regex("[^A-Za-z0-9._-]"), "_")
    val fallbackExt = if (isVideo) ".mp4" else ".jpg"
    if (cleaned.isEmpty()) {
      return "hako_${System.currentTimeMillis()}$fallbackExt"
    }
    return if (cleaned.contains('.')) cleaned else "$cleaned$fallbackExt"
  }

  private fun resolveMimeType(fileName: String, isVideo: Boolean): String {
    val ext = fileName.substringAfterLast('.', "").lowercase(Locale.US)
    return if (isVideo) {
      when (ext) {
        "mp4", "m4v" -> "video/mp4"
        "webm" -> "video/webm"
        "mov" -> "video/quicktime"
        "mkv" -> "video/x-matroska"
        else -> "video/mp4"
      }
    } else {
      when (ext) {
        "png" -> "image/png"
        "webp" -> "image/webp"
        "gif" -> "image/gif"
        "jpg", "jpeg" -> "image/jpeg"
        else -> "image/jpeg"
      }
    }
  }

  private fun postError(
    result: MethodChannel.Result,
    code: String,
    message: String,
  ) {
    mainHandler.post {
      result.error(code, message, null)
    }
  }
}
