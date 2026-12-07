package com.csen1114.workout_tracker

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import android.util.Log
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
  private var appLinks: AppLinkChannel? = null
  private var openFiles: OpenFileChannel? = null

  /// Recreated from saved state: the intent it was started with was handled
  /// by the run before.
  private var restored = false

  override fun onCreate(savedInstanceState: Bundle?) {
    restored = savedInstanceState != null
    super.onCreate(savedInstanceState)
  }

  override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    registerDeviceChannel(flutterEngine)
    registerTextRecognition(flutterEngine)
    appLinks = AppLinkChannel(flutterEngine.dartExecutor.binaryMessenger).also {
      if (!restored) it.receive(intent)
    }
    openFiles = OpenFileChannel(this, flutterEngine.dartExecutor.binaryMessenger).also {
      if (!restored) it.receive(intent)
    }
  }

  /// A file opened while the app runs: OpenFileActivity forwards it here
  /// (`singleTop`, with CLEAR_TOP, so this activity gets it); so does an
  /// invite link tapped in a message (the manifest's App Links filter).
  override fun onNewIntent(intent: Intent) {
    super.onNewIntent(intent)
    setIntent(intent)
    appLinks?.receive(intent)
    openFiles?.receive(intent)
  }

  /// `MethodChannelSheetTextReader` in Dart (lib/services/inbody/sheet_text_reader.dart):
  /// the lines of text on a photo (an InBody result sheet), read on the phone
  /// by ML Kit through Play services, nothing sent anywhere (decisions,
  /// 18 Oct). `recognize` takes the image's path and answers a list of
  /// `{t, l, tp, r, b, s}`: each line's text and box as fractions of the
  /// upright image from its top left, and its slant. Errors: `unreadable` (not an image),
  /// `unavailable` (Play services' model isn't there yet), `failed`.
  private fun registerTextRecognition(flutterEngine: FlutterEngine) {
    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "workout_tracker/text_recognition")
      .setMethodCallHandler { call, result ->
        val path = call.arguments as? String
        if (call.method != "recognize" || path == null) {
          result.notImplemented()
          return@setMethodCallHandler
        }
        val image = try {
          InputImage.fromFilePath(this, Uri.fromFile(File(path)))
        } catch (e: Exception) {
          result.error("unreadable", e.message, path)
          return@setMethodCallHandler
        }
        // The box is in the upright image's pixels.
        val turned = image.rotationDegrees == 90 || image.rotationDegrees == 270
        val width = (if (turned) image.height else image.width).toDouble().coerceAtLeast(1.0)
        val height = (if (turned) image.width else image.height).toDouble().coerceAtLeast(1.0)
        TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS).process(image)
          .addOnSuccessListener { text ->
            val lines = mutableListOf<Map<String, Any>>()
            for (block in text.textBlocks) {
              for (line in block.lines) {
                val box = line.boundingBox ?: continue
                // The corners run clockwise from the text's top left; the
                // top edge gives the baseline's drop per step right.
                val corners = line.cornerPoints
                val run = if (corners != null && corners.size == 4) (corners[1].x - corners[0].x) / width else 0.0
                val slope = if (run > 0) (corners!![1].y - corners[0].y) / height / run else 0.0
                lines.add(mapOf(
                  "t" to line.text,
                  "l" to box.left / width,
                  "tp" to box.top / height,
                  "r" to box.right / width,
                  "b" to box.bottom / height,
                  "s" to slope,
                ))
              }
            }
            result.success(lines)
          }
          .addOnFailureListener { e ->
            val waiting = e is com.google.mlkit.common.MlKitException &&
              e.errorCode == com.google.mlkit.common.MlKitException.UNAVAILABLE
            result.error(if (waiting) "unavailable" else "failed", e.message, null)
          }
      }
  }

  /// `PluginNotificationsGateway.deviceChannel` in Dart: the Android version,
  /// so Settings shows "Exact timing" only where Android 12+ has the
  /// exact-alarm switch (below it, the notification plugin reports exact
  /// alarms as allowed, which they always are). `deviceModel`: the maker and
  /// model ("Google", "Pixel 7") that Back up & sync names this phone by
  /// (`describeThisPhone` in Dart), never the name the owner gave it.
  /// `decorateOngoing`: the workout notification [id] posted again with its
  /// buttons in its layout, on phones that hide them (true when it was).
  private fun registerDeviceChannel(flutterEngine: FlutterEngine) {
    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "workout_tracker/device")
      .setMethodCallHandler { call, result ->
        when (call.method) {
          "androidSdk" -> result.success(Build.VERSION.SDK_INT)
          "deviceModel" -> result.success(mapOf("manufacturer" to Build.MANUFACTURER, "model" to Build.MODEL))
          // The workout notification with its buttons in its layout, where
          // the phone hides them (WorkoutNotificationDecorator).
          "decorateOngoing" -> result.success(
            WorkoutNotificationDecorator.decorate(this, (call.arguments as? Int) ?: return@setMethodCallHandler result.success(false)),
          )
          else -> result.notImplemented()
        }
      }
  }
}

