package com.safebump.dolbom_navigation

import android.app.Activity
import android.app.Application
import android.content.Context
import android.util.Log
import com.kakaomobility.knsdk.KNSDK
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler

/**
 * Flutter ↔ Kakao Mobility SDK Native Bridge
 *
 * Platform Channel을 통해 Kakao SDK의 기능을 Flutter에 노출한다.
 * - SDK 초기화
 * - 경로 탐색 (다중 경로)
 * - 내비게이션 시작/중지
 * - 지도 오버레이 (경로선, 방지턱 마커)
 */
class KakaoSdkPlugin : FlutterPlugin, MethodCallHandler, ActivityAware {

    private lateinit var channel: MethodChannel
    private lateinit var navEventChannel: EventChannel
    private lateinit var rerouteEventChannel: EventChannel
    private var activity: Activity? = null
    private var context: Context? = null

    // Kakao SDK 관련 필드
    private var isInitialized = false

    companion object {
        private const val TAG = "KakaoSdkPlugin"
        private const val APP_VERSION = "1.0.0"
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext

        channel = MethodChannel(binding.binaryMessenger, "com.safebump.dolbom/kakao_sdk")
        channel.setMethodCallHandler(this)

        navEventChannel = EventChannel(binding.binaryMessenger, "com.safebump.dolbom/nav_events")
        navEventChannel.setStreamHandler(NavigationEventStreamHandler())

        rerouteEventChannel = EventChannel(binding.binaryMessenger, "com.safebump.dolbom/reroute_events")
        rerouteEventChannel.setStreamHandler(RerouteEventStreamHandler())
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
    }

