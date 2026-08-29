from typing import List, Optional

from pydantic import BaseModel, Field


class Coordinate(BaseModel):
    lat: float = Field(..., ge=-90, le=90)
    lon: float = Field(..., ge=-180, le=180)
    name: Optional[str] = None


class RouteRecommendRequest(BaseModel):
    origin: Coordinate
    destination: Coordinate
    # 최단경로(0)와 스쿨존 회피(19) 2종만 호출한다.
    # 옵션을 더 늘려도 대부분 같은 경로가 돌아와 후보가 늘지 않는다.
    search_options: List[int] = Field(
        default_factory=lambda: [0, 19],
        min_length=1,
        max_length=8,
    )
    # 두 경로가 사실상 같을 때 경유지 우회를 시도할지 여부.
    enable_detour: bool = True
    buffer_m: Optional[float] = Field(default=None, gt=0, le=100)
    alert_distances_m: Optional[List[int]] = None
    exclude_virtual: bool = True
    min_alert_impact_score: Optional[float] = Field(default=None, ge=0)
    max_time_over_fastest_ratio: float = Field(default=0.15, ge=0, le=1)
    max_distance_over_shortest_ratio: Optional[float] = Field(
        default=None, ge=0, le=1
    )


class BumpMatch(BaseModel):
    id: int
    lat: float
    lon: float
    road_name: str
    address: str
    bump_type: str
    height_cm: Optional[float]
    width_cm: Optional[float]
    impact_score: float
    continuous_yn: str
    density_count: int
    meter_penalty: float = 0.0
    penalty_kind: str = "independent"
    distance_from_route_m: float
    distance_along_route_m: float


class RouteWarning(BaseModel):
    kind: str
    message: str
    trigger_distances_m: List[int]
    distance_along_route_m: float
    lat: float
    lon: float
    bump_count: int
    impact_sum: float
    bump_ids: List[int]


class RouteSummary(BaseModel):
    total_distance_m: float
    total_time_s: float
    total_fare: Optional[int] = None
    taxi_fare: Optional[int] = None


class CandidateRoute(BaseModel):
    id: str
    search_option: int
    search_options: List[int]
    search_option_label: str
    rank: int
    score: float
    raw_score: float
    distance_normalized_score: float
    impact_per_10km: float
    summary: RouteSummary
    added_time_s: float
    added_distance_m: float
    bump_count: int
    impact_sum: float
    continuous_warning_count: int
    is_expressway: bool
    contains_expressway: bool
    expressway_distance_m: float
    tunnel_distance_m: float
    scorable_distance_m: float
    road_types: List[int]
    facility_types: List[int]
    warnings: List[RouteWarning]
    matched_bumps: List[BumpMatch]
    polyline: List[Coordinate]
    # 스쿨존 회피 경로인지 여부. 이 경로는 안심점수와 무관하게 채택되므로
    # 클라이언트는 점수를 표시하지 않는다.
    is_schoolzone_avoid: bool = False
    # 우회 경로를 만들 때 사용한 경유지. 없으면 경유지 없는 경로다.
    waypoints: List[Coordinate] = Field(default_factory=list)


class RouteOptionDiagnostic(BaseModel):
    search_option: int
    status: str
    elapsed_ms: float
    error: Optional[str] = None


class RouteRecommendResponse(BaseModel):
    recommended_route_id: Optional[str]
    fastest_route_id: Optional[str]
    # 안심경로가 어떻게 만들어졌는지: "schoolzone" | "detour" | "none"
    alternative_kind: str = "none"
    # 안심점수를 화면에 표시해도 되는지.
    # 스쿨존 회피 경로는 안심점수와 무관하게 채택하므로 표시하지 않는다.
    show_safety_score: bool = True
    # 최단경로 카드에 덧붙일 안내 문구 (예: "스쿨존이 많아요")
    shortest_route_note: Optional[str] = None
    detour_waypoint_count: int = 0
    tmap_call_count: int = 0
    buffer_m: float
    raw_candidate_count: int
    deduplicated_candidate_count: int
    eligible_candidate_count: int
    candidate_count: int
    option_errors: List[str]
    option_diagnostics: List[RouteOptionDiagnostic]
    processing_time_ms: float
    candidates: List[CandidateRoute]


class NearbyBumpsResponse(BaseModel):
    count: int
    bumps: List[BumpMatch]


class PlaceSearchResult(BaseModel):
    name: str
    address: str
    lat: float
    lon: float
    category: Optional[str] = None


class PlaceSearchResponse(BaseModel):
    query: str
    count: int
    places: List[PlaceSearchResult]
