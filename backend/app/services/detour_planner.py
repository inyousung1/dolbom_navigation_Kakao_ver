"""방지턱 구간을 피하는 경유지를 만들어 우회 경로를 찾는다.

최단경로와 스쿨존 회피 경로가 사실상 같아서 보여줄 대안이 없을 때 쓴다.

접근:
  경유지는 도로 위에 있을 필요가 없다. T-map이 가장 가까운 주행 가능 도로로
  스냅시킨다. 따라서 "어느 도로로 우회할지"를 특정하지 않고, 방지턱 구간에서
  경로 진행방향의 법선으로 좌/우 일정 거리 떨어진 점을 던져놓고
  돌아온 경로를 채점해서 고른다.

  조합 폭발(구간 k개 x 좌우 2 x offset n = (2n)^k)을 피하려고 탐욕적으로 간다.
  라운드마다 남은 최대 감점 구간 하나를 노려 경유지를 추가하고, 개선되면 유지한다.
  우회 때문에 새로 생긴 방지턱 구간도 다음 라운드에서 자동으로 후보가 된다.

출발지/도착지 근처라고 해서 미리 제외하지 않는다. 실측해보면 끝단 방지턱도
상당수 피할 수 있었고, 정말 못 피하는 구간은 채점이 알아서 기각한다.
"""
import asyncio
from dataclasses import dataclass, field
import logging
import math
from typing import Awaitable, Callable, List, Optional, Sequence, Tuple

from app.models.schemas import Coordinate
from app.services.geo import (
    cumulative_lengths,
    haversine_m,
    meters_to_degrees_lat,
    meters_to_degrees_lon,
    project_points,
)
from app.services.route_scorer import DENSE_GROUP_MAX_GAP_M, calculate_route_penalty
from app.services.speed_bump_repository import MatchedBump
from app.services.tmap_client import MAX_PASS_LIST_POINTS, TmapRoute


logger = logging.getLogger(__name__)

LatLon = Tuple[float, float]
XY = Tuple[float, float]

# 이 거리 안의 클러스터는 이미 노린 구간과 같은 곳으로 본다
SAME_CLUSTER_RADIUS_M = 250.0
# 진행방향 벡터를 구할 때 클러스터 중심 앞뒤로 참조할 거리
DIRECTION_SAMPLE_M = 100.0
# 점수가 이만큼은 올라야 채택한다
MIN_SCORE_GAIN = 0.01


@dataclass(frozen=True)
class PenaltyCluster:
    """경로상 가까이 붙어 있어 하나로 묶인 방지턱 무리."""

    penalty: float
    bump_count: int
    center_m: float
    center: LatLon
    road_name: str


@dataclass(frozen=True)
class RouteEvaluation:
    score: float
    matches: List[MatchedBump]


@dataclass(frozen=True)
class DetourPlan:
    route: Optional[TmapRoute]
    score: float
    matches: List[MatchedBump] = field(default_factory=list)
    waypoints: List[LatLon] = field(default_factory=list)
    tmap_calls: int = 0
    rounds_used: int = 0

    @property
    def found(self) -> bool:
        return self.route is not None and bool(self.waypoints)

    @property
    def waypoint_coordinates(self) -> List[Coordinate]:
        return [Coordinate(lat=lat, lon=lon) for lat, lon in self.waypoints]


# --------------------------------------------------------------- 클러스터 추출


