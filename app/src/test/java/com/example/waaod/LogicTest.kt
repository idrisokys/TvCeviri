package com.example.waaod
import org.junit.Assert.*
import org.junit.Test

class LogicTest {
    @Test fun whatsappVarsa_goster() = assertTrue(shouldShow(listOf("com.android.systemui", "com.whatsapp")))
    @Test fun whatsappYoksa_gosterme() = assertFalse(shouldShow(listOf("com.instagram.android")))
    @Test fun bosListe_gosterme() = assertFalse(shouldShow(emptyList()))
    @Test fun business_sayilmaz() = assertFalse(shouldShow(listOf("com.whatsapp.w4b")))

    // saat penceresi
    @Test fun ayniGun_icinde() = assertTrue(inWindow(600, 540, 1080))   // 10:00, 09-18
    @Test fun ayniGun_disinda() = assertFalse(inWindow(1200, 540, 1080)) // 20:00
    @Test fun geceYarisi_aksam() = assertTrue(inWindow(1410, 1380, 420))  // 23:30, 23-07
    @Test fun geceYarisi_sabah() = assertTrue(inWindow(60, 1380, 420))    // 01:00
    @Test fun geceYarisi_gunduz() = assertFalse(inWindow(720, 1380, 420)) // 12:00
    @Test fun bitisDahilDegil() = assertFalse(inWindow(420, 1380, 420))   // 07:00
    @Test fun baslangicDahil() = assertTrue(inWindow(1380, 1380, 420))    // 23:00
    @Test fun esitse_hepAcik() = assertTrue(inWindow(777, 0, 0))
}
