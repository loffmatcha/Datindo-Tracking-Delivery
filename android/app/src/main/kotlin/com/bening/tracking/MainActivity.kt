package com.bening.tracking

import android.Manifest
import android.annotation.SuppressLint
import android.content.pm.PackageManager
import android.location.Location
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.core.content.ContextCompat
import com.google.android.gms.location.LocationCallback
import com.google.android.gms.location.LocationRequest
import com.google.android.gms.location.LocationResult
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "com.bening.tracking/accurate_location"
    private val handler = Handler(Looper.getMainLooper())

    private var activeRequest: PendingLocationRequest? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getCurrentLocation" -> {
                        val targetAccuracy = (call.argument<Double>("targetAccuracyMeters") ?: 10.0).toFloat()
                        val maxWaitMillis = (call.argument<Number>("maxWaitMillis") ?: 8000L).toLong()
                        requestAccurateLocation(targetAccuracy, maxWaitMillis, result)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private class PendingLocationRequest(
        val result: MethodChannel.Result,
        val callback: LocationCallback,
        val timeout: Runnable,
        val targetAccuracyMeters: Float,
        var best: Location? = null,
        var finished: Boolean = false,
    )

    private fun hasLocationPermission(): Boolean {
        val fine = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.ACCESS_FINE_LOCATION,
        ) == PackageManager.PERMISSION_GRANTED
        val coarse = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.ACCESS_COARSE_LOCATION,
        ) == PackageManager.PERMISSION_GRANTED
        return fine || coarse
    }

    @SuppressLint("MissingPermission")
    private fun requestAccurateLocation(
        targetAccuracyMeters: Float,
        maxWaitMillis: Long,
        result: MethodChannel.Result,
    ) {
        if (!hasLocationPermission()) {
            result.error("permission_denied", "Location permission not granted", null)
            return
        }

        // Only one accuracy-gated one-shot may run at a time.
        activeRequest?.let { previous ->
            finishRequest(previous, null)
        }

        val client = LocationServices.getFusedLocationProviderClient(this)
        lateinit var pending: PendingLocationRequest

        val callback = object : LocationCallback() {
            override fun onLocationResult(locationResult: LocationResult) {
                if (pending.finished) return
                val location = locationResult.lastLocation ?: return

                // Reject simulated/mock locations entirely.
                if (isMockLocation(location)) return

                val currentBest = pending.best
                if (currentBest == null || location.accuracy < currentBest.accuracy) {
                    pending.best = location
                }

                if (location.hasAccuracy() && location.accuracy <= pending.targetAccuracyMeters) {
                    finishRequest(pending, location)
                }
            }
        }

        val timeout = Runnable {
            finishRequest(pending, pending.best)
        }

        pending = PendingLocationRequest(
            result = result,
            callback = callback,
            timeout = timeout,
            targetAccuracyMeters = targetAccuracyMeters,
        )
        activeRequest = pending

        val request = LocationRequest.Builder(Priority.PRIORITY_HIGH_ACCURACY, 1000L)
            .setMinUpdateIntervalMillis(500L)
            .setMinUpdateDistanceMeters(0f)
            .setWaitForAccurateLocation(true)
            .build()

        handler.postDelayed(timeout, maxWaitMillis)
        try {
            client.requestLocationUpdates(request, callback, Looper.getMainLooper())
        } catch (securityException: SecurityException) {
            finishRequest(pending, null, "permission_denied")
        }
    }

    private fun finishRequest(
        pending: PendingLocationRequest,
        location: Location?,
        errorCode: String? = null,
    ) {
        if (pending.finished) return
        pending.finished = true
        if (activeRequest === pending) activeRequest = null

        handler.removeCallbacks(pending.timeout)
        LocationServices.getFusedLocationProviderClient(this)
            .removeLocationUpdates(pending.callback)

        if (errorCode != null) {
            pending.result.error(errorCode, errorCode, null)
            return
        }

        if (location == null) {
            pending.result.success(null)
            return
        }

        val payload = mutableMapOf<String, Any?>(
            "latitude" to location.latitude,
            "longitude" to location.longitude,
            "timestamp" to location.time,
            "provider" to location.provider,
            "isMock" to isMockLocation(location),
        )
        if (location.hasAccuracy()) {
            payload["accuracy"] = location.accuracy.toDouble()
        }
        pending.result.success(payload)
    }

    private fun isMockLocation(location: Location): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            location.isMock
        } else {
            @Suppress("DEPRECATION")
            location.isFromMockProvider
        }
    }

    override fun onDestroy() {
        activeRequest?.let { pending ->
            pending.finished = true
            handler.removeCallbacks(pending.timeout)
            LocationServices.getFusedLocationProviderClient(this)
                .removeLocationUpdates(pending.callback)
        }
        activeRequest = null
        super.onDestroy()
    }
}
