package com.matthewyjiang.rho

import android.app.Application
import com.matthewyjiang.rho.core.RhoCore

class RhoApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        RhoCore.initialize(this)
    }
}
