package com.doolive.doolive

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Presentation
import android.app.Service
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.content.res.ColorStateList
import android.graphics.Color
import android.graphics.Typeface
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.MediaRecorder
import android.os.Build
import android.os.Environment
import android.os.IBinder
import android.os.PowerManager
import android.os.SystemClock
import android.provider.MediaStore
import android.util.Log
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED
import android.view.WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
import android.view.WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import androidx.lifecycle.Lifecycle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.engine.FlutterEngine
import java.io.File

/**
 * Renders the 3D story into an MP4 in Movies/Doolive, out of sight, while a progress screen covers the app.
 *
 * The story moves to a display that exists only in memory: a private VirtualDisplay whose picture goes straight to
 * the video encoder. A FlutterView in a window on that display takes over the engine, and the map's WebView follows
 * it, so the story is drawn there instead of on the screen. This is not screen capture: Android has nothing to ask
 * and nothing but the story can end up in the video. And it doesn't need the app on the screen: with RenderService
 * keeping the process alive and a wake lock keeping the processor up, the story goes on while the user is in
 * another app or the screen is off.
 *
 * Everything here runs on the main thread, except closing the file.
 */
class StoryRecorder(private val activity: FlutterActivity) {
    private var recorder: MediaRecorder? = null
    private var file: File? = null
    private var display: VirtualDisplay? = null
    private var stage: Presentation? = null // the story's window on that display
    private var story: FlutterView? = null
    private var cover: View? = null
    private var awake: PowerManager.WakeLock? = null
    private var began = 0L // uptime when frames started; 0 before that

    /** The engine whose pictures become the video. FlutterActivity keeps its own to itself, so MainActivity hands it over. */
    var engine: FlutterEngine? = null

    /** True while the story is drawn on the display in memory instead of the screen. */
    val rendering get() = stage != null

