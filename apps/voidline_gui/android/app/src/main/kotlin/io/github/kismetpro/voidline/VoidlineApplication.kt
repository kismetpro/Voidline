package io.github.kismetpro.voidline

import android.app.Application

class VoidlineApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        UiProcessReclaimer.install(this)
    }
}
