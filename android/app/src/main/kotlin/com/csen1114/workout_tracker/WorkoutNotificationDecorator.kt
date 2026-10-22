package com.csen1114.workout_tracker

import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import android.os.Build
import android.view.View
import android.widget.RemoteViews

/// The workout's ongoing notification with its buttons in its own layout
/// (owner, 22 Oct: on a friend's Poco X7 Pro, HyperOS showed the exercise,
/// the set and the clock, but never Complete set, +15 or Skip, folded or
/// dragged open). HyperOS draws a notification's custom layout as it is, so
/// the buttons go inside it.
///
/// `flutter_local_notifications` posts the notification (Dart's
/// `PluginNotificationsGateway.showOngoing`), then Dart asks for this
/// (`decorateOngoing` on `workout_tracker/device`). It is read back from the
/// shade and posted again under the same id, with the same title, text,
/// clock and tap, its buttons moved into the layout: their PendingIntents are
/// the plugin's own (its ActionBroadcastReceiver, so the background handler
/// runs them as before). Folded, only the first button (Complete set) fits
/// beside the text; opened, all three. Only on Xiaomi's phones (Xiaomi, Redmi, POCO), where
/// the buttons were missing; elsewhere Android's own buttons show, and stay.
/// `adb shell setprop debug.again.decorate 1` turns it on anywhere, to look at.
object WorkoutNotificationDecorator {
  private val brands = setOf("xiaomi", "redmi", "poco")

  /// The phone hides a notification's buttons, so they go in its layout.
  fun wanted(): Boolean =
    Build.MANUFACTURER.lowercase() in brands || Build.BRAND.lowercase() in brands || debugProperty()

  /// Posts notification [id] again with its buttons in its layout. False
  /// when there is nothing to do: not on this phone, the notification is
  /// gone, or it has no buttons.
  fun decorate(context: Context, id: Int): Boolean {
    // Channels (Android 8) are what it is made anew on; HyperOS is newer.
    if (!wanted() || Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
    val manager = context.getSystemService(NotificationManager::class.java) ?: return false
    val shown = manager.activeNotifications.firstOrNull { it.id == id && it.tag == null } ?: return false
    val notification = shown.notification
    val actions = notification.actions ?: return false
    if (actions.isEmpty()) return false
    val title = notification.extras.getCharSequence(Notification.EXTRA_TITLE)
    val text = notification.extras.getCharSequence(Notification.EXTRA_TEXT)

    fun views(layout: Int, buttons: Int) = RemoteViews(context.packageName, layout).apply {
      setTextViewText(R.id.workout_title, title)
      setTextViewText(R.id.workout_text, text)
      val slots = listOf(R.id.workout_action_0, R.id.workout_action_1, R.id.workout_action_2).take(buttons)
      slots.forEachIndexed { i, slot ->
        val action = actions.getOrNull(i)
        if (action == null) {
          setViewVisibility(slot, View.GONE)
        } else {
          setViewVisibility(slot, View.VISIBLE)
          setTextViewText(slot, action.title)
          setOnClickPendingIntent(slot, action.actionIntent)
        }
      }
    }

    // Made anew from what the plugin set, not recovered: a recovered builder
    // kept the buttons under the layout too, so they showed twice.
    val extras = notification.extras
    val builder = Notification.Builder(context, notification.channelId)
      .setSmallIcon(notification.smallIcon)
      .setColor(notification.color)
      .setContentTitle(title)
      .setContentText(text)
      .setContentIntent(notification.contentIntent)
      .setDeleteIntent(notification.deleteIntent)
      .setCategory(notification.category)
      .setVisibility(notification.visibility)
      .setOngoing(notification.flags and Notification.FLAG_ONGOING_EVENT != 0)
      .setOnlyAlertOnce(true)
      .setAutoCancel(false)
      .setWhen(notification.`when`)
      .setShowWhen(extras.getBoolean(Notification.EXTRA_SHOW_WHEN))
      .setUsesChronometer(extras.getBoolean(Notification.EXTRA_SHOW_CHRONOMETER))
      .setCustomContentView(views(R.layout.workout_notification, buttons = 1))
      .setCustomBigContentView(views(R.layout.workout_notification_big, buttons = 3))
      .setStyle(Notification.DecoratedCustomViewStyle())
      .setChronometerCountDown(extras.getBoolean(EXTRA_CHRONOMETER_COUNT_DOWN))
    if (notification.timeoutAfter > 0) builder.setTimeoutAfter(notification.timeoutAfter)
    manager.notify(id, builder.build())
    return true
  }

  /// `Notification.EXTRA_CHRONOMETER_COUNT_DOWN`, hidden from the SDK.
  private const val EXTRA_CHRONOMETER_COUNT_DOWN = "android.chronometerCountDown"

  private fun debugProperty(): Boolean = try {
    val get = Class.forName("android.os.SystemProperties").getMethod("get", String::class.java)
    get.invoke(null, "debug.again.decorate") == "1"
  } catch (e: Exception) {
    false
  }
}
