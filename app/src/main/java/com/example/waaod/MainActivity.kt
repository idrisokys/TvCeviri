package com.example.waaod

import android.app.Activity
import android.app.NotificationManager
import android.content.ComponentName
import android.content.Intent
import android.graphics.Color
import android.net.Uri
import android.os.Bundle
import android.os.PowerManager
import android.provider.Settings
import android.view.View
import android.view.WindowInsets
import android.widget.Button
import android.widget.LinearLayout

class MainActivity : Activity() {
    /** İzin ekranlarından dönünce de yeniden kontrol edilir. */
    override fun onResume() {
        super.onResume()
        if (allGranted()) showBlack() else showButtons()
    }

    private fun allGranted() =
        getSystemService(NotificationManager::class.java)
            .isNotificationListenerAccessGranted(ComponentName(this, WaService::class.java)) &&
        Settings.canDrawOverlays(this) &&
        getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(packageName)

    private fun showBlack() {
        setContentView(View(this).apply { setBackgroundColor(Color.BLACK) })
        window.insetsController?.hide(WindowInsets.Type.systemBars())
    }

    private fun showButtons() {
        fun btn(t: String, i: Intent) = Button(this).apply { text = t; setOnClickListener { startActivity(i) } }
        setContentView(LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL; setPadding(48, 96, 48, 48)
            addView(btn("1) Bildirim erişimi ver", Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)))
            addView(btn("2) Diğer uygulamaların üstünde göster",
                Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:$packageName"))))
            addView(btn("3) Pil kısıtlamasını kapat", Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)))
        })
        window.insetsController?.show(WindowInsets.Type.systemBars())
    }
}
