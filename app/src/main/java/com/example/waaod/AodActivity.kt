package com.example.waaod

import android.app.Activity
import android.graphics.Color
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
        val icon = ImageView(this).apply { setImageDrawable(packageManager.getApplicationIcon(WA)) }
        setContentView(FrameLayout(this).apply {
            setBackgroundColor(Color.BLACK)
            addView(icon, FrameLayout.LayoutParams(110, 110, Gravity.CENTER))
            setOnClickListener { finish() }
        })
        window.insetsController?.hide(android.view.WindowInsets.Type.systemBars())
    }
    override fun onDestroy() { if (current === this) current = null; super.onDestroy() }
}