    // ── ActivityAware ──

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
    }

    override fun onDetachedFromActivityForConfigChanges() {
        activity = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        activity = binding.activity
    }

    override fun onDetachedFromActivity() {
        activity = null
    }

    // ── MethodCallHandler ──

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "initializeSDK" -> handleInitialize(call, result)
            "searchRoutes" -> handleSearchRoutes(call, result)
            "startNavigation" -> handleStartNavigation(call, result)
            "stopNavigation" -> handleStopNavigation(result)
            "showRouteOverlay" -> handleShowRouteOverlay(call, result)
            "clearOverlays" -> handleClearOverlays(result)
            "showBumpMarkers" -> handleShowBumpMarkers(call, result)
            "moveToCurrentLocation" -> handleMoveToCurrentLocation(result)
            else -> result.notImplemented()
        }
    }

    // ── SDK 초기화 ──

    private fun handleInitialize(call: MethodCall, result: MethodChannel.Result) {
        val appKey = call.argument<String>("appKey") ?: ""
        val userKey = call.argument<String>("userKey") ?: ""

        if (appKey.isEmpty()) {
            result.error("INVALID_KEY", "App key is empty", null)
            return
        }

        val app = context?.applicationContext as? Application
        if (app == null) {
            result.error("NO_CONTEXT", "Application context unavailable", null)
            return
        }

        // 비동기 콜백에서 result를 두 번 호출하면 크래시하므로 1회 호출을 보장한다.
        var replied = false
        fun reply(block: () -> Unit) {
            if (!replied) {
                replied = true
                block()
            }
        }

        try {
            // Step 1: 컨텍스트 등록 및 SDK 저장 경로 지정
            KNSDK.install(app, "${app.filesDir}/knsdk")

            // Step 2: 인증. 실패 시 KNError, 성공 시 null이 전달된다.
            KNSDK.initializeWithAppKey(
                appKey,
                APP_VERSION,
                userKey,
                "ko",
                aCompletion = { error ->
                    if (error != null) {
                        Log.e(TAG, "KNSDK init failed: ${error.code} ${error.msg}")
                        reply { result.error("SDK_INIT_FAILED", "${error.code}: ${error.msg}", null) }
                    } else {
                        Log.d(TAG, "KNSDK init success")
                        isInitialized = true
                        reply { result.success(true) }
                    }
                }
            )
        } catch (e: Exception) {
            Log.e(TAG, "KNSDK init exception", e)
            reply { result.error("SDK_INIT_FAILED", e.message, null) }
        }
    }

    // ── 경로 탐색 ──

    private fun handleSearchRoutes(call: MethodCall, result: MethodChannel.Result) {
        if (!isInitialized) {
            result.error("NOT_INITIALIZED", "SDK not initialized", null)
            return
        }

        val startLat = call.argument<Double>("startLat") ?: 0.0
        val startLng = call.argument<Double>("startLng") ?: 0.0
        val endLat = call.argument<Double>("endLat") ?: 0.0
        val endLng = call.argument<Double>("endLng") ?: 0.0

        try {
            // ====================================================
            // 실제 Kakao SDK 경로 탐색:
            //
            // val start = KNPOI("출발지", startLng.toInt(), startLat.toInt(), "출발")
            // val goal = KNPOI("도착지", endLng.toInt(), endLat.toInt(), "도착")
            //
            // KNSDK.sharedGuidance()?.requestRoute(
            //     KNRoutePriority.values().toList(), // 다중 경로 요청
            //     start, goal, null,
            //     object : KNGuidance.RouteRequestCallback {
            //         override fun onSuccess(routes: List<KNRoute>) {
            //             val routeList = routes.mapIndexed { index, route ->
            //                 mapOf(
            //                     "routeId" to "route_$index",
            //                     "duration" to route.time,
            //                     "distance" to route.distance,
            //                     "isExpressway" to route.hasExpressway,
            //                     "polyline" to route.routeSegments.flatMap { seg ->
            //                         seg.coordinates.map { coord ->
            //                             mapOf("lat" to coord.latitude, "lng" to coord.longitude)
            //                         }
            //                     }
            //                 )
            //             }
            //             result.success(routeList)
            //         }
            //         override fun onFailure(error: KNError) {
            //             result.error("ROUTE_FAILED", error.msg, null)
            //         }
            //     }
            // )
            // ====================================================

            // 임시: 스텁 응답
            val stubRoutes = listOf(
                mapOf(
                    "routeId" to "route_0",
                    "duration" to 1200,
                    "distance" to 5000,
                    "isExpressway" to false,
                    "polyline" to listOf(
                        mapOf("lat" to startLat, "lng" to startLng),
                        mapOf("lat" to endLat, "lng" to endLng)
                    )
                )
            )
            result.success(stubRoutes)

        } catch (e: Exception) {
            result.error("ROUTE_FAILED", e.message, null)
        }
    }

    // ── 내비게이션 ──

    private fun handleStartNavigation(call: MethodCall, result: MethodChannel.Result) {
        if (!isInitialized) {
            result.error("NOT_INITIALIZED", "SDK not initialized", null)
            return
        }

        val routeId = call.argument<String>("routeId") ?: ""

        try {
            // ====================================================
            // 실제 Kakao SDK 내비게이션 시작:
            //
            // KNSDK.sharedGuidance()?.startGuidance(routeId)
            // ====================================================

            result.success(true)
        } catch (e: Exception) {
            result.error("NAV_FAILED", e.message, null)
        }
    }

    private fun handleStopNavigation(result: MethodChannel.Result) {
        try {
            // KNSDK.sharedGuidance()?.stopGuidance()
            result.success(null)
        } catch (e: Exception) {
            result.error("NAV_STOP_FAILED", e.message, null)
        }
    }

    // ── 지도 오버레이 ──

    private fun handleShowRouteOverlay(call: MethodCall, result: MethodChannel.Result) {
        val routeId = call.argument<String>("routeId") ?: ""
        val isSafeRoute = call.argument<Boolean>("isSafeRoute") ?: false

        try {
            // ====================================================
            // 실제 Kakao SDK 경로 오버레이:
            //
            // val color = if (isSafeRoute) {
            //     Color.parseColor("#F8A4BC")  // 핑크 (안심 경로)
            // } else {
            //     Color.parseColor("#6B9CFF")  // 파랑 (일반 경로)
            // }
            //
            // val polyline = KNMapPolyline(routeCoordinates, color, 8f)
            // mapView?.addOverlay(polyline)
            // ====================================================

            result.success(null)
        } catch (e: Exception) {
            result.error("OVERLAY_FAILED", e.message, null)
        }
    }

    private fun handleClearOverlays(result: MethodChannel.Result) {
        try {
            // mapView?.clearAllOverlays()
            result.success(null)
        } catch (e: Exception) {
            result.error("CLEAR_FAILED", e.message, null)
        }
    }

    private fun handleShowBumpMarkers(call: MethodCall, result: MethodChannel.Result) {
        val bumps = call.argument<List<Map<String, Any>>>("bumps") ?: emptyList()

        try {
            // ====================================================
            // 방지턱 마커 표시:
            // bumps.forEach { bump ->
            //     val lat = bump["latitude"] as Double
            //     val lng = bump["longitude"] as Double
            //     val score = bump["impactScore"] as Double
            //     val marker = KNMapMarker(lat, lng)
            //     marker.icon = when {
            //         score >= 1.0 -> dangerIcon    // 빨강
            //         score >= 0.5 -> cautionIcon   // 노랑
            //         else -> safeIcon              // 초록
            //     }
            //     mapView?.addOverlay(marker)
            // }
            // ====================================================

            result.success(null)
        } catch (e: Exception) {
            result.error("MARKER_FAILED", e.message, null)
        }
    }

    private fun handleMoveToCurrentLocation(result: MethodChannel.Result) {
        try {
            // mapView?.moveToCurrentLocation()
            result.success(null)
        } catch (e: Exception) {
            result.error("LOCATION_FAILED", e.message, null)
        }
    }

    // ── EventChannel StreamHandlers ──

    inner class NavigationEventStreamHandler : EventChannel.StreamHandler {
        override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
            // ====================================================
            // KNSDK.sharedGuidance()?.setLocationCallback { location ->
            //     events?.success(mapOf(
            //         "type" to "location_update",
            //         "lat" to location.latitude,
            //         "lng" to location.longitude,
            //         "bearing" to location.bearing,
            //         "speed" to location.speed
            //     ))
            // }
            //
            // KNSDK.sharedGuidance()?.setGuideCallback { guide ->
            //     events?.success(mapOf(
            //         "type" to "turn_by_turn",
            //         "distance" to guide.nextTurnDistance,
            //         "direction" to guide.nextTurnType.name,
            //         "roadName" to guide.roadName
            //     ))
            // }
            // ====================================================
        }

        override fun onCancel(arguments: Any?) {
            // 리스너 해제
        }
    }

    inner class RerouteEventStreamHandler : EventChannel.StreamHandler {
        override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
            // ====================================================
            // KNSDK.sharedGuidance()?.setRerouteCallback { reason ->
            //     events?.success(mapOf(
            //         "type" to "reroute",
            //         "reason" to reason.name
            //     ))
            // }
            // ====================================================
        }

        override fun onCancel(arguments: Any?) {
            // 리스너 해제
        }
    }
}
