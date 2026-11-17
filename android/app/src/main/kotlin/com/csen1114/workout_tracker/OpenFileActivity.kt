package com.csen1114.workout_tracker

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.util.Log

/// What a `.wtroutine` or `.wtbackup` opened from Files, Drive, Gmail or a chat
/// app starts (the VIEW intent filters in AndroidManifest.xml), and a Strong or
/// Hevy export shared to the app (the SEND filter): its stream is forwarded as
/// if it had been opened, so MainActivity reads every file the one way.
///
/// Those apps often start the viewer inside their own task. A MainActivity
/// started there would be a second one, with a second Flutter engine on the
/// same database and Hive boxes. This activity shows nothing (Theme.NoDisplay,
/// finished in onCreate): it hands the file to the app's one MainActivity, in
/// the app's own task, and is gone. With the app running, its task comes
/// forward and MainActivity gets the file through onNewIntent (whatever was
/// open over it, such as the camera, is closed: the lifter chose to open the
/// file); otherwise the app starts in a task of its own with the file.
///
/// A coach's invite link (an https VIEW, the autoVerify filter) goes the same
/// way: MainActivity's AppLinkChannel takes it, and OpenFileChannel ignores
/// web URLs, so it is never copied as a file.
class OpenFileActivity : Activity() {
  /// A share's file (EXTRA_STREAM). Its read grant came in clipData, which
  /// the platform fills from the stream and which goes on with the file.
  private fun sharedStream(from: Intent): Uri? =
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
      from.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
    } else {
      @Suppress("DEPRECATION")
      from.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
    }

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    val from = intent
    val uri = when (from?.action) {
      Intent.ACTION_VIEW -> from.data
      Intent.ACTION_SEND -> sharedStream(from)
      else -> null
    }
    if (savedInstanceState == null && from != null && uri != null) {
      val forward = Intent(Intent.ACTION_VIEW).apply {
        setClass(this@OpenFileActivity, MainActivity::class.java)
        setDataAndType(uri, from.type)
        clipData = from.clipData
        // The read grant this activity was given goes with the file.
        addFlags(
          Intent.FLAG_ACTIVITY_NEW_TASK or
            Intent.FLAG_ACTIVITY_CLEAR_TOP or
            Intent.FLAG_ACTIVITY_SINGLE_TOP or
            Intent.FLAG_GRANT_READ_URI_PERMISSION
        )
      }
      try {
        startActivity(forward)
      } catch (e: ActivityNotFoundException) {
        Log.w("OpenFileActivity", "MainActivity not found", e)
      } catch (e: SecurityException) {
        Log.w("OpenFileActivity", "Couldn't hand the file over", e)
      }
    }
    finish()
  }
}
