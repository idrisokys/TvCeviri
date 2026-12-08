package com.example.waaod

import android.app.Activity
import android.app.ActivityOptions
import android.app.KeyguardManager
import android.app.PendingIntent
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.view.Gravity
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.ImageView

class AodActivity : Activity() {
    companion object { var current: AodActivity? = null }

    override fun onCreate(b: Bundle?) {
        super.onCreate(b)
        current = this
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        window.attributes = window.attributes.apply { screenBrightness = 0.02f }
        val icon = ImageView(this).apply { setImageResource(R.drawable.ic_aod) }
        setContentView(FrameLayout(this).apply {
            setBackgroundColor(Color.BLACK)
            addView(icon, FrameLayout.LayoutParams(110, 110, Gravity.CENTER))
            setOnClickListener { unlockAndOpen() }
        })
        window.insetsController?.hide(android.view.WindowInsets.Type.systemBars())
    }

    /** Kilitliyse önce kilidi açtırır (PIN/parmak izi), sonra sohbeti açar. */
    private fun unlockAndOpen() {
        val keyguard = getSystemService(KeyguardManager::class.java)
        if (!keyguard.isKeyguardLocked) { openChat(); return }
        keyguard.requestDismissKeyguard(this, object : KeyguardManager.KeyguardDismissCallback() {
            override fun onDismissSucceeded() { openChat() }
        })
    }

    /** Son mesajın bildirimine dokunulmuş gibi davranır; olmazsa WhatsApp'ı açar. */
    private fun openChat() {
        val chat = WaService.instance?.latestChat()
        try {
            if (chat == null) openWhatsApp() else {
                val options = ActivityOptions.makeBasic()
                if (Build.VERSION.SDK_INT >= 34) options.setPendingIntentBackgroundActivityStartMode(
                    ActivityOptions.MODE_BACKGROUND_ACTIVITY_START_ALLOWED)
                chat.send(this, 0, null, null, null, null, options.toBundle())
            }
        } catch (e: PendingIntent.CanceledException) {
            openWhatsApp()
        }
        finish()
    }

    private fun openWhatsApp() {
        packageManager.getLaunchIntentForPackage(WA)?.let { startActivity(it) }
    }

    override fun onDestroy() { if (current === this) current = null; super.onDestroy() }
}
