# R8 rules for release builds, on top of Flutter's own (flutter_proguard_rules.pro)
# and the ones the libraries bring (Gson's, for flutter_local_notifications 19+).
# The Flutter Gradle plugin adds this file to the release build when it exists.

# flutter_local_notifications keeps scheduled notifications (the rest-over alarm)
# as Gson JSON in its own SharedPreferences, read back when the alarm fires, and
# after a reboot or an update (ScheduledNotificationBootReceiver, in the manifest).
# Its model classes carry no @SerializedName, so keep their names and fields as
# they are: a renamed field reads back empty.
-keep class com.dexterous.flutterlocalnotifications.models.** { *; }

# The lock-screen buttons' receiver and the alarm receivers are named in the
# manifest (kept by AAPT); the background isolate's Dart entry point is found
# through its callback handle, which R8 doesn't see.
-keep class com.dexterous.flutterlocalnotifications.ActionBroadcastReceiver { *; }
-keep class com.dexterous.flutterlocalnotifications.isolate.** { *; }
