package com.doolive.doolive

import android.content.Intent
import android.media.projection.MediaProjectionConfig
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var startResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        flutterEngine.platformViewsController.registry
            .registerViewFactory("doolive/map3d", Map3DViewFactory(messenger))

        // Story video: "start" asks for screen-capture consent, "go" begins writing frames, "stop" saves it.
        MethodChannel(messenger, "doolive/recorder").setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    startResult = result
                    val mpm = getSystemService(MediaProjectionManager::class.java)
                    // Android 14's "single app" picker can't pick the calling app itself (choosing it from the
                    // app list starts a second instance), so ask for the whole screen; the story is full screen anyway.
                    val consent = if (Build.VERSION.SDK_INT >= 34) {
                        mpm.createScreenCaptureIntent(MediaProjectionConfig.createConfigForDefaultDisplay())
                    } else {
                        mpm.createScreenCaptureIntent()
                    }
                    startActivityForResult(consent, RECORD_REQUEST)
                }
                "go" -> {
                    RecordService.go()
                    result.success(null)
                }
                "stop" -> {
                    val keep = call.argument<Boolean>("keep") ?: true
                    Thread {
                        val where = runCatching { RecordService.stop(applicationContext, keep) }
                            .onFailure { Log.e("Doolive", "saving video failed", it) }
                            .getOrNull()
                        runOnUiThread { result.success(where) }
                    }.start()
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != RECORD_REQUEST) return
        val result = startResult ?: return
        startResult = null
        if (resultCode != RESULT_OK || data == null) return result.success(false)
        RecordService.onStarted = { ok -> result.success(ok) }
        val v = window.decorView
        val intent = RecordService.intent(this, resultCode, data, v.width, v.height, resources.displayMetrics.densityDpi)
        if (Build.VERSION.SDK_INT >= 26) startForegroundService(intent) else startService(intent)
    }

    companion object {
        private const val RECORD_REQUEST = 7301
    }
}
