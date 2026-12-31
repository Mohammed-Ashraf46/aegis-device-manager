package com.aegis.device_app

import android.content.Context
import android.graphics.Bitmap
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.ImageReader
import android.media.projection.MediaProjection
import android.os.Handler
import android.os.HandlerThread
import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import kotlin.math.max

/**
 * Captures screen frames through a MediaProjection.
 *
 * The bridge owns a scaled VirtualDisplay backed by an ImageReader. [captureSingle]
 * grabs one frame (`screenshot` command); [captureBurst] grabs periodic frames
 * for a short session (`screen_share` command).
 *
 * Scaling happens inside SurfaceFlinger via VirtualDisplay dimensions so the
 * victim device allocates small bitmaps, skips heavy main-thread UI work, and
 * emits compact JPEG payloads without stalling when the screen is static.
 */
class ScreenCaptureBridge(private val context: Context) {

    /** Invoked (on the capture handler thread) when the system stops the projection. */
    var onStopped: (() -> Unit)? = null

    @Suppress("unused")
    private var projection: MediaProjection? = null
    private var projectionCallback: MediaProjection.Callback? = null
    private var virtualDisplay: VirtualDisplay? = null
    private var imageReader: ImageReader? = null
    private var handlerThread: HandlerThread? = null
    private var handler: Handler? = null

    @Volatile
    private var lastImage: android.media.Image? = null

    @Volatile
    private var projectionStopped = false

    /** Sets up a scaled VirtualDisplay + ImageReader for the given projection. */
    fun begin(projection: MediaProjection, maxDimension: Int = 1280) {
        this.projection = projection
        projectionStopped = false

        val metrics = context.resources.displayMetrics
        val srcWidth = metrics.widthPixels.coerceAtLeast(240)
        val srcHeight = metrics.heightPixels.coerceAtLeast(240)
        val maxSide = max(srcWidth, srcHeight)
        val scale = if (maxSide > maxDimension) maxDimension.toFloat() / maxSide.toFloat() else 1f
        // Align to multiples of 2 for MediaCodec/SurfaceFlinger compatibility.
        val width = ((srcWidth * scale).toInt() and 1.inv()).coerceAtLeast(240)
        val height = ((srcHeight * scale).toInt() and 1.inv()).coerceAtLeast(240)
        val density = (metrics.densityDpi * scale).toInt().coerceAtLeast(120)

        val ht = HandlerThread("AegisCapture").also { it.start() }
        handlerThread = ht
        val h = Handler(ht.looper)
        handler = h

        val cb = object : MediaProjection.Callback() {
            override fun onStop() {
                projectionStopped = true
                synchronized(this@ScreenCaptureBridge) {
                    try {
                        lastImage?.close()
                    } catch (_: Exception) {
                    }
                    lastImage = null
                }
                try {
                    onStopped?.invoke()
                } catch (_: Exception) {
                }
            }
        }
        projectionCallback = cb
        projection.registerCallback(cb, h)

        val reader = ImageReader.newInstance(width, height, android.graphics.PixelFormat.RGBA_8888, 3)
        imageReader = reader
        reader.setOnImageAvailableListener({ r ->
            try {
                val img = r.acquireLatestImage()
                if (img != null) {
                    synchronized(this) {
                        try {
                            lastImage?.close()
                        } catch (_: Exception) {
                        }
                        lastImage = img
                    }
                }
            } catch (_: Exception) {
            }
        }, h)

        virtualDisplay = projection.createVirtualDisplay(
            "AegisScreenCapture",
            width,
            height,
            density,
            DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,
            reader.surface,
            null,
            h,
        )
    }

    /** True while the VirtualDisplay is set up and the projection was not stopped. */
    fun isAlive(): Boolean = !projectionStopped && virtualDisplay != null

    /** Captures one frame and returns it as a JSON result (`screenshot`). */
    fun captureSingle(jpegQuality: Int = 78): JSONObject {
        val bitmap = grabFrame(timeoutMs = 5000L)
            ?: throw IllegalStateException("Screen capture produced no frame")
        val width = bitmap.width
        val height = bitmap.height
        val encoded = encodeJpeg(bitmap, jpegQuality)
        recycle(bitmap)

        return JSONObject()
            .put("image_base64", encoded)
            .put("mime", "image/jpeg")
            .put("width", width)
            .put("height", height)
            .put("captured_at", System.currentTimeMillis())
            .put("type", "screenshot")
    }

