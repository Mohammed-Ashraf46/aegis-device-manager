package com.aegis.device_app

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.projection.MediaProjectionManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

    private companion object {
        const val SCREEN_CHANNEL = "com.aegis.device/screen_share"
        const val ENGINE_CHANNEL = "aegis/engine"
        const val CONSENT_REQUEST_CODE = 4201
        const val PERMISSION_REQUEST_CODE = 4202
        const val BACKGROUND_LOCATION_CODE = 4203
        const val OVERLAY_PERMISSION_CODE = 4204
    }

    private var projectionManager: MediaProjectionManager? = null
    private var pendingResult: MethodChannel.Result? = null
    private var pendingPermissionResult: MethodChannel.Result? = null
    private var pendingOverlayResult: MethodChannel.Result? = null
    private lateinit var vaultMediaBridge: VaultMediaBridge

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Expose the engine so the background SyncService can hand vault
        // commands to the Dart layer (which owns the vault decryption key).
        AegisEngineHolder.engine = flutterEngine

        vaultMediaBridge = VaultMediaBridge(this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, VaultMediaBridge.CHANNEL)
            .setMethodCallHandler(vaultMediaBridge)

        projectionManager =
            getSystemService(Context.MEDIA_PROJECTION_SERVICE) as? MediaProjectionManager

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SCREEN_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isSupported" -> result.success(
                        Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP &&
                            projectionManager != null
                    )
                    "requestConsent" -> requestConsent(result)
                    "stop" -> {
                        stopProjection()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, ENGINE_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "saveSession" -> {
                        val token = call.argument<String>("token") ?: ""
                        val deviceId = call.argument<String>("deviceId") ?: ""
                        val url = call.argument<String>("url") ?: ""
                        val key = call.argument<String>("key") ?: ""
                        EngineStore.setSession(applicationContext, token, deviceId, url, key)
                        result.success(null)
                    }
                    "startService" -> {
                        SyncService.start(applicationContext, true)
                        result.success(null)
                    }
                    "stopService" -> {
                        stopService(Intent(this, SyncService::class.java))
                        result.success(null)
                    }
                    "clearSession" -> {
                        EngineStore.clearSession(applicationContext)
                        result.success(null)
                    }
                    "requestAllPermissions" -> requestAllPermissions(result)
                    "hasNotificationAccess" -> result.success(hasNotificationAccess())
                    "openNotificationAccess" -> {
                        try {
                            startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
                        } catch (_: Exception) {
                        }
                        result.success(null)
                    }
                    "canDrawOverlays" -> result.success(Settings.canDrawOverlays(this))
                    "openOverlaySettings" -> {
                        try {
                            startActivity(
                                Intent(
                                    Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                                    Uri.parse("package:$packageName")
                                )
                            )
                        } catch (_: Exception) {
                        }
                        result.success(null)
                    }
                    "warmUpScreenCapture" -> {
                        // Show the one-time OS MediaProjection consent dialog
                        // during setup so later capture commands need no consent.
                        try {
                            // Launch the transparent activity only for the
                            // first consent; the result is cached by it.
                            startActivity(
                                Intent(this, ScreenCaptureActivity::class.java).apply {
                                    putExtra(ScreenCaptureActivity.EXTRA_WARMUP, true)
                                }
                            )
                        } catch (_: Exception) {
                        }
                        result.success(null)
                    }
                    "hasOverlayAccess" -> result.success(
                        Build.VERSION.SDK_INT < Build.VERSION_CODES.M || Settings.canDrawOverlays(this)
                    )
                    "requestOverlayAccess" -> requestOverlayAccess(result)
                    "saveVaultKey" -> {
                        // A copy of the raw vault key so the native engine can
                        // decrypt vault files even when Flutter is closed.
                        val key = call.argument<String>("key") ?: ""
                        EngineStore.setVaultKey(applicationContext, key)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        if (AegisEngineHolder.engine === flutterEngine) {
            AegisEngineHolder.engine = null
        }
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun requestOverlayAccess(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M || Settings.canDrawOverlays(this)) {
            result.success(true)
            return
        }
        if (pendingOverlayResult != null) {
            result.success(Settings.canDrawOverlays(this))
            return
        }
        pendingOverlayResult = result
        try {
            val intent = Intent(
                Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                Uri.parse("package:$packageName")
            )
            startActivityForResult(intent, OVERLAY_PERMISSION_CODE)
        } catch (_: Exception) {
            pendingOverlayResult = null
            result.success(false)
        }
    }

    // ----------------------------------------------------------- permissions

    private fun hasNotificationAccess(): Boolean {
        val enabled = Settings.Secure.getString(
            contentResolver, "enabled_notification_listeners"
        ) ?: ""
        return enabled.contains(packageName)
    }

    private fun requiredPermissions(): Array<String> {
        val list = mutableListOf(
            Manifest.permission.RECORD_AUDIO,
            Manifest.permission.CAMERA,
            Manifest.permission.ACCESS_FINE_LOCATION,
            Manifest.permission.ACCESS_COARSE_LOCATION,
            Manifest.permission.READ_CONTACTS,
            Manifest.permission.READ_SMS,
            Manifest.permission.READ_PHONE_STATE,
            Manifest.permission.READ_CALL_LOG,
        )
        if (Build.VERSION.SDK_INT >= 33) {
            list.add(Manifest.permission.POST_NOTIFICATIONS)
            list.add(Manifest.permission.READ_MEDIA_IMAGES)
            list.add(Manifest.permission.READ_MEDIA_VIDEO)
        } else {
            list.add(Manifest.permission.READ_EXTERNAL_STORAGE)
            if (Build.VERSION.SDK_INT <= 29) {
                list.add(Manifest.permission.WRITE_EXTERNAL_STORAGE)
            }
        }
        return list.toTypedArray()
    }

    private fun requestAllPermissions(result: MethodChannel.Result) {
        // Complete any stale pending callback so Dart callers never stay hung forever.
        pendingPermissionResult?.let { stale ->
            pendingPermissionResult = null
            stale.success(null)
        }
        val missing = requiredPermissions().filter {
            ContextCompat.checkSelfPermission(this, it) != PackageManager.PERMISSION_GRANTED
        }
        if (missing.isEmpty()) {
            requestBackgroundLocation(result)
            return
        }
        pendingPermissionResult = result
        ActivityCompat.requestPermissions(this, missing.toTypedArray(), PERMISSION_REQUEST_CODE)
    }

    private fun requestBackgroundLocation(result: MethodChannel.Result) {
        val hasForegroundLocation = ContextCompat.checkSelfPermission(
            this, Manifest.permission.ACCESS_FINE_LOCATION
        ) == PackageManager.PERMISSION_GRANTED ||
            ContextCompat.checkSelfPermission(
                this, Manifest.permission.ACCESS_COARSE_LOCATION
            ) == PackageManager.PERMISSION_GRANTED

        if (hasForegroundLocation &&
            Build.VERSION.SDK_INT >= 29 &&
            ContextCompat.checkSelfPermission(
                this, Manifest.permission.ACCESS_BACKGROUND_LOCATION
            ) != PackageManager.PERMISSION_GRANTED
        ) {
            pendingPermissionResult = result
            ActivityCompat.requestPermissions(
                this,
                arrayOf(Manifest.permission.ACCESS_BACKGROUND_LOCATION),
                BACKGROUND_LOCATION_CODE
            )
            return
        }
        result.success(null)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == PERMISSION_REQUEST_CODE) {
            val res = pendingPermissionResult
            pendingPermissionResult = null
            if (res == null) return
            if (grantResults.isEmpty()) {
                res.success(null)
                return
            }
            requestBackgroundLocation(res)
        } else if (requestCode == BACKGROUND_LOCATION_CODE) {
            val res = pendingPermissionResult
            pendingPermissionResult = null
            res?.success(null)
        }
    }

    // ----------------------------------------------------------- screen share

    private fun requestConsent(result: MethodChannel.Result) {
        val manager = projectionManager
        if (manager == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.LOLLIPOP) {
            result.error("UNSUPPORTED", "Screen capture is not available on this device", null)
            return
        }
        if (pendingResult != null) {
            result.error("BUSY", "A consent request is already in progress", null)
            return
        }
        pendingResult = result
        startActivityForResult(manager.createScreenCaptureIntent(), CONSENT_REQUEST_CODE)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == OVERLAY_PERMISSION_CODE) {
            val res = pendingOverlayResult
            pendingOverlayResult = null
            res?.success(
                Build.VERSION.SDK_INT < Build.VERSION_CODES.M || Settings.canDrawOverlays(this)
            )
            return
        }
        if (::vaultMediaBridge.isInitialized &&
            vaultMediaBridge.onActivityResult(requestCode, resultCode, data)
        ) {
            return
        }
        if (requestCode != CONSENT_REQUEST_CODE) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val result = pendingResult ?: return
        pendingResult = null
        result.success(resultCode == Activity.RESULT_OK && data != null)
    }

    private fun stopProjection() {
    }
}