def penalty_clusters(
    matches: Sequence[MatchedBump], polyline: Sequence[LatLon]
) -> List[PenaltyCluster]:
    """경로상 위치가 가까운 방지턱을 묶고 묶음별 감점을 낸다.

    route_scorer의 밀집그룹과 달리 독립 방지턱도 함께 묶는다. 우회 대상은
    '점수를 많이 깎는 구간'이지 밀집 여부가 아니기 때문이다.
    """
    if not matches or len(polyline) < 2:
        return []

    groups: List[List[MatchedBump]] = []
    current: List[MatchedBump] = []
    for match in matches:
        if (
            current
            and match.distance_along_route_m - current[-1].distance_along_route_m
            > DENSE_GROUP_MAX_GAP_M
        ):
            groups.append(current)
            current = []
        current.append(match)
    if current:
        groups.append(current)

    origin = polyline[0]
    points_xy = project_points(polyline, origin)
    cumulative = cumulative_lengths(points_xy)

    clusters: List[PenaltyCluster] = []
    for group in groups:
        penalty = calculate_route_penalty(group, set()).total
        if penalty <= 0:
            continue
        center_m = (
            group[0].distance_along_route_m + group[-1].distance_along_route_m
        ) / 2
        clusters.append(
            PenaltyCluster(
                penalty=penalty,
                bump_count=len(group),
                center_m=center_m,
                center=_latlon_at_distance(points_xy, cumulative, center_m, origin),
                road_name=group[0].bump.road_name or group[0].bump.address,
            )
        )

    clusters.sort(key=lambda item: -item.penalty)
    return clusters


# --------------------------------------------------------------- 경유지 생성


def waypoints_for_cluster(
    polyline: Sequence[LatLon], center_m: float, offsets_m: Sequence[float]
) -> List[LatLon]:
    """클러스터 중심에서 경로 진행방향의 법선으로 좌/우 offset한 점들."""
    if len(polyline) < 2:
        return []

    origin = polyline[0]
    points_xy = project_points(polyline, origin)
    cumulative = cumulative_lengths(points_xy)
    total_m = cumulative[-1]

    center_xy = _xy_at_distance(points_xy, cumulative, center_m)
    before = _xy_at_distance(
        points_xy, cumulative, max(0.0, center_m - DIRECTION_SAMPLE_M)
    )
    after = _xy_at_distance(
        points_xy, cumulative, min(total_m, center_m + DIRECTION_SAMPLE_M)
    )

    dx, dy = after[0] - before[0], after[1] - before[1]
    length = math.hypot(dx, dy)
    if length < 1e-6:
        return []
    # 진행방향을 90도 돌린 법선
    nx, ny = -dy / length, dx / length

    waypoints: List[LatLon] = []
    for offset in offsets_m:
        for sign in (1.0, -1.0):
            point_xy = (
                center_xy[0] + nx * offset * sign,
                center_xy[1] + ny * offset * sign,
            )
            waypoints.append(_xy_to_latlon(point_xy, origin))
    return waypoints


# ------------------------------------------------------------------ 탐욕 탐색


async def plan_detour(
    *,
    fetch_route: Callable[[Sequence[LatLon]], Awaitable[Optional[TmapRoute]]],
    evaluate: Callable[[TmapRoute], RouteEvaluation],
    base_route: TmapRoute,
    base_evaluation: RouteEvaluation,
    offsets_m: Sequence[float],
    max_rounds: int,
    max_time_over_ratio: float,
) -> DetourPlan:
    """경유지를 하나씩 늘려가며 안심점수가 오르는 경로를 찾는다.

    fetch_route는 경유지 목록을 받아 경로를 반환하는 코루틴이다.
    한 라운드 안의 후보들은 병렬로 호출하므로 라운드 수만큼만 지연이 쌓인다.
    """
    best_route = base_route
    best = base_evaluation
    waypoints: List[LatLon] = []
    targeted: List[LatLon] = []
    calls = 0
    rounds_used = 0

    base_time_s = base_route.summary.total_time_s
    time_limit_s = base_time_s * (1 + max_time_over_ratio)
    rounds = min(max_rounds, MAX_PASS_LIST_POINTS)

    for _ in range(rounds):
        cluster = _next_cluster(best.matches, best_route.polyline, targeted)
        if cluster is None:
            break
        targeted.append(cluster.center)

        candidates = waypoints_for_cluster(
            best_route.polyline, cluster.center_m, offsets_m
        )
        if not candidates:
            continue

        rounds_used += 1
        pass_lists = [
            _order_along(base_route.polyline, waypoints + [candidate])
            for candidate in candidates
        ]
        routes = await asyncio.gather(
            *(fetch_route(pass_list) for pass_list in pass_lists),
            return_exceptions=True,
        )
        calls += len(pass_lists)

        round_best: Optional[Tuple[LatLon, TmapRoute, RouteEvaluation]] = None
        for candidate, route in zip(candidates, routes):
            if isinstance(route, BaseException) or route is None:
                continue
            if route.summary.total_time_s > time_limit_s:
                continue
            evaluation = evaluate(route)
            if evaluation.score <= best.score + MIN_SCORE_GAIN:
                continue
            if round_best is None or evaluation.score > round_best[2].score:
                round_best = (candidate, route, evaluation)

        if round_best is None:
            continue

        candidate, best_route, best = round_best
        waypoints.append(candidate)

    if not waypoints:
        return DetourPlan(
            route=None,
            score=base_evaluation.score,
            tmap_calls=calls,
            rounds_used=rounds_used,
        )

    return DetourPlan(
        route=best_route,
        score=best.score,
        matches=best.matches,
        waypoints=_order_along(base_route.polyline, waypoints),
        tmap_calls=calls,
        rounds_used=rounds_used,
    )


