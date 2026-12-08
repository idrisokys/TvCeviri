package com.example.waaod

import android.app.KeyguardManager
import android.app.Notification
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.PowerManager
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

    /** En son gelen mesajın sohbetini açan intent. Grup özeti yalnızca başka seçenek yoksa kullanılır. */
    fun latestChat(): PendingIntent? = activeNotifications
        .filter { it.packageName == WA && !it.isOngoing && it.notification.contentIntent != null }
        .maxWithOrNull(compareBy<StatusBarNotification>(
            { it.notification.flags and Notification.FLAG_GROUP_SUMMARY == 0 },
            { it.notification.`when` }))
        ?.notification?.contentIntent

    /** Telefon açık ve kilitsizken (örn. cevap yazarken) ikon ekranı kaplamasın. */
    private fun inUse() = getSystemService(PowerManager::class.java).isInteractive &&
        !getSystemService(KeyguardManager::class.java).isKeyguardLocked

    private fun airplane() = Settings.Global.getInt(contentResolver, Settings.Global.AIRPLANE_MODE_ON, 0) == 1

    private fun wanted() = aodWanted(airplane(),
        shouldShow(activeNotifications.filter { !it.isOngoing }.map { it.packageName }))

    private fun show() {
        if (!airplane() && !inUse() && AodActivity.current == null)
            startActivity(Intent(this, AodActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }
}
