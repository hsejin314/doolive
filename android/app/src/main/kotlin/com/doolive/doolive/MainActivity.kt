package com.doolive.doolive

import android.media.ExifInterface
import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val story = StoryRecorder(this)

    // A story being rendered is drawn off the screen and has to go on when the app leaves it. Told that the app
    // is out of sight, Dart would stop making frames; StoryRecorder tells it when the rendering is over.
    override fun shouldDispatchAppLifecycleState() = !story.rendering

    override fun onDestroy() {
        story.stop(false) {}
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        // Story video: "start" (the story's length in ms) moves the story off the screen and puts up the progress
        // screen, "go" begins writing frames, "stop" saves the video or throws it away.
        story.engine = flutterEngine
        MethodChannel(messenger, "doolive/recorder").setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> result.success(story.start((call.arguments as Number).toLong()))
                "go" -> {
                    story.go()
                    result.success(null)
                }
                "stop" -> story.stop(call.argument<Boolean>("keep") ?: true) { result.success(it) }
                else -> result.notImplemented()
            }
        }

        // "exif": where and when the photo at the given path was taken. Leaves out what the photo doesn't say.
        MethodChannel(messenger, "doolive/photos").setMethodCallHandler { call, result ->
            if (call.method != "exif") return@setMethodCallHandler result.notImplemented()
            val out = HashMap<String, Any>()
            runCatching {
                val exif = ExifInterface(call.arguments as String)
                val at = FloatArray(2)
                if (exif.getLatLong(at)) {
                    out["lat"] = at[0].toDouble()
                    out["lng"] = at[1].toDouble()
                }
                (exif.getAttribute(ExifInterface.TAG_DATETIME_ORIGINAL) ?: exif.getAttribute(ExifInterface.TAG_DATETIME))
                    ?.let { out["time"] = it }
            }.onFailure { Log.w("Doolive", "no EXIF in ${call.arguments}", it) }
            result.success(out)
        }
    }
}
