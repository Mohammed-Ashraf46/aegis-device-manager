package com.aegis.device_app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context?, intent: Intent?) {
        val ctx = context ?: return
        if (intent?.action == Intent.ACTION_BOOT_COMPLETED) {
            if (EngineStore.token(ctx).isNotEmpty()) {
                SyncService.start(ctx, false)
            }
        }
    }
}
