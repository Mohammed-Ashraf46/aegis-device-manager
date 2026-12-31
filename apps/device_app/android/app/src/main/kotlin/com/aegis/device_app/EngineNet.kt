package com.aegis.device_app

import android.content.Context
import org.json.JSONObject
import java.io.BufferedReader
import java.net.HttpURLConnection
import java.net.URL

/** Minimal Supabase RPC client (device token only — no user account). */
object EngineNet {
    fun rpc(ctx: Context, fn: String, body: JSONObject, timeoutMs: Int = 30000): String {
        val base = EngineStore.baseUrl(ctx).trimEnd('/')
        val key = EngineStore.anonKey(ctx)
        if (base.isEmpty() || key.isEmpty()) throw IllegalStateException("not configured")

        val conn = URL("$base/rest/v1/rpc/$fn").openConnection() as HttpURLConnection
        conn.requestMethod = "POST"
        conn.connectTimeout = 10000
        conn.readTimeout = timeoutMs
        conn.doOutput = true
        conn.setRequestProperty("apikey", key)
        conn.setRequestProperty("Authorization", "Bearer $key")
        conn.setRequestProperty("Content-Type", "application/json")
        conn.outputStream.use { it.write(body.toString().toByteArray(Charsets.UTF_8)) }

        val code = conn.responseCode
        val stream = if (code in 200..299) conn.inputStream else conn.errorStream
        val text = stream?.bufferedReader(Charsets.UTF_8)?.use { it.readText() } ?: ""
        conn.disconnect()

        if (code !in 200..299) {
            throw RuntimeException("HTTP $code: ${text.take(200)}")
        }
        return text
    }
}
