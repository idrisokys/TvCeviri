package com.example.waaod

const val WA = "com.whatsapp"
fun shouldShow(packages: List<String>) = packages.any { it == WA }

/** Uçak modu ana şalter: açıkken özellik kapalı; kapalıyken yalnızca WhatsApp bildirimi varsa göster. */
fun aodWanted(airplane: Boolean, hasWa: Boolean) = !airplane && hasWa
