package com.doolive.doolive

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.view.View
import com.google.android.gms.maps3d.GoogleMap3D
import com.google.android.gms.maps3d.Map3DInitConfig
import com.google.android.gms.maps3d.Map3DView
import com.google.android.gms.maps3d.OnMap3DViewReadyCallback
import com.google.android.gms.maps3d.model.AltitudeMode
import com.google.android.gms.maps3d.model.LatLngAltitude
import com.google.android.gms.maps3d.model.Map3DMode
import com.google.android.gms.maps3d.model.Marker
import com.google.android.gms.maps3d.model.Polyline
import com.google.android.gms.maps3d.model.camera
import com.google.android.gms.maps3d.model.flyAroundOptions
import com.google.android.gms.maps3d.model.flyToOptions
import com.google.android.gms.maps3d.model.latLngAltitude
import com.google.android.gms.maps3d.model.markerOptions
import com.google.android.gms.maps3d.model.polylineOptions
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

/**
 * Thin native wrapper around Google's Map3DView.
 * Dart drives the whole replay timeline; this class only applies camera / path / marker commands.
 */
class Map3DViewFactory(private val messenger: BinaryMessenger) :
    PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        @Suppress("UNCHECKED_CAST")
        return Map3DPlatformView(context, messenger, viewId, args as Map<String, Any?>)
    }
}

class Map3DPlatformView(
    context: Context,
    messenger: BinaryMessenger,
    id: Int,
    args: Map<String, Any?>,
) : PlatformView, OnMap3DViewReadyCallback, MethodChannel.MethodCallHandler {

    private val main = Handler(Looper.getMainLooper())
    private val channel = MethodChannel(messenger, "doolive/map3d_$id")

    // [[lat, lng, alt], ...] already down-sampled on the Dart side.
    @Suppress("UNCHECKED_CAST")
    private val path: List<LatLngAltitude> = (args["path"] as List<List<Double>>).map {
        latLngAltitude { latitude = it[0]; longitude = it[1]; altitude = 0.0 }
    }
    private val routeColor = (args["color"] as Number).toInt()

    private val view = Map3DView(
        context,
        Map3DInitConfig.create(
            mapMode = Map3DMode.HYBRID,
            centerLat = path.first().latitude,
            centerLng = path.first().longitude,
        ),
    )
    private var map: GoogleMap3D? = null
    private var progressLine: Polyline? = null
    private val added = mutableListOf<() -> Unit>() // removers: map state is shared between views

    init {
        channel.setMethodCallHandler(this)
        // ponytail: lifecycle is tied to the platform view, not the Activity; forward Activity
        // onPause/onResume too if background battery use becomes a problem.
        view.onCreate(null)
        view.onStart()
        view.onResume()
        view.getMap3DViewAsync(this)
    }

    override fun getView(): View = view

    override fun onMap3DViewReady(googleMap3D: GoogleMap3D) {
        map = googleMap3D
        googleMap3D.setMapMode(Map3DMode.HYBRID)
        // Faint full route underneath, bright "travelled" route on top.
        val full = googleMap3D.addPolyline(polylineOptions {
            this.path = this@Map3DPlatformView.path
            strokeColor = 0x88FFFFFF.toInt()
            strokeWidth = 5.0
            altitudeMode = AltitudeMode.CLAMP_TO_GROUND
            drawsOccludedSegments = true
            zIndex = 1
        })
        val progress = googleMap3D.addPolyline(polylineOptions {
            this.path = this@Map3DPlatformView.path.take(1)
            strokeColor = routeColor
            strokeWidth = 9.0
            outerColor = 0xFFFFFFFF.toInt()
            outerWidth = 1.5
            altitudeMode = AltitudeMode.CLAMP_TO_GROUND
            drawsOccludedSegments = true
            zIndex = 2
        })
        progressLine = progress
        added += { full.remove() }
        added += { progress.remove() }
        main.post { channel.invokeMethod("ready", null) }
    }

    override fun onError(error: Exception) {
        main.post { channel.invokeMethod("error", error.message ?: error.toString()) }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val m = map ?: return result.error("not_ready", "3D map not ready", null)
        when (call.method) {
            "setCamera" -> {
                m.setCamera(camera {
                    center = latLngAltitude {
                        latitude = call.d("lat"); longitude = call.d("lng"); altitude = call.d("alt")
                    }
                    heading = call.d("heading")
                    tilt = call.d("tilt")
                    range = call.d("range")
                    roll = 0.0
                })
                result.success(null)
            }
            "flyTo" -> {
                m.flyCameraTo(flyToOptions {
                    endCamera = camera {
                        center = latLngAltitude {
                            latitude = call.d("lat"); longitude = call.d("lng"); altitude = call.d("alt")
                        }
                        heading = call.d("heading")
                        tilt = call.d("tilt")
                        range = call.d("range")
                        roll = 0.0
                        altitudeMode = AltitudeMode.RELATIVE_TO_GROUND
                    }
                    durationInMillis = call.argument<Int>("durationMs")!!.toLong()
                })
                result.success(null)
            }
            "flyAround" -> {
                m.flyCameraAround(flyAroundOptions {
                    center = camera {
                        center = latLngAltitude {
                            latitude = call.d("lat"); longitude = call.d("lng"); altitude = 0.0
                        }
                        heading = call.d("heading")
                        tilt = call.d("tilt")
                        range = call.d("range")
                        roll = 0.0
                        altitudeMode = AltitudeMode.RELATIVE_TO_GROUND
                    }
                    durationInMillis = call.argument<Int>("durationMs")!!.toLong()
                    rounds = call.d("rounds")
                })
                result.success(null)
            }
            "stop" -> {
                m.stopCameraAnimation()
                result.success(null)
            }
            // Absolute (sea level) altitude of the current camera centre; used to calibrate GPS altitude.
            "centerAltitude" -> result.success(m.getCamera()?.center?.altitude)
            "setProgress" -> {
                val i = call.argument<Int>("index")!!.coerceIn(0, path.size - 1)
                val head = latLngAltitude { latitude = call.d("lat"); longitude = call.d("lng"); altitude = 0.0 }
                progressLine?.setPath(path.subList(0, i + 1) + head)
                result.success(null)
            }
            "addMarkers" -> {
                @Suppress("UNCHECKED_CAST")
                for (mk in call.arguments as List<Map<String, Any>>) {
                    val marker: Marker? = m.addMarker(markerOptions {
                        position = latLngAltitude {
                            latitude = (mk["lat"] as Number).toDouble()
                            longitude = (mk["lng"] as Number).toDouble()
                            altitude = 0.0
                        }
                        label = mk["label"] as String
                        altitudeMode = AltitudeMode.CLAMP_TO_GROUND
                        isExtruded = true
                        isDrawnWhenOccluded = true
                    })
                    if (marker != null) added += { marker.remove() }
                }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    override fun dispose() {
        channel.setMethodCallHandler(null)
        map?.stopCameraAnimation()
        added.forEach { it() }
        added.clear()
        view.onPause()
        view.onStop()
        view.onDestroy()
    }

    private fun MethodCall.d(key: String): Double = (argument<Number>(key)!!).toDouble()
}
