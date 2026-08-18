import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../models/speed_bump.dart';

/// 방지턱 SQLite 데이터베이스
///
/// 94,000건의 행안부 데이터를 로컬 SQLite에 저장하고
/// 좌표 기반 검색, R-Tree 인덱싱을 지원한다.
class SpeedBumpDatabase {
  static Database? _db;
  static const String _dbName = 'speed_bumps.db';
  static const int _dbVersion = 1;

  /// DB 인스턴스 반환 (싱글턴)
  Future<Database> get database async {
    if (_db != null) return _db!;
    _db = await _initDatabase();
    return _db!;
  }

  Future<Database> _initDatabase() async {
    final documentsDir = await getApplicationDocumentsDirectory();
    final dbPath = join(documentsDir.path, _dbName);

    return openDatabase(
      dbPath,
      version: _dbVersion,
      onCreate: _onCreate,
    );
  }

  Future<void> _onCreate(Database db, int version) async {
    // 메인 테이블
    await db.execute('''
      CREATE TABLE speed_bumps (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        sido TEXT NOT NULL,
        sigungu TEXT NOT NULL,
        road_name TEXT NOT NULL,
        address TEXT NOT NULL,
        type INTEGER NOT NULL,
        height_cm REAL NOT NULL,
        width_cm REAL NOT NULL,
        latitude REAL NOT NULL,
        longitude REAL NOT NULL,
        is_continuous INTEGER NOT NULL DEFAULT 0,
        has_sidewalk_sep INTEGER NOT NULL DEFAULT 0,
        cluster_count INTEGER NOT NULL DEFAULT 1,
        slope_degree REAL NOT NULL DEFAULT 0.0,
        impact_score REAL NOT NULL DEFAULT 0.0,
        penalty_per_meter REAL NOT NULL DEFAULT 0.0,
        is_crowdsourced INTEGER NOT NULL DEFAULT 0,
        report_count INTEGER NOT NULL DEFAULT 0
      )
    ''');

    // 좌표 인덱스 (경로 매칭 시 바운딩 박스 검색용)
    await db.execute('''
      CREATE INDEX idx_lat_lng ON speed_bumps (latitude, longitude)
    ''');

    // 시도/시군구 인덱스
    await db.execute('''
      CREATE INDEX idx_region ON speed_bumps (sido, sigungu)
    ''');

    // 충격점수 인덱스
    await db.execute('''
      CREATE INDEX idx_impact ON speed_bumps (impact_score)
    ''');
  }

  // ── CSV 데이터 임포트 ──

  /// assets/data/ 의 CSV를 SQLite에 벌크 임포트
  /// 앱 최초 실행 시 1회 수행
  Future<int> importFromCsv() async {
    final db = await database;

    // 이미 데이터가 있으면 스킵
    final count = Sqflite.firstIntValue(
      await db.rawQuery('SELECT COUNT(*) FROM speed_bumps'),
    );
    if (count != null && count > 0) return count;

    // CSV 읽기
    final csvString =
        await rootBundle.loadString('assets/data/speed_bumps.csv');
    final lines = csvString.split('\n');

    // 헤더 건너뛰기, 빈 줄 제거
    final dataLines =
        lines.skip(1).where((line) => line.trim().isNotEmpty).toList();

    // 배치 삽입 (1000건씩)
    int imported = 0;
    const batchSize = 1000;

    for (int i = 0; i < dataLines.length; i += batchSize) {
      final end =
          (i + batchSize > dataLines.length) ? dataLines.length : i + batchSize;
      final batch = db.batch();

      for (int j = i; j < end; j++) {
        try {
          final fields = _parseCsvLine(dataLines[j]);
          if (fields.length < 15) continue;

          final bump = SpeedBump.fromCsvRow(fields);
          // 유효한 좌표만 삽입
          if (bump.latitude != 0.0 && bump.longitude != 0.0) {
            batch.insert('speed_bumps', bump.toMap());
            imported++;
          }
        } catch (e) {
          // 파싱 실패 건 스킵
          continue;
        }
      }

      await batch.commit(noResult: true);
    }

    return imported;
  }

