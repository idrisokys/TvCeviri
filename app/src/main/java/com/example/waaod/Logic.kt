package com.example.waaod

const val WA = "com.whatsapp"
fun shouldShow(packages: List<String>) = packages.any { it == WA }

/** Dakika cinsinden (0-1439). start==end ise hep açık. Bitiş dahil değil. */
fun inWindow(now: Int, start: Int, end: Int) = when {
    start == end -> true
    start < end -> now in start until end
    else -> now >= start || now < end
}
