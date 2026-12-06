package com.doolive.doolive

import android.content.pm.PackageManager
import android.media.ExifInterface
import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

private const val GEO_KEY = "com.google.android.geo.API_KEY"

class MainActivity : FlutterActivity() {
    private val story = StoryRecorder(this)

    // A story being rendered is drawn off the screen and has to go on when the app leaves it. Told that the app
    // is out of sight, Dart would stop making frames; StoryRecorder tells it when the rendering is over.
    override fun shouldDispatchAppLifecycleState() = !story.rendering

    override fun onDestroy() {
        story.stop(false) {}
        super.onDestroy()
    }

    // The Google Maps key the user typed into the app (an APK that is handed out has none built in). The Maps SDK
    // has no call that takes a key: it reads the manifest's meta-data when the first map is made. So the typed key
    // is written over that entry, in the copy Android keeps in memory for this process. This leans on Android
    // handing the SDK that same copy, which it does from Android 11 on (seen working on 15); on older versions
    // only a built-in key works. A map that is already up keeps its key until the app is restarted.
    // True if the maps have a key, typed or built in.
    private val prefs get() = getSharedPreferences("doolive", MODE_PRIVATE)
    private fun mapsMeta() = packageManager.getApplicationInfo(packageName, PackageManager.GET_META_DATA).metaData
    private val builtInMapsKey by lazy { mapsMeta().getString(GEO_KEY).orEmpty() }

    private fun applyMapsKey(): Boolean {
        val builtIn = builtInMapsKey // read before it is written over
        val key = prefs.getString("mapsKey", "")!!.ifEmpty { builtIn }
        mapsMeta().putString(GEO_KEY, key)
        return key.isNotEmpty()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        // Google Maps key: "has" says whether the maps have one, "set" keeps the typed one ("" forgets it).
        applyMapsKey()
        MethodChannel(messenger, "doolive/mapskey").setMethodCallHandler { call, result ->
            when (call.method) {
                "has" -> result.success(applyMapsKey())
                "set" -> {
                    prefs.edit().putString("mapsKey", (call.arguments as String).trim()).apply()
                    result.success(applyMapsKey())
                }
                else -> result.notImplemented()
            }
        }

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
