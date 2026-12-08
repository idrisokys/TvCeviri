package com.example.waaod

import android.content.Intent
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification

class WaService : NotificationListenerService() {
    companion object { var instance: WaService? = null }

    override fun onListenerConnected() { instance = this; Alarms.schedule(this); update() }
    override fun onListenerDisconnected() { instance = null }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        if (sbn.packageName == WA && !sbn.isOngoing) show()
    }
    override fun onNotificationRemoved(sbn: StatusBarNotification) { if (!wanted()) AodActivity.current?.finish() }

    /** Alarm tetiklenince: saat penceresi değişti, durumu yeniden hesapla. */
    fun update() { if (wanted()) show() else AodActivity.current?.finish() }

    private fun wanted() = Prefs.nowActive(this) &&
        shouldShow(activeNotifications.filter { !it.isOngoing }.map { it.packageName })

    private fun show() {
        if (Prefs.nowActive(this) && AodActivity.current == null)
            startActivity(Intent(this, AodActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }
}