    private val hidden get() = !activity.lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)
    private val appView get() = activity.findViewById<FlutterView>(FlutterActivity.FLUTTER_VIEW_ID)

    /**
     * Gets the encoder ready, moves the story off the screen and puts up the progress screen. [ms]: about how long
     * the story runs. Asked for before the story's map is made, so the map is made on the display in memory: a
     * WebView moved there while it is running draws nothing for a second.
     */
    fun start(ms: Long): Boolean {
        if (recorder != null) return false
        val ok = runCatching {
            val engine = engine!!
            val view = appView
            // The story is watched lying down, and the phone may still be upright when this is asked.
            val (short, long) = listOf(view.width, view.height).sorted()
            // Encoders reliably handle up to 1080p; keep the picture's aspect ratio.
            val s = minOf(1.0, 1920.0 / long)
            val w = (long * s).toInt() / 2 * 2
            val h = (short * s).toInt() / 2 * 2

            val f = File(activity.cacheDir, "doolive_${System.currentTimeMillis()}.mp4")
            file = f
            val r = if (Build.VERSION.SDK_INT >= 31) MediaRecorder(activity) else @Suppress("DEPRECATION") MediaRecorder()
            recorder = r
            r.setVideoSource(MediaRecorder.VideoSource.SURFACE)
            r.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            r.setVideoEncoder(MediaRecorder.VideoEncoder.H264)
            r.setVideoSize(w, h)
            r.setVideoFrameRate(30)
            r.setVideoEncodingBitRate(12_000_000)
            r.setOutputFile(f.absolutePath)
            r.prepare()

            // Pixels and density shrink together, so the story is laid out just as it is on the screen.
            val dpi = (activity.resources.displayMetrics.densityDpi * s).toInt()
            val d = activity.getSystemService(DisplayManager::class.java).createVirtualDisplay(
                "doolive-story", w, h, dpi, r.surface, 0) // no flags: private, shows our own windows only, never sleeps
            display = d
            val p = Presentation(activity, d.display)
            p.window!!.addFlags(FLAG_NOT_FOCUSABLE or FLAG_NOT_TOUCHABLE or FLAG_HARDWARE_ACCELERATED)
            val v = FlutterView(p.context)
            p.setContentView(v)
            p.show()
            stage = p
            story = v
            view.detachFromFlutterEngine()
            v.attachToFlutterEngine(engine)
        }.onFailure { Log.e("Doolive", "can't render the story", it) }.isSuccess
        if (!ok) {
            backToScreen()
            done()
            return false
        }
        began = 0
        cover = progressScreen(ms).also {
            activity.addContentView(it, ViewGroup.LayoutParams(MATCH, MATCH))
        }
        // The screen may go off under the story, and a phone on battery then puts its processor to sleep.
        awake = activity.getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "doolive:story")
            .apply { acquire(ms + 120_000) } // lets go by itself, should the story never end
        // Started while the app is in front, so a plain start is allowed; it makes itself a foreground service.
        activity.startService(Intent(activity, RenderService::class.java))
        // For that service's notification and the one that says the video is done (Android 13+ asks the user).
        if (Build.VERSION.SDK_INT >= 33) activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 7301)
        return true
    }

    /** Starts writing frames; called once the story is back at its opening. */
    fun go() {
        if (began != 0L) return
        (recorder ?: return).start()
        began = SystemClock.uptimeMillis()
    }

    /** Ends the video and brings the story back to the screen. [then] gets where it was saved, or null if nothing was kept. */
    fun stop(keep: Boolean, then: (String?) -> Unit) {
        val r = recorder
        if (r == null || !rendering) return then(null) // nothing going on, or already being ended
        backToScreen()
        val f = file
        Thread {
            val ok = runCatching { r.stop() }.isSuccess // throws if not a single frame was written
            val where = if (ok && keep && f != null) {
                runCatching { save(f) }.onFailure { Log.e("Doolive", "saving video failed", it) }.getOrNull()
            } else {
                null
            }
            activity.runOnUiThread {
                done()
                if (where != null && hidden) {
                    activity.getSystemService(NotificationManager::class.java)
                        .notify(2, RenderService.note(activity, "영상을 저장했어요").setContentText(where).setAutoCancel(true).build())
                }
                then(where)
            }
        }.start()
    }

    /** Hands the engine back to the activity's own view and takes the display in memory down. */
    private fun backToScreen() {
        val was = rendering
        story?.detachFromFlutterEngine()
        story = null
        stage?.dismiss()
        stage = null
        display?.release()
        display = null
        if (!was) return
        val engine = engine ?: return
        appView?.attachToFlutterEngine(engine)
        // Dart wasn't told the app went out of sight (MainActivity.shouldDispatchAppLifecycleState). Now it has to know.
        if (hidden) engine.lifecycleChannel.appIsPaused()
    }

    private fun done() {
        recorder?.release()
        recorder = null
        file?.delete()
        file = null
        cover?.let { (it.parent as? ViewGroup)?.removeView(it) }
        cover = null
        awake?.let { if (it.isHeld) it.release() }
        awake = null
        activity.stopService(Intent(activity, RenderService::class.java))
    }

    /** Covers the app while the story is rendered. The percentage is time passed against the story's expected length. */
    private fun progressScreen(ms: Long): View {
        val dp = activity.resources.displayMetrics.density
        val label = TextView(activity).apply {
            setTextColor(Color.WHITE)
            textSize = 20f
            typeface = Typeface.DEFAULT_BOLD
        }
        val bar = ProgressBar(activity, null, android.R.attr.progressBarStyleHorizontal).apply {
            progressTintList = ColorStateList.valueOf(0xFF00A86B.toInt()) // Doolive green
        }
        val hint = TextView(activity).apply {
            setTextColor(0xB3FFFFFF.toInt())
            textSize = 13f
            text = "영상 길이만큼 걸려요. 그동안 다른 앱을 써도 돼요. 뒤로 가면 취소돼요."
        }
        val screen = LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setBackgroundColor(0xFF12181C.toInt())
            isClickable = true // touches end here instead of reaching the app underneath
            keepScreenOn = true // rendering outlasts the screen timeout, and the user is watching this
            addView(label, LinearLayout.LayoutParams(WRAP, WRAP))
            addView(bar, LinearLayout.LayoutParams((280 * dp).toInt(), WRAP).apply {
                topMargin = (18 * dp).toInt()
                bottomMargin = (14 * dp).toInt()
            })
            addView(hint, LinearLayout.LayoutParams(WRAP, WRAP))
        }
        screen.post(object : Runnable {
            override fun run() {
                if (cover !== screen) return // taken down
                // Never 100: the last moments go to writing the file.
                val percent = if (began == 0L) 0 else minOf(99, (SystemClock.uptimeMillis() - began) * 100 / maxOf(1, ms)).toInt()
                label.text = if (began == 0L) "지도를 준비하는 중…" else "영상을 만드는 중… $percent%"
                bar.progress = percent
                screen.postDelayed(this, 250)
            }
        })
        return screen
    }

    private fun save(f: File): String {
        if (Build.VERSION.SDK_INT >= 29) {
            val values = ContentValues().apply {
                put(MediaStore.Video.Media.DISPLAY_NAME, f.name)
                put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
                put(MediaStore.Video.Media.RELATIVE_PATH, "${Environment.DIRECTORY_MOVIES}/Doolive")
            }
            val uri = activity.contentResolver.insert(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, values)!!
            activity.contentResolver.openOutputStream(uri)!!.use { out -> f.inputStream().use { it.copyTo(out) } }
            return "${Environment.DIRECTORY_MOVIES}/Doolive/${f.name}"
        }
        // ponytail: Android 9 and older need WRITE_EXTERNAL_STORAGE for the shared gallery; keep it in app storage.
        val dst = File(activity.getExternalFilesDir(Environment.DIRECTORY_MOVIES), f.name)
        f.copyTo(dst, overwrite = true)
        return dst.absolutePath
    }

    private companion object {
        const val MATCH = ViewGroup.LayoutParams.MATCH_PARENT
        const val WRAP = ViewGroup.LayoutParams.WRAP_CONTENT
    }
}

/** Keeps the app running in the background while a story is rendered, with a notification that says so. */
class RenderService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val n = note(this, "스토리 영상을 만드는 중이에요").setOngoing(true).build()
        // ponytail: "dataSync" is the nearest type every Android has; Android 15 added "mediaProcessing" for just this.
        if (Build.VERSION.SDK_INT >= 29) startForeground(1, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC) else startForeground(1, n)
        return START_NOT_STICKY
    }

    companion object {
        /** A notification that opens the app when tapped. */
        fun note(context: Context, title: String): Notification.Builder {
            val builder = if (Build.VERSION.SDK_INT >= 26) {
                context.getSystemService(NotificationManager::class.java).createNotificationChannel(
                    NotificationChannel("doolive_video", "스토리 영상", NotificationManager.IMPORTANCE_LOW))
                Notification.Builder(context, "doolive_video")
            } else {
                @Suppress("DEPRECATION") Notification.Builder(context)
            }
            val open = PendingIntent.getActivity(
                context, 0, context.packageManager.getLaunchIntentForPackage(context.packageName), PendingIntent.FLAG_IMMUTABLE)
            return builder.setSmallIcon(R.drawable.ic_launcher_foreground).setContentTitle(title).setContentIntent(open)
        }
    }
}