  // ── 좌표 기반 검색 ──

  /// 바운딩 박스 내의 방지턱 검색
  /// 경로 polyline의 최소/최대 좌표를 확장하여 호출
  Future<List<SpeedBump>> findInBoundingBox({
    required double minLat,
    required double maxLat,
    required double minLng,
    required double maxLng,
  }) async {
    final db = await database;
    final results = await db.query(
      'speed_bumps',
      where:
          'latitude >= ? AND latitude <= ? AND longitude >= ? AND longitude <= ?',
      whereArgs: [minLat, maxLat, minLng, maxLng],
    );
    return results.map((map) => SpeedBump.fromMap(map)).toList();
  }

  /// 특정 좌표 주변의 방지턱 검색 (반경 기반)
  /// [radiusMeters] 기본 30m
  Future<List<SpeedBump>> findNearby({
    required double latitude,
    required double longitude,
    double radiusMeters = 30.0,
  }) async {
    // 미터를 대략적 위경도 차이로 변환 (한국 기준 약 1도 ≒ 111km)
    final latDelta = radiusMeters / 111000.0;
    final lngDelta = radiusMeters / (111000.0 * _cosine(latitude));

    return findInBoundingBox(
      minLat: latitude - latDelta,
      maxLat: latitude + latDelta,
      minLng: longitude - lngDelta,
      maxLng: longitude + lngDelta,
    );
  }

  /// 전체 방지턱 수 조회
  Future<int> getTotalCount() async {
    final db = await database;
    final result = Sqflite.firstIntValue(
      await db.rawQuery('SELECT COUNT(*) FROM speed_bumps'),
    );
    return result ?? 0;
  }

  /// 시도별 방지턱 통계
  Future<List<Map<String, dynamic>>> getStatsBySido() async {
    final db = await database;
    return db.rawQuery('''
      SELECT sido, COUNT(*) as count, AVG(impact_score) as avg_impact
      FROM speed_bumps
      GROUP BY sido
      ORDER BY count DESC
    ''');
  }

  // ── 크라우드소싱 ──

  /// 크라우드소싱 방지턱 추가 (후보)
  Future<int> addCrowdsourcedBump(SpeedBump bump) async {
    final db = await database;
    return db.insert('speed_bumps', bump.toMap());
  }

  /// 크라우드소싱 감지 횟수 증가
  Future<void> incrementReportCount(int bumpId) async {
    final db = await database;
    await db.rawUpdate('''
      UPDATE speed_bumps
      SET report_count = report_count + 1
      WHERE id = ?
    ''', [bumpId]);
  }

  // ── 유틸리티 ──

  /// CSV 라인 파싱 (콤마 내 따옴표 처리)
  List<String> _parseCsvLine(String line) {
    final fields = <String>[];
    bool inQuotes = false;
    final current = StringBuffer();

    for (int i = 0; i < line.length; i++) {
      final char = line[i];
      if (char == '"') {
        inQuotes = !inQuotes;
      } else if (char == ',' && !inQuotes) {
        fields.add(current.toString().trim());
        current.clear();
      } else {
        current.write(char);
      }
    }
    fields.add(current.toString().trim());
    return fields;
  }

  /// 간이 코사인 (라디안 변환)
  double _cosine(double degrees) {
    const pi = 3.141592653589793;
    return _cos(degrees * pi / 180.0);
  }

  double _cos(double x) {
    // Taylor series approximation, sufficient for coordinate math
    x = x % (2 * 3.141592653589793);
    double result = 1.0;
    double term = 1.0;
    for (int i = 1; i <= 10; i++) {
      term *= -x * x / ((2 * i - 1) * (2 * i));
      result += term;
    }
    return result;
  }

  /// DB 닫기
  Future<void> close() async {
    final db = await database;
    await db.close();
    _db = null;
  }
}
