package com.example.waaod
import org.junit.Assert.*
import org.junit.Test

class LogicTest {
    @Test fun whatsappVarsa_goster() = assertTrue(shouldShow(listOf("com.android.systemui", "com.whatsapp")))
    @Test fun whatsappYoksa_gosterme() = assertFalse(shouldShow(listOf("com.instagram.android")))
    @Test fun bosListe_gosterme() = assertFalse(shouldShow(emptyList()))
    @Test fun business_sayilmaz() = assertFalse(shouldShow(listOf("com.whatsapp.w4b")))

    // uçak modu ana şalter: açıkken özellik kapalı, kapalıyken sadece WhatsApp bildirimi varsa göster
    @Test fun ucakAcik_hicGosterme() = assertFalse(aodWanted(airplane = true, hasWa = true))
    @Test fun ucakAcik_bildirimYok_gosterme() = assertFalse(aodWanted(airplane = true, hasWa = false))
    @Test fun normalde_bildirimYoksa_gosterme() = assertFalse(aodWanted(airplane = false, hasWa = false))
    @Test fun normalde_bildirimVarsa_goster() = assertTrue(aodWanted(airplane = false, hasWa = true))
}
