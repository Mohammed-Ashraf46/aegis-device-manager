package com.aegis.device_app

import android.content.Context
import android.media.projection.MediaProjection

/**
 * Process-wide screen-capture session.
 *
 * On Android 14+ a single MediaProjection may create only ONE VirtualDisplay
 * (calling `createVirtualDisplay` again on the same instance throws
 * "Don't take multiple captures by invoking MediaProjection#createVirtualDisplay
 * multiple times on the same instance"), and the consent result Intent is
 * single-use too. To capture repeatedly without re-asking the user, the
 * VirtualDisplay is created once and kept alive: every `screenshot` /
 * `screen_share` command just grabs frames from the same ImageReader.
 *
 * The session ends when the system stops the projection (screen off/locked,
 * another app takes over the projection, …); the next command then starts a
 * fresh one from a new consent.
 */
object CaptureSession {

    private var bridge: ScreenCaptureBridge? = null

    @Synchronized
    fun isAlive(): Boolean = bridge?.isAlive() == true

    /**
     * Returns the live session, creating it from [projection] when needed.
     * When the session is alive the [projection] argument is ignored (a new
     * MediaProjection must NOT back a second VirtualDisplay).
     */
    @Synchronized
    fun ensure(context: Context, projection: MediaProjection?): ScreenCaptureBridge {
        val existing = bridge
        if (existing != null && existing.isAlive()) {
            if (projection != null) {
                // Session already running — this new instance must not back a
                // second VirtualDisplay; stop it to avoid a leak.
                try {
                    projection.stop()
                } catch (_: Exception) {
                }
            }
            return existing
        }

        // Stale session (its projection was stopped by the system): drop it.
        resetLocked()

        val fresh = projection
            ?: throw IllegalStateException("Screen capture session is not available")
        val b = ScreenCaptureBridge(context.applicationContext)
        b.onStopped = { onBridgeStopped(b) }
        try {
            b.begin(fresh, maxDimension = 1280)
        } catch (e: Exception) {
            try {
                b.release()
            } catch (_: Exception) {
            }
            throw e
        }
        bridge = b
        return b
    }

    @Synchronized
    private fun onBridgeStopped(which: ScreenCaptureBridge) {
        if (bridge === which) {
            bridge = null
        }
    }

    /** Releases the session (used when the projection was stopped or on teardown). */
    @Synchronized
    fun reset() {
        resetLocked()
    }

    private fun resetLocked() {
        val b = bridge ?: return
        bridge = null
        try {
            b.release()
        } catch (_: Exception) {
        }
    }
}