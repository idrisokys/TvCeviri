package com.example.waaod

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import java.util.Calendar

object Prefs {
    private fun p(c: Context) = c.getSharedPreferences("p", Context.MODE_PRIVATE)
    fun start(c: Context) = p(c).getInt("start", 23 * 60)
    fun end(c: Context) = p(c).getInt("end", 7 * 60)
    fun set(c: Context, start: Int, end: Int) = p(c).edit().putInt("start", start).putInt("end", end).apply()
    fun nowActive(c: Context): Boolean {
        val n = Calendar.getInstance()
        return inWindow(n[Calendar.HOUR_OF_DAY] * 60 + n[Calendar.MINUTE], start(c), end(c))
    }
}

object Alarms {
    fun schedule(c: Context) {
        val am = c.getSystemService(AlarmManager::class.java)
        listOf(Prefs.start(c) to 1, Prefs.end(c) to 2).forEach { (min, id) ->
            val t = Calendar.getInstance().apply {
                set(Calendar.HOUR_OF_DAY, min / 60); set(Calendar.MINUTE, min % 60)
                set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
                if (timeInMillis <= System.currentTimeMillis()) add(Calendar.DAY_OF_YEAR, 1)
            }.timeInMillis
            val pi = PendingIntent.getBroadcast(c, id, Intent(c, TickReceiver::class.java),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            try { am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, t, pi) }
            catch (e: SecurityException) { am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, t, pi) }
        }
    }
}

class TickReceiver : BroadcastReceiver() {
    override fun onReceive(c: Context, i: Intent) { Alarms.schedule(c); WaService.instance?.update() }
}