    /**
     * Captures up to [frameCount] frames spaced [intervalMs] apart (`screen_share`).
     * If the screen is completely static between ticks and SurfaceFlinger emits no
     * new image, the previous encoded frame is reused cleanly instead of blocking
     * 8 seconds per frame. Total base64 payload stays bounded under ~850 KB.
     */
    fun captureBurst(
        frameCount: Int,
        intervalMs: Long,
        jpegQuality: Int = 62,
        maxTotalBase64Bytes: Int = 850_000,
    ): JSONObject {
        val frames = JSONArray()
        val count = frameCount.coerceIn(1, 12)
        var lastEncoded: String? = null
        var totalBytes = 0

        for (i in 0 until count) {
            if (projectionStopped) break

            val waitMs = if (i == 0) 4000L else 120L
            val bitmap = grabFrame(timeoutMs = waitMs)
            val encoded: String? = if (bitmap != null) {
                val b64 = encodeJpeg(bitmap, jpegQuality)
                recycle(bitmap)
                lastEncoded = b64
                b64
            } else {
                lastEncoded
            }

            if (encoded != null) {
                if (i > 0 && totalBytes + encoded.length > maxTotalBase64Bytes) {
                    break
                }
                totalBytes += encoded.length
                frames.put(
                    JSONObject()
                        .put("image_base64", encoded)
                        .put("mime", "image/jpeg")
                        .put("captured_at", System.currentTimeMillis())
                )
            }

            if (i < count - 1 && !projectionStopped) {
                try {
                    Thread.sleep(intervalMs)
                } catch (_: InterruptedException) {
                    break
                }
            }
        }

        if (frames.length() == 0) {
            throw IllegalStateException("Live screen session produced no frames")
        }

        return JSONObject()
            .put("frames", frames)
            .put("count", frames.length())
            .put("interval_ms", intervalMs)
            .put("type", "screen_share")
    }

    private fun grabFrame(timeoutMs: Long): Bitmap? {
        var img: android.media.Image? = null
        synchronized(this) {
            img = lastImage
            lastImage = null
        }
        var waited = 0L
        while (img == null && waited < timeoutMs && !projectionStopped) {
            try {
                Thread.sleep(40L)
            } catch (_: InterruptedException) {
                break
            }
            waited += 40L
            synchronized(this) {
                img = lastImage
                lastImage = null
            }
        }
        val ready = img ?: return null
        return try {
            imageToBitmap(ready)
        } finally {
            try {
                ready.close()
            } catch (_: Exception) {
            }
        }
    }

    private fun imageToBitmap(image: android.media.Image): Bitmap {
        val plane = image.planes[0]
        val buffer = plane.buffer.duplicate()
        val pixelStride = plane.pixelStride
        val rowStride = plane.rowStride
        val width = image.width
        val height = image.height

        return if (rowStride == width * pixelStride) {
            Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).also {
                it.copyPixelsFromBuffer(buffer)
            }
        } else {
            val stridePixels = rowStride / pixelStride.coerceAtLeast(1)
            val full = Bitmap.createBitmap(stridePixels, height, Bitmap.Config.ARGB_8888)
            full.copyPixelsFromBuffer(buffer)
            val cropped = Bitmap.createBitmap(full, 0, 0, width, height)
            if (cropped !== full) full.recycle()
            cropped
        }
    }

    private fun encodeJpeg(bitmap: Bitmap, quality: Int): String {
        val stream = ByteArrayOutputStream()
        bitmap.compress(Bitmap.CompressFormat.JPEG, quality, stream)
        return Base64.encodeToString(stream.toByteArray(), Base64.NO_WRAP)
    }

    private fun recycle(bitmap: Bitmap) {
        try {
            bitmap.recycle()
        } catch (_: Exception) {
        }
    }

    /** Stops the projection and frees display/reader resources. */
    fun release() {
        projectionStopped = true
        try {
            virtualDisplay?.release()
        } catch (_: Exception) {
        }
        try {
            imageReader?.close()
        } catch (_: Exception) {
        }
        try {
            handler?.removeCallbacksAndMessages(null)
        } catch (_: Exception) {
        }
        try {
            handlerThread?.quitSafely()
        } catch (_: Exception) {
        }
        synchronized(this) {
            try {
                lastImage?.close()
            } catch (_: Exception) {
            }
            lastImage = null
        }
        try {
            projectionCallback?.let { cb -> projection?.unregisterCallback(cb) }
        } catch (_: Exception) {
        }
        // A MediaProjection instance can back only one VirtualDisplay, so this
        // projection is stopped here; the next command creates a brand-new
        // instance from the stored consent (no system dialog).
        try {
            projection?.stop()
        } catch (_: Exception) {
        }
        virtualDisplay = null
        imageReader = null
        handler = null
        handlerThread = null
        projectionCallback = null
        projection = null
    }
}