/// `MethodChannelAppLinks` in Dart (lib/services/app_links.dart), on channel
/// `workout_tracker/app_links`: a coach's invite link,
/// `https://againgym.web.app/c/…` (the manifest's App Links filter on
/// OpenFileActivity, which forwards it here; nothing else is forwarded). Dart asks for the link the app
/// was opened with (`takeLink`, once); from then on each new one is sent
/// (`link`, the URL as a string). Until Dart asks, the newest waits here.
private class AppLinkChannel(messenger: BinaryMessenger) {
  private val channel = MethodChannel(messenger, "workout_tracker/app_links")
  private var pending: String? = null
  private var ready = false

  init {
    channel.setMethodCallHandler { call, result ->
      if (call.method == "takeLink") {
        ready = true
        result.success(pending)
        pending = null
      } else {
        result.notImplemented()
      }
    }
  }

  fun receive(intent: Intent?) {
    if (intent == null || intent.action != Intent.ACTION_VIEW) return
    // Reopened from Recents: the same intent again, already handled.
    if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
    val uri = intent.data ?: return
    if (uri.scheme != "https" || uri.host != "againgym.web.app") return
    if (uri.path?.startsWith("/c/") != true) return
    val url = uri.toString()
    if (ready) channel.invokeMethod("link", url) else pending = url
  }
}

/// `PlatformOpenedFiles` in Dart (lib/services/opened_files.dart): a
/// `.wtroutine` or `.wtbackup` opened from Files, Drive, Gmail or a chat app
/// (OpenFileActivity's ACTION_VIEW intent filters, forwarded here). The file is
/// copied off the main thread into `cache/opened_files/<uuid>/file.<ext>` (what
/// Dart's getTemporaryDirectory is; Dart deletes the copy once read), then
/// handed over as `{name, path}`, or `{name, error}` when it can't be read or
/// is bigger than any backup.
///
/// Dart asks for the file the app was opened with (`takeOpenedFile`, once);
/// from then on each new one is sent (`openFile`). Until Dart asks, the
/// newest waits here.
private class OpenFileChannel(private val activity: Activity, messenger: BinaryMessenger) {
  private val channel = MethodChannel(messenger, "workout_tracker/open_file")
  private val io = Executors.newSingleThreadExecutor()
  private val main = Handler(Looper.getMainLooper())
  private var pending: Map<String, Any>? = null
  private var ready = false

  init {
    channel.setMethodCallHandler { call, result ->
      if (call.method == "takeOpenedFile") {
        ready = true
        result.success(pending)
        pending = null
      } else {
        result.notImplemented()
      }
    }
    // Copies an earlier run left behind (opened, but never read).
    io.execute { File(activity.cacheDir, FOLDER).deleteRecursively() }
  }

  fun receive(intent: Intent?) {
    if (intent == null || intent.action != Intent.ACTION_VIEW) return
    // Reopened from Recents: the same intent again, already handled.
    if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
    val uri = intent.data ?: return
    // A web link is AppLinkChannel's (an invite), never a file to copy.
    if (uri.scheme == "http" || uri.scheme == "https") return
    io.execute {
      val file = copy(uri)
      main.post { deliver(file) }
    }
  }

  private fun deliver(file: Map<String, Any>) {
    if (ready) channel.invokeMethod("openFile", file) else pending = file
  }

  private fun copy(uri: Uri): Map<String, Any> {
    val name = displayName(uri)
    val folder = File(File(activity.cacheDir, FOLDER), UUID.randomUUID().toString())
    val target = File(folder, copyName(name))
    return try {
      folder.mkdirs()
      val input = activity.contentResolver.openInputStream(uri) ?: run {
        folder.deleteRecursively()
        return mapOf("name" to name, "error" to "unreadable")
      }
      var total = 0L
      input.use { from ->
        target.outputStream().use { to ->
          val buffer = ByteArray(64 * 1024)
          while (true) {
            val n = from.read(buffer)
            if (n < 0) break
            total += n
            if (total > MAX_BYTES) {
              to.close()
              folder.deleteRecursively()
              return mapOf("name" to name, "error" to "too_large")
            }
            to.write(buffer, 0, n)
          }
        }
      }
      mapOf("name" to name, "path" to target.absolutePath)
    } catch (e: Exception) {
      Log.w("OpenFileChannel", "Couldn't copy the opened file", e)
      folder.deleteRecursively()
      mapOf("name" to name, "error" to "unreadable")
    }
  }

  /// The name the other app gave the file (a content URI's path is often an
  /// id), else the URI's last segment.
  private fun displayName(uri: Uri): String {
    if (uri.scheme == "content") {
      try {
        activity.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
          ?.use { c ->
            if (c.moveToFirst() && !c.isNull(0)) {
              val name = c.getString(0)
              if (!name.isNullOrBlank()) return name
            }
          }
      } catch (e: Exception) {
        // Some providers refuse the query; the URI still names something.
      }
    }
    return uri.lastPathSegment?.substringAfterLast('/')?.takeIf { it.isNotBlank() } ?: "file"
  }

  /// The copy's own name: "file" and the extension the other app gave, when
  /// it is a short plain one. Dart reads the name the lifter sees from
  /// `name`; a display name can be longer than the 255 bytes a file name may
  /// have (three a character in Chinese), and cutting it could cut the
  /// extension off.
  private fun copyName(name: String): String =
    "file" + (Regex("\\.[A-Za-z0-9]{1,16}$").find(name)?.value ?: "")

  companion object {
    const val FOLDER = "opened_files"

    /// `BackupFormat.maxTotalBytes`: no backup is bigger.
    const val MAX_BYTES = 1024L * 1024 * 1024
  }
}
