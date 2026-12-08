package com.example.waaod

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.provider.Settings
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification

class WaService : NotificationListenerService() {
    companion object { var instance: WaService? = null }

    /** Uçak modu değişince anında tetiklenir; polling yok, sadece olay. */
    private val airplaneRx = object : BroadcastReceiver() {
        override fun onReceive(c: Context, i: Intent) { update() }
    }

    override fun onListenerConnected() {
        instance = this
        registerReceiver(airplaneRx, IntentFilter(Intent.ACTION_AIRPLANE_MODE_CHANGED))
        update()
    }
    override fun onListenerDisconnected() {
        instance = null
        try { unregisterReceiver(airplaneRx) } catch (e: IllegalArgumentException) {}
    }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        if (sbn.packageName == WA && !sbn.isOngoing) show()
    }
    override fun onNotificationRemoved(sbn: StatusBarNotification) { if (!wanted()) AodActivity.current?.finish() }

    fun update() { if (wanted()) show() else AodActivity.current?.finish() }

    private fun airplane() = Settings.Global.getInt(contentResolver, Settings.Global.AIRPLANE_MODE_ON, 0) == 1

    private fun wanted() = aodWanted(airplane(),
        shouldShow(activeNotifications.filter { !it.isOngoing }.map { it.packageName }))

    private fun show() {
        if (!airplane() && AodActivity.current == null)
            startActivity(Intent(this, AodActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }
}
