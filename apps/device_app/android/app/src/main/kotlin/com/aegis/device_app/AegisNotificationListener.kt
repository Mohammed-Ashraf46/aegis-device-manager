package com.aegis.device_app

import android.app.Notification
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.Executors

/** Keeps a rolling copy of the last notifications (title / text / app). */
class AegisNotificationListener : NotificationListenerService() {

    private val worker = Executors.newSingleThreadExecutor()

    override fun onDestroy() {
        worker.shutdownNow()
        super.onDestroy()
    }

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        if (sbn == null) return
        val extras = sbn.notification?.extras ?: return
        val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString() ?: ""
        val text = extras.getCharSequence(Notification.EXTRA_TEXT)?.toString()
            ?: extras.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString() ?: ""
        if (title.isBlank() && text.isBlank()) return
        val pkg = sbn.packageName ?: ""
        val time = sbn.postTime

        // Offload JSON array parsing and SharedPreferences updates off the main Looper.
        worker.execute {
            try {
                val arr = try {
                    JSONArray(EngineStore.notifications(baseContext))
                } catch (_: Exception) {
                    JSONArray()
                }
                val item = JSONObject()
                    .put("title", title)
                    .put("text", text)
                    .put("pkg", pkg)
                    .put("time", time)
                val next = JSONArray()
                next.put(item)
                val limit = minOf(arr.length(), 199)
                for (i in 0 until limit) {
                    next.put(arr.get(i))
                }
                EngineStore.setNotifications(baseContext, next.toString())
            } catch (_: Exception) {
            }
        }
    }
}
