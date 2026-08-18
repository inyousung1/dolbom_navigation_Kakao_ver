import 'dart:async';
import 'dart:math';

import 'package:sensors_plus/sensors_plus.dart';
import 'package:geolocator/geolocator.dart';

import '../constants/app_constants.dart';

/// 센서 기반 방지턱 감지 서비스
///
/// z축 가속도계 (TYPE_LINEAR_ACCELERATION, 중력 제거) 사용.
/// Random Forest 모델 입력을 위한 특성 추출:
///   - z축 피크 가속도
///   - 지속시간
///   - 에너지 (RMS)
///   - 주파수 특성
class SensorService {
  StreamSubscription<UserAccelerometerEvent>? _sensorSub;
  StreamSubscription<Position>? _locationSub;

  final _bumpDetectionController =
      StreamController<BumpDetection>.broadcast();

  // 센서 데이터 버퍼
  final List<_SensorSample> _buffer = [];
  static const int _bufferSize = 50; // 0.5초 분량 (100Hz 기준)
  static const double _peakThreshold = AppConstants.zAxisPeakThreshold;

  Position? _lastPosition;
  bool _isRecording = false;

  /// 방지턱 감지 이벤트 스트림
  Stream<BumpDetection> get bumpDetections => _bumpDetectionController.stream;

  /// 센서 기록 시작
  void startRecording() {
    if (_isRecording) return;
    _isRecording = true;

    // z축 가속도 수집 (중력 제거된 값)
    _sensorSub = userAccelerometerEventStream(
      samplingPeriod: const Duration(milliseconds: 10), // 100Hz
    ).listen(_onSensorData);

    // GPS 위치 추적
    _locationSub = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 5,
      ),
    ).listen((pos) {
      _lastPosition = pos;
    });
  }

  /// 센서 기록 중지
  void stopRecording() {
    _isRecording = false;
    _sensorSub?.cancel();
    _locationSub?.cancel();
    _buffer.clear();
  }

  void _onSensorData(UserAccelerometerEvent event) {
    final sample = _SensorSample(
      z: event.z,
      timestamp: DateTime.now(),
    );

    _buffer.add(sample);

    // 버퍼 크기 유지
    if (_buffer.length > _bufferSize) {
      _buffer.removeAt(0);
    }

    // 피크 감지
    if (event.z.abs() >= _peakThreshold && _buffer.length >= _bufferSize) {
      _detectBump();
    }
  }

  void _detectBump() {
    if (_lastPosition == null) return;

    // 특성 추출
    final features = _extractFeatures();

    // 임계값 기반 1차 필터 (ML 모델 대체용 — 실 서비스 시 TFLite로 교체)
    if (features.peakAcceleration >= _peakThreshold &&
        features.energy >= 2.0) {
      final detection = BumpDetection(
        latitude: _lastPosition!.latitude,
        longitude: _lastPosition!.longitude,
        peakAcceleration: features.peakAcceleration,
        duration: features.duration,
        energy: features.energy,
        timestamp: DateTime.now(),
        speed: _lastPosition!.speed,
      );

      _bumpDetectionController.add(detection);
    }

    // 버퍼 초기화 (연속 감지 방지)
    _buffer.clear();
  }

  _BumpFeatures _extractFeatures() {
    final zValues = _buffer.map((s) => s.z).toList();

    // 피크 가속도
    final peak = zValues.map((z) => z.abs()).reduce(max);

    // 지속시간 (피크 임계값 이상 유지 시간)
    int durationMs = 0;
    for (final sample in _buffer) {
      if (sample.z.abs() >= _peakThreshold * 0.5) {
        durationMs += 10; // 10ms 간격
      }
    }

    // 에너지 (RMS)
    final sumSq = zValues.fold<double>(0.0, (sum, z) => sum + z * z);
    final rms = sqrt(sumSq / zValues.length);

    return _BumpFeatures(
      peakAcceleration: peak,
      duration: durationMs.toDouble(),
      energy: rms,
    );
  }

  void dispose() {
    stopRecording();
    _bumpDetectionController.close();
  }
}

/// 방지턱 감지 결과
class BumpDetection {
  final double latitude;
  final double longitude;
  final double peakAcceleration;
  final double duration;
  final double energy;
  final DateTime timestamp;
  final double speed;

  const BumpDetection({
    required this.latitude,
    required this.longitude,
    required this.peakAcceleration,
    required this.duration,
    required this.energy,
    required this.timestamp,
    required this.speed,
  });

  Map<String, dynamic> toMap() => {
        'latitude': latitude,
        'longitude': longitude,
        'peak_acceleration': peakAcceleration,
        'duration': duration,
        'energy': energy,
        'timestamp': timestamp.toIso8601String(),
        'speed': speed,
      };
}

class _SensorSample {
  final double z;
  final DateTime timestamp;
  const _SensorSample({required this.z, required this.timestamp});
}

class _BumpFeatures {
  final double peakAcceleration;
  final double duration;
  final double energy;
  const _BumpFeatures({
    required this.peakAcceleration,
    required this.duration,
    required this.energy,
  });
}
