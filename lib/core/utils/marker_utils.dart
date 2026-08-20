import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// 진행 방향 화살표 마커 PNG를 런타임에 생성한다.
///
/// 내비게이션의 현재 위치 마커용. 아이콘 자체는 항상 위쪽을 가리키고,
/// 지도를 heading만큼 회전시켜(heading-up) 진행 방향을 표현한다.
Future<Uint8List> createArrowMarkerPng(Color color, double size) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final center = Offset(size / 2, size / 2);

  // 바깥 원 + 흰 테두리
  canvas.drawCircle(
    center,
    size / 2 - 2,
    Paint()
      ..color = color
      ..style = PaintingStyle.fill,
  );
  canvas.drawCircle(
    center,
    size / 2 - 2,
    Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = size * 0.07,
  );

  // 위쪽을 향하는 삼각형 화살표
  final path = Path()
    ..moveTo(size / 2, size * 0.24)
    ..lineTo(size * 0.72, size * 0.72)
    ..lineTo(size / 2, size * 0.60)
    ..lineTo(size * 0.28, size * 0.72)
    ..close();
  canvas.drawPath(path, Paint()..color = Colors.white);

  final image =
      await recorder.endRecording().toImage(size.toInt(), size.toInt());
  final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
  return byteData!.buffer.asUint8List();
}

/// 원형 마커 PNG를 런타임에 생성한다.
///
/// kakao_map_sdk의 `KImage.fromData`에 바로 넘길 수 있어
/// 마커용 PNG 에셋 파일을 따로 두지 않아도 된다.
Future<Uint8List> createCircleMarkerPng(
  Color color,
  String label,
  double size,
) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final center = Offset(size / 2, size / 2);
  final radius = size / 2 - 2;

  canvas.drawCircle(
    center,
    radius,
    Paint()
      ..color = color
      ..style = PaintingStyle.fill,
  );
  canvas.drawCircle(
    center,
    radius,
    Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = size * 0.06,
  );

  final textPainter = TextPainter(
    text: TextSpan(
      text: label,
      style: TextStyle(
        color: Colors.white,
        fontSize: size * 0.55,
        fontWeight: FontWeight.bold,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  textPainter.paint(
    canvas,
    Offset((size - textPainter.width) / 2, (size - textPainter.height) / 2),
  );

  final image =
      await recorder.endRecording().toImage(size.toInt(), size.toInt());
  final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
  return byteData!.buffer.asUint8List();
}
