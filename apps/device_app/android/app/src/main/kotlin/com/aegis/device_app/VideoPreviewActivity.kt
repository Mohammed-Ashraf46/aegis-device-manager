package com.aegis.device_app

import android.app.Activity
import android.graphics.Color
import android.graphics.Typeface
import android.net.Uri
import android.os.Bundle
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.ImageButton
import android.widget.LinearLayout
import android.widget.MediaController
import android.widget.ProgressBar
import android.widget.TextView
import android.widget.Toast
import android.widget.VideoView
import java.io.File

/**
 * Fullscreen dark video player for decrypted temporary vault previews.
 * Deletes the temporary stream file immediately when closed.
 */
class VideoPreviewActivity : Activity() {

    companion object {
        const val EXTRA_VIDEO_PATH = "videoPath"
        const val EXTRA_TITLE = "title"
    }

    private lateinit var videoView: VideoView
    private var videoPath: String? = null
    private var savedPositionMs: Int = 0

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)

        videoPath = intent.getStringExtra(EXTRA_VIDEO_PATH)
        val title = intent.getStringExtra(EXTRA_TITLE) ?: "معاينة الفيديو"
        if (videoPath.isNullOrBlank() || !File(videoPath!!).exists()) {
            Toast.makeText(this, "تعذّر فتح الفيديو", Toast.LENGTH_SHORT).show()
            finish()
            return
        }

        val root = FrameLayout(this).apply {
            setBackgroundColor(Color.BLACK)
        }

        videoView = VideoView(this).apply {
            layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
                Gravity.CENTER,
            )
        }

        val spinner = ProgressBar(this).apply {
            layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.CENTER,
            )
        }

        val topBar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setBackgroundColor(Color.argb(170, 8, 12, 22))
            val padH = dp(12)
            val padV = dp(10)
            setPadding(padH, padV + statusBarHeight(), padH, padV)
            layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.TOP,
            )
        }

        val backBtn = ImageButton(this).apply {
            setImageResource(android.R.drawable.ic_menu_close_clear_cancel)
            setColorFilter(Color.WHITE)
            setBackgroundColor(Color.TRANSPARENT)
            contentDescription = "إغلاق"
            setPadding(dp(8), dp(8), dp(8), dp(8))
            setOnClickListener { finish() }
        }

        val titleView = TextView(this).apply {
            text = title
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
            typeface = Typeface.DEFAULT_BOLD
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
            setPadding(dp(8), 0, dp(8), 0)
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
        }

        topBar.addView(backBtn)
        topBar.addView(titleView)

        root.addView(videoView)
        root.addView(spinner)
        root.addView(topBar)
        setContentView(root)

        val controller = MediaController(this).apply {
            setAnchorView(videoView)
        }
        videoView.setMediaController(controller)
        videoView.setVideoURI(Uri.fromFile(File(videoPath!!)))
        videoView.setOnPreparedListener { mp ->
            spinner.visibility = View.GONE
            mp.isLooping = false
            if (savedPositionMs > 0) {
                videoView.seekTo(savedPositionMs)
            }
            videoView.start()
        }
        videoView.setOnErrorListener { _, _, _ ->
            spinner.visibility = View.GONE
            Toast.makeText(this, "صيغة الفيديو غير مدعومة على هذا الجهاز", Toast.LENGTH_SHORT).show()
            finish()
            true
        }
    }

    override fun onPause() {
        super.onPause()
        if (::videoView.isInitialized) {
            savedPositionMs = videoView.currentPosition
            if (videoView.isPlaying) {
                videoView.pause()
            }
        }
    }

    override fun onDestroy() {
        if (::videoView.isInitialized) {
            runCatching { videoView.stopPlayback() }
        }
        val path = videoPath
        if (isFinishing && !path.isNullOrBlank()) {
            runCatching {
                val target = File(path).canonicalFile
                val cacheRoot = cacheDir.canonicalFile
                if (target.path.startsWith(cacheRoot.path + File.separator)) {
                    target.delete()
                }
            }
        }
        super.onDestroy()
    }

    private fun dp(value: Int): Int =
        TypedValue.applyDimension(
            TypedValue.COMPLEX_UNIT_DIP,
            value.toFloat(),
            resources.displayMetrics,
        ).toInt()

    private fun statusBarHeight(): Int {
        val resId = resources.getIdentifier("status_bar_height", "dimen", "android")
        return if (resId > 0) resources.getDimensionPixelSize(resId) else dp(24)
    }
}
