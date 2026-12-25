package com.matthewyjiang.rho.core

import android.content.Context

/** The Rust core's setup, before anything else in this package is used. */
object RhoCore {
    init {
        System.loadLibrary("rho_mobile_core")
    }

    /**
     * Gives the core the app's [context], through which it has Android check
     * the certificate of a machine it reaches over `wss://`. Call it as the
     * app starts; later calls change nothing.
     */
    fun initialize(context: Context) = initializeNative(context.applicationContext ?: context)

    @JvmStatic
    private external fun initializeNative(context: Context)
}
