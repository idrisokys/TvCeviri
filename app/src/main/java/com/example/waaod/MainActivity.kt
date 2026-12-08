package com.example.waaod

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.provider.Settings
import android.widget.Button
import android.widget.LinearLayout

class MainActivity : Activity() {
    override fun onCreate(b: Bundle?) {
        super.onCreate(b)
        fun btn(t: String, click: () -> Unit) = Button(this).apply { text = t; setOnClickListener { click() } }
        fun go(i: Intent) = { startActivity(i) }
        setContentView(LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL; setPadding(48, 96, 48, 48)
            addView(btn("1) Bildirim erişimi ver", go(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))))
            addView(btn("2) Diğer uygulamaların üstünde göster", go(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:$packageName")))))
            addView(btn("3) Pil kısıtlamasını kapat", go(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))))
        })
    }
}
