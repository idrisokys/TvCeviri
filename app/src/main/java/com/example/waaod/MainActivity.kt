package com.example.waaod

import android.app.Activity
import android.app.TimePickerDialog
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.provider.Settings
import android.widget.Button
import android.widget.LinearLayout

class MainActivity : Activity() {
    private fun fmt(m: Int) = "%02d:%02d".format(m / 60, m % 60)

    override fun onCreate(b: Bundle?) {
        super.onCreate(b)
        fun btn(t: String, click: () -> Unit) = Button(this).apply { text = t; setOnClickListener { click() } }
        fun go(i: Intent) = { startActivity(i) }
        val open = btn("") {}; val close = btn("") {}
        fun refresh() { open.text = "Açılma saati: ${fmt(Prefs.start(this))}"; close.text = "Kapanma saati: ${fmt(Prefs.end(this))}" }
        fun pick(isStart: Boolean) {
            val cur = if (isStart) Prefs.start(this) else Prefs.end(this)
            TimePickerDialog(this, { _, h, m ->
                val v = h * 60 + m
                if (isStart) Prefs.set(this, v, Prefs.end(this)) else Prefs.set(this, Prefs.start(this), v)
                Alarms.schedule(this); WaService.instance?.update(); refresh()
            }, cur / 60, cur % 60, true).show()
        }
        open.setOnClickListener { pick(true) }; close.setOnClickListener { pick(false) }
        refresh()
        setContentView(LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL; setPadding(48, 96, 48, 48)
            addView(open); addView(close)
            addView(btn("1) Bildirim erişimi ver", go(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))))
            addView(btn("2) Diğer uygulamaların üstünde göster", go(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:$packageName")))))
            addView(btn("3) Pil kısıtlamasını kapat", go(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))))
        })
    }
}
