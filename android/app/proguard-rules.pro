# Flutter
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }

# Flutter 엔진이 Play Core(지연 컴포넌트)를 참조하지만 이 앱은 사용하지 않는다.
# 의존성이 없어 R8이 'Missing class'로 실패하므로 경고를 무시한다.
-dontwarn com.google.android.play.core.**
-dontwarn io.flutter.embedding.engine.deferredcomponents.**

# Kakao Map SDK
-keep class com.kakao.vectormap.** { *; }
-keep class com.kakao.util.** { *; }

# Kakao SDK
-keep class com.kakao.** { *; }
-keep class com.kakaomobility.** { *; }
-dontwarn com.kakao.**
-dontwarn com.kakaomobility.**

# KNSDK는 Realm을 내부적으로 사용한다
-keep class io.realm.** { *; }
-keep @io.realm.annotations.RealmModule class *
-dontwarn io.realm.**

# KNSDK 콜백은 Kotlin 람다/리플렉션으로 연결되므로 시그니처 보존
-keepattributes Signature,InnerClasses,EnclosingMethod,*Annotation*
-keep class kotlin.Metadata { *; }

# Native bridge plugin (리플렉션/플러그인 등록 대상)
-keep class com.safebump.dolbom_navigation.** { *; }