def _next_cluster(
    matches: Sequence[MatchedBump],
    polyline: Sequence[LatLon],
    targeted: Sequence[LatLon],
) -> Optional[PenaltyCluster]:
    for cluster in penalty_clusters(matches, polyline):
        if any(
            haversine_m(cluster.center, done) <= SAME_CLUSTER_RADIUS_M
            for done in targeted
        ):
            continue
        return cluster
    return None


def _order_along(
    base_polyline: Sequence[LatLon], points: Sequence[LatLon]
) -> List[LatLon]:
    """경유지는 방문 순서대로 넘겨야 하므로 기준 경로 진행순으로 정렬한다."""
    if len(points) <= 1 or len(base_polyline) < 2:
        return list(points)

    from app.services.geo import point_to_polyline_distance

    origin = base_polyline[0]
    points_xy = project_points(base_polyline, origin)
    cumulative = cumulative_lengths(points_xy)

    def along(point: LatLon) -> float:
        projected = project_points([point], origin)[0]
        _, distance_along = point_to_polyline_distance(
            projected, points_xy, cumulative
        )
        return distance_along

    return sorted(points, key=along)


# -------------------------------------------------------------------- 기하


def _xy_at_distance(
    points_xy: Sequence[XY], cumulative: Sequence[float], target_m: float
) -> XY:
    """경로 시작점에서 target_m 떨어진 지점을 선형 보간으로 구한다.

    꼭짓점에 스냅하면 직선 구간이 긴 경우 앞뒤 참조점이 같은 꼭짓점으로 잡혀
    진행방향 벡터가 0이 되므로 반드시 보간해야 한다.
    """
    if len(points_xy) == 1 or target_m <= 0:
        return points_xy[0]
    if target_m >= cumulative[-1]:
        return points_xy[-1]

    for index in range(1, len(cumulative)):
        if cumulative[index] >= target_m:
            span = cumulative[index] - cumulative[index - 1]
            ratio = 0.0 if span <= 0 else (target_m - cumulative[index - 1]) / span
            ax, ay = points_xy[index - 1]
            bx, by = points_xy[index]
            return ax + (bx - ax) * ratio, ay + (by - ay) * ratio
    return points_xy[-1]


def _latlon_at_distance(
    points_xy: Sequence[XY],
    cumulative: Sequence[float],
    target_m: float,
    origin: LatLon,
) -> LatLon:
    return _xy_to_latlon(_xy_at_distance(points_xy, cumulative, target_m), origin)


def _xy_to_latlon(point_xy: XY, origin: LatLon) -> LatLon:
    """project_points의 역변환. x는 동쪽 방향, y는 북쪽 방향 미터."""
    lat = origin[0] + meters_to_degrees_lat(point_xy[1])
    lon = origin[1] + meters_to_degrees_lon(point_xy[0], origin[0])
    return lat, lon
