package com.safebump.dolbom_navigation

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Kakao SDK 플러그인 등록
        flutterEngine.plugins.add(KakaoSdkPlugin())
    }
}
