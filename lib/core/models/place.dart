import 'package:equatable/equatable.dart';

/// 장소 정보 (출발지/목적지)
class Place extends Equatable {
  final String name;
  final String address;
  final double latitude;
  final double longitude;
  final PlaceCategory? category;
  final DateTime? lastUsed;
  final bool isFavorite;

  const Place({
    required this.name,
    required this.address,
    required this.latitude,
    required this.longitude,
    this.category,
    this.lastUsed,
    this.isFavorite = false,
  });

  factory Place.fromMap(Map<String, dynamic> map) {
    return Place(
      name: map['name'] as String,
      address: map['address'] as String,
      latitude: (map['latitude'] as num).toDouble(),
      longitude: (map['longitude'] as num).toDouble(),
      category: map['category'] != null
          ? PlaceCategory.values[map['category'] as int]
          : null,
      lastUsed: map['last_used'] != null
          ? DateTime.parse(map['last_used'] as String)
          : null,
      isFavorite: map['is_favorite'] == 1,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'name': name,
      'address': address,
      'latitude': latitude,
      'longitude': longitude,
      'category': category?.index,
      'last_used': lastUsed?.toIso8601String(),
      'is_favorite': isFavorite ? 1 : 0,
    };
  }

  @override
  List<Object?> get props => [name, latitude, longitude];
}

enum PlaceCategory {
  home,     // 집
  work,     // 회사
  hospital, // 병원
  favorite, // 즐겨찾기
  recent,   // 최근
}
