package com.aegis.admin_app

import android.media.MediaPlayer
import android.util.Base64
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private var player: MediaPlayer? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "aegis/player")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "play" -> {
                        val b64 = call.argument<String>("base64") ?: ""
                        val ext = call.argument<String>("ext") ?: "m4a"
                        try {
                            val bytes = Base64.decode(b64, Base64.DEFAULT)
                            val file = File(cacheDir, "play_${System.currentTimeMillis()}.$ext")
                            file.writeBytes(bytes)
                            player?.release()
                            player = MediaPlayer().apply {
                                setDataSource(file.absolutePath)
                                setOnCompletionListener {
                                    it.release()
                                    player = null
                                    file.delete()
                                }
                                prepare()
                                start()
                            }
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("PLAY_FAILED", e.message, null)
                        }
                    }
                    "stop" -> {
                        try {
                            player?.release()
                        } catch (_: Exception) {
                        }
                        player = null
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onDestroy() {
        try {
            player?.release()
        } catch (_: Exception) {
        }
        player = null
        super.onDestroy()
    }
}
