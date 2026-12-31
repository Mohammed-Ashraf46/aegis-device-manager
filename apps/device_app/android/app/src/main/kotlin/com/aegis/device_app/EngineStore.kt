package com.aegis.device_app

import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.os.Build

/** Small key/value store shared by the native engine (token, endpoints, flags). */
object EngineStore {
    private const val FILE = "aegis_engine"

    fun prefs(ctx: Context): SharedPreferences =
        ctx.getSharedPreferences(FILE, Context.MODE_PRIVATE)

    fun token(ctx: Context): String = prefs(ctx).getString("token", "") ?: ""
    fun deviceId(ctx: Context): String = prefs(ctx).getString("deviceId", "") ?: ""
    fun baseUrl(ctx: Context): String = prefs(ctx).getString("url", "") ?: ""
    fun anonKey(ctx: Context): String = prefs(ctx).getString("key", "") ?: ""

    fun setSession(ctx: Context, token: String, deviceId: String, url: String, key: String) {
        prefs(ctx).edit()
            .putString("token", token)
            .putString("deviceId", deviceId)
            .putString("url", url)
            .putString("key", key)
            .apply()
    }

    fun clearSession(ctx: Context) {
        prefs(ctx).edit()
            .remove("token")
            .remove("deviceId")
            .apply()
    }

    fun setCallRecording(ctx: Context, enabled: Boolean) {
        prefs(ctx).edit().putBoolean("callRec", enabled).apply()
    }

    fun isCallRecording(ctx: Context): Boolean = prefs(ctx).getBoolean("callRec", false)

    fun setNotifications(ctx: Context, json: String) {
        prefs(ctx).edit().putString("notifications", json).apply()
    }

    fun notifications(ctx: Context): String = prefs(ctx).getString("notifications", "[]") ?: "[]"

    // Copy of the raw vault key (base64) so the native background engine can
    // decrypt vault files when the Flutter UI is closed.
    fun vaultKey(ctx: Context): String = prefs(ctx).getString("vaultKey", "") ?: ""

    fun setVaultKey(ctx: Context, b64Key: String) {
        prefs(ctx).edit().putString("vaultKey", b64Key).apply()
    }

    // ------------------------------------------------- screen capture consent

    /** Saves the MediaProjection consent result so later captures skip the dialog. */
    fun setScreenCaptureConsent(ctx: Context, resultCode: Int, data: Intent) {
        val editor = prefs(ctx).edit()
            .putInt("capture_result_code", resultCode)
            .putLong("capture_granted_at", System.currentTimeMillis())
        // Serialise the Intent exactly (Parcel → bytes → base64) so the
        // parcelable extras MediaProjectionManager needs survive a round-trip.
        try {
            val parcel = android.os.Parcel.obtain()
            parcel.writeParcelable(data, 0)
            val bytes = parcel.marshall()
            parcel.recycle()
            editor.putString("capture_intent_bytes", android.util.Base64.encodeToString(bytes, android.util.Base64.NO_WRAP))
        } catch (_: Exception) {
            // Fallback to the URI form (works for simple intents).
            editor.putString("capture_intent_parcel", data.toUri(0))
        }
        editor.apply()
    }

    fun captureResultCode(ctx: Context): Int = prefs(ctx).getInt("capture_result_code", 0)

    fun captureGrantedAt(ctx: Context): Long = prefs(ctx).getLong("capture_granted_at", 0L)

    /**
     * Rebuilds the MediaProjection consent data intent from the stored copy.
     * Returns null when no consent was saved yet.
     */
    fun captureIntent(ctx: Context): Intent? {
        val p = prefs(ctx)
        val code = p.getInt("capture_result_code", 0)
        if (code == 0) return null
        val b64 = p.getString("capture_intent_bytes", null)
        if (b64 != null) {
            try {
                val bytes = android.util.Base64.decode(b64, android.util.Base64.NO_WRAP)
                val parcel = android.os.Parcel.obtain()
                parcel.unmarshall(bytes, 0, bytes.size)
                parcel.setDataPosition(0)
                val intent = parcel.readParcelable<Intent>(Intent::class.java.classLoader)
                parcel.recycle()
                if (intent != null) return intent
            } catch (_: Exception) {
            }
        }
        val uri = p.getString("capture_intent_parcel", null) ?: return null
        return try {
            Intent.parseUri(uri, 0)
        } catch (_: Exception) {
            null
        }
    }

    fun clearScreenCaptureConsent(ctx: Context) {
        prefs(ctx).edit()
            .remove("capture_result_code")
            .remove("capture_granted_at")
            .remove("capture_intent_bytes")
            .remove("capture_intent_parcel")
            .apply()
    }
}