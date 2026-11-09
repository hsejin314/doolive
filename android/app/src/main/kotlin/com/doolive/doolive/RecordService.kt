package com.doolive.doolive

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.MediaRecorder
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.provider.MediaStore
import android.util.Log
import java.io.File

/**
 * Screen-records the 3D story into an MP4 (MediaProjection -> MediaRecorder) and saves it to Movies/Doolive.
 * The Map3DView draws on its own GL surface that Flutter can't capture, so recording the screen is the simple way.
 */
class RecordService : Service() {
    companion object {
        private const val CHANNEL = "doolive_video"
        private var projection: MediaProjection? = null
        private var mirror: VirtualDisplay? = null
        private var recorder: MediaRecorder? = null
        private var file: File? = null

        /** Set by MainActivity before starting the service; told whether recording began. */
        var onStarted: ((Boolean) -> Unit)? = null

        fun intent(context: Context, code: Int, data: Intent, w: Int, h: Int, dpi: Int): Intent =
            Intent(context, RecordService::class.java)
                .putExtra("code", code).putExtra("data", data)
                .putExtra("w", w).putExtra("h", h).putExtra("dpi", dpi)

        /** Starts writing frames; called once the story has restarted so the video opens cleanly. */
        @Synchronized
        fun go() {
            val r = recorder ?: return
            mirror?.surface = r.surface
            r.start()
        }

        /** Ends the recording. Returns where the video was saved, or null if nothing was kept. Blocking I/O. */
        @Synchronized
        fun stop(context: Context, keep: Boolean): String? {
            val r = recorder ?: return null
            val ok = runCatching { r.stop() }.isSuccess // throws if not a single frame was recorded
            val f = file
            release(context)
            if (f == null) return null
            if (!ok || !keep) {
                f.delete()
                return null
            }
            return save(context, f)
        }

        @Synchronized
        private fun release(context: Context) {
            recorder?.release()
            recorder = null // first, so projection's onStop below sees we're already done
            mirror?.release()
            mirror = null
            projection?.stop()
            projection = null
            file = null
            context.stopService(Intent(context, RecordService::class.java))
        }

        private fun save(context: Context, f: File): String {
            if (Build.VERSION.SDK_INT >= 29) {
                val values = ContentValues().apply {
                    put(MediaStore.Video.Media.DISPLAY_NAME, f.name)
                    put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
                    put(MediaStore.Video.Media.RELATIVE_PATH, "${Environment.DIRECTORY_MOVIES}/Doolive")
                }
                val uri = context.contentResolver.insert(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, values)!!
                context.contentResolver.openOutputStream(uri)!!.use { out -> f.inputStream().use { it.copyTo(out) } }
                f.delete()
                return "${Environment.DIRECTORY_MOVIES}/Doolive/${f.name}"
            }
            // ponytail: Android 9 and older need WRITE_EXTERNAL_STORAGE for the shared gallery; keep it in app storage.
            val dst = File(context.getExternalFilesDir(Environment.DIRECTORY_MOVIES), f.name)
            f.copyTo(dst, overwrite = true)
            f.delete()
            return dst.absolutePath
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent, flags: Int, startId: Int): Int {
        // Android 14+: must already be a mediaProjection foreground service when calling getMediaProjection().
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(CHANNEL, "3D 스토리 영상", NotificationManager.IMPORTANCE_LOW))
            Notification.Builder(this, CHANNEL)
        } else {
            @Suppress("DEPRECATION") Notification.Builder(this)
        }
        val note = builder.setSmallIcon(R.mipmap.ic_launcher).setContentTitle("3D 스토리 영상을 만드는 중").build()
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(1, note, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION)
        } else {
            startForeground(1, note)
        }

        val ok = runCatching { begin(intent) }.onFailure { Log.e("Doolive", "screen recording failed", it) }.isSuccess
        if (!ok) {
            file?.delete()
            release(this)
        }
        onStarted?.invoke(ok)
        onStarted = null
        return START_NOT_STICKY
    }

    private fun begin(intent: Intent) {
        val data = if (Build.VERSION.SDK_INT >= 33) {
            intent.getParcelableExtra("data", Intent::class.java)
        } else {
            @Suppress("DEPRECATION") intent.getParcelableExtra("data")
        }
        val p = getSystemService(MediaProjectionManager::class.java)
            .getMediaProjection(intent.getIntExtra("code", 0), data!!)!!
        projection = p
        p.registerCallback(object : MediaProjection.Callback() {
            // The user stopped it from the status bar: drop the partial video.
            override fun onStop() {
                if (recorder != null) Thread { stop(applicationContext, keep = false) }.start()
            }
        }, Handler(Looper.getMainLooper()))

        // Encoders reliably handle up to 1080p; keep the screen's aspect ratio.
        val w0 = intent.getIntExtra("w", 1920)
        val h0 = intent.getIntExtra("h", 1080)
        val s = minOf(1.0, 1920.0 / maxOf(w0, h0))
        val w = (w0 * s).toInt() / 2 * 2
        val h = (h0 * s).toInt() / 2 * 2

        val f = File(cacheDir, "doolive_${System.currentTimeMillis()}.mp4")
        file = f
        val r = if (Build.VERSION.SDK_INT >= 31) MediaRecorder(this) else @Suppress("DEPRECATION") MediaRecorder()
        recorder = r
        r.setVideoSource(MediaRecorder.VideoSource.SURFACE)
        r.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
        r.setVideoEncoder(MediaRecorder.VideoEncoder.H264)
        r.setVideoSize(w, h)
        r.setVideoFrameRate(30)
        r.setVideoEncodingBitRate(12_000_000)
        r.setOutputFile(f.absolutePath)
        r.prepare()
        // No surface yet: go() attaches the recorder once the screen shows the story's first frame.
        mirror = p.createVirtualDisplay(
            "doolive-story", w, h, intent.getIntExtra("dpi", 320),
            DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR, null, null, null)
    }
}
