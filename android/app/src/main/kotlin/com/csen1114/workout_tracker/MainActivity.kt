package com.csen1114.workout_tracker

import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
  override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    registerDeviceChannel(flutterEngine)
  }

  /// `PluginNotificationsGateway.deviceChannel` in Dart: the Android version,
  /// so Settings shows "Exact timing" only where Android 12+ has the
  /// exact-alarm switch (below it, the notification plugin reports exact
  /// alarms as allowed, which they always are).
  private fun registerDeviceChannel(flutterEngine: FlutterEngine) {
    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "workout_tracker/device")
      .setMethodCallHandler { call, result ->
        if (call.method == "androidSdk") result.success(Build.VERSION.SDK_INT) else result.notImplemented()
      }
  }
}
