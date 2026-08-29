import asyncio
import logging
import time
from typing import List, Optional, Tuple

import httpx
from fastapi import APIRouter, HTTPException, Query, Request

from app.core.config import get_settings
from app.models.schemas import (
    CandidateRoute,
    Coordinate,
    NearbyBumpsResponse,
    PlaceSearchResponse,
    RouteOptionDiagnostic,
    RouteRecommendRequest,
    RouteRecommendResponse,
)
from app.services.detour_planner import (
    DetourPlan,
    RouteEvaluation,
    plan_detour,
)
from app.services.elevation_client import ElevationClient
from app.services.route_deduplicator import routes_are_similar
from app.services.route_scorer import (
    build_candidate_routes,
    calculate_route_penalty,
    distance_normalized_score,
    to_bump_match,
)
from app.services.speed_bump_repository import SpeedBumpRepository
from app.services.tmap_client import TmapClient, TmapRoute


router = APIRouter()
logger = logging.getLogger(__name__)


_ROUTE_CACHE_TTL_SECONDS = 300.0
_ROUTE_CACHE_MAX_ENTRIES = 256

SCHOOLZONE_NOTE = "스쿨존이 많아요"


def _repository(request: Request) -> SpeedBumpRepository:
    return request.app.state.speed_bumps


def _elevation_client(request: Request) -> ElevationClient:
    return request.app.state.elevation_client


def _tmap_client() -> TmapClient:
    settings = get_settings()
    return TmapClient(settings.tmap_app_key, settings.tmap_route_api_url)


def _route_cache_key(
    payload: RouteRecommendRequest,
    buffer_m: float,
    alert_distances_m: List[int],
    min_alert_impact_score: float,
) -> Tuple[object, ...]:
    return (
        round(payload.origin.lat, 6),
        round(payload.origin.lon, 6),
        round(payload.destination.lat, 6),
        round(payload.destination.lon, 6),
        tuple(payload.search_options),
        round(buffer_m, 2),
        tuple(alert_distances_m),
        payload.exclude_virtual,
        payload.enable_detour,
        round(min_alert_impact_score, 2),
        round(payload.max_time_over_fastest_ratio, 3),
        (
            round(payload.max_distance_over_shortest_ratio, 3)
            if payload.max_distance_over_shortest_ratio is not None
            else None
        ),
    )


async def _fetch_route_option(
    tmap_client: TmapClient,
    client: httpx.AsyncClient,
    payload: RouteRecommendRequest,
    search_option: int,
) -> Tuple[Optional[TmapRoute], RouteOptionDiagnostic]:
    started = time.perf_counter()
    try:
        route = await tmap_client.get_car_route(
            payload.origin,
            payload.destination,
            search_option,
            client=client,
        )
    except Exception as exc:  # noqa: BLE001
        elapsed_ms = (time.perf_counter() - started) * 1000
        logger.warning("TMAP route option %s failed: %s", search_option, exc)
        return None, RouteOptionDiagnostic(
            search_option=search_option,
            status="error",
            elapsed_ms=round(elapsed_ms, 1),
            error=str(exc),
        )

    elapsed_ms = (time.perf_counter() - started) * 1000
    return route, RouteOptionDiagnostic(
        search_option=search_option,
        status="success",
        elapsed_ms=round(elapsed_ms, 1),
    )


async def _fetch_route_options(
    tmap_client: TmapClient,
    payload: RouteRecommendRequest,
) -> Tuple[List[TmapRoute], List[RouteOptionDiagnostic]]:
    timeout = httpx.Timeout(15.0)
    async with httpx.AsyncClient(timeout=timeout) as client:
        results = await asyncio.gather(
            *(
                _fetch_route_option(tmap_client, client, payload, search_option)
                for search_option in dict.fromkeys(payload.search_options)
            )
        )
    routes = [route for route, _ in results if route is not None]
    diagnostics = [diagnostic for _, diagnostic in results]
    return routes, diagnostics


def _pick_by_option(
    routes: List[TmapRoute], search_option: int
) -> Optional[TmapRoute]:
    return next(
        (route for route in routes if route.search_option == search_option), None
    )


def _within_time_limit(
    baseline: TmapRoute, candidate: TmapRoute, max_over_ratio: Optional[float]
) -> bool:
    if max_over_ratio is None:
        return True
    limit = baseline.summary.total_time_s * (1 + max_over_ratio)
    return candidate.summary.total_time_s <= limit


async def _plan_detour(
    *,
    tmap_client: TmapClient,
    payload: RouteRecommendRequest,
    settings,
    base_route: TmapRoute,
    base_evaluation: RouteEvaluation,
    evaluate,
) -> DetourPlan:
    timeout = httpx.Timeout(15.0)
    async with httpx.AsyncClient(timeout=timeout) as client:

        async def fetch_route(pass_list) -> Optional[TmapRoute]:
            try:
                return await tmap_client.get_car_route(
                    payload.origin,
                    payload.destination,
                    settings.shortest_search_option,
                    client=client,
                    pass_list=pass_list,
                )
            except Exception as exc:  # noqa: BLE001
                logger.info("Detour route request failed: %s", exc)
                return None

        return await plan_detour(
            fetch_route=fetch_route,
            evaluate=evaluate,
            base_route=base_route,
            base_evaluation=base_evaluation,
            offsets_m=settings.detour_offsets_m,
            max_rounds=settings.detour_max_rounds,
            max_time_over_ratio=settings.detour_max_time_over_ratio,
        )


def _order_candidates(
    candidates: List[CandidateRoute], recommended_id: str, shortest_id: str
) -> List[CandidateRoute]:
    """안심경로를 맨 앞에, 최단경로를 그다음에 놓고 rank를 다시 매긴다."""
    by_id = {candidate.id: candidate for candidate in candidates}
    ordered: List[CandidateRoute] = []
    for route_id in (recommended_id, shortest_id):
        candidate = by_id.pop(route_id, None)
        if candidate is not None:
            ordered.append(candidate)
    ordered.extend(by_id.values())
    for index, candidate in enumerate(ordered, start=1):
        candidate.rank = index
    return ordered


@router.get("/places/search", response_model=PlaceSearchResponse)
async def search_places(
    q: str = Query(..., min_length=2, max_length=80),
    count: int = Query(8, ge=1, le=20),
) -> PlaceSearchResponse:
    tmap_client = _tmap_client()
    try:
        places = await tmap_client.search_places(q, count=count)
    except Exception as exc:  # noqa: BLE001
        raise HTTPException(
            status_code=502,
            detail={"message": "TMAP place search failed.", "error": str(exc)},
        ) from exc

    return PlaceSearchResponse(query=q, count=len(places), places=places)


@router.post("/routes/recommend", response_model=RouteRecommendResponse)
async def recommend_routes(
    payload: RouteRecommendRequest, request: Request
) -> RouteRecommendResponse:
    request_started = time.perf_counter()
    settings = get_settings()
    buffer_m = payload.buffer_m or settings.default_route_buffer_m
    alert_distances_m = payload.alert_distances_m or settings.default_alert_distances_m
    min_alert_impact_score = (
        payload.min_alert_impact_score
        if payload.min_alert_impact_score is not None
        else settings.default_min_alert_impact_score
    )
    repository = _repository(request)
    tmap_client = _tmap_client()

    cache = getattr(request.app.state, "route_recommend_cache", None)
    if cache is None:
        cache = {}
        request.app.state.route_recommend_cache = cache
    cache_key = _route_cache_key(
        payload,
        buffer_m,
        alert_distances_m,
        min_alert_impact_score,
    )
    cached = cache.get(cache_key)
    now = time.monotonic()
    if cached is not None:
        cached_at, cached_response = cached
        if now - cached_at < _ROUTE_CACHE_TTL_SECONDS:
            return cached_response
        cache.pop(cache_key, None)

    routes, option_diagnostics = await _fetch_route_options(tmap_client, payload)
    errors = [
        f"{item.search_option}: {item.error}"
        for item in option_diagnostics
        if item.status == "error"
    ]

    if not routes:
        raise HTTPException(
            status_code=502,
            detail={"message": "No TMAP route candidates were returned.", "errors": errors},
        )

    raw_candidate_count = len(routes)
    tmap_call_count = len(option_diagnostics)

    shortest_route = _pick_by_option(
        routes, settings.shortest_search_option
    ) or min(routes, key=lambda item: item.summary.total_time_s)
    schoolzone_route = _pick_by_option(routes, settings.schoolzone_search_option)

    def evaluate(route: TmapRoute) -> RouteEvaluation:
        matches = repository.match_route(
            route.polyline,
            buffer_m=buffer_m,
            exclude_virtual=payload.exclude_virtual,
            excluded_polylines=route.speed_bump_excluded_polylines,
        )
        impact_sum = calculate_route_penalty(matches, set()).total
        return RouteEvaluation(
            score=distance_normalized_score(route, impact_sum), matches=matches
        )

    alternative_route: Optional[TmapRoute] = None
    alternative_kind = "none"
    show_safety_score = True
    shortest_route_note: Optional[str] = None
    waypoints: List[Coordinate] = []

    if schoolzone_route is not None and not routes_are_similar(
        shortest_route, schoolzone_route
    ):
        # 스쿨존 회피 경로는 안심점수와 무관하게 채택한다. 방지턱 데이터 품질이
        # 낮아 안심점수보다 스쿨존 회피 여부가 더 신뢰할 만하다고 보기 때문이다.
        # 대신 점수를 표시하지 않고 최단경로에 안내 문구만 붙인다.
        if _within_time_limit(
            shortest_route,
            schoolzone_route,
            settings.schoolzone_max_time_over_ratio,
        ):
            alternative_route = schoolzone_route
            alternative_kind = "schoolzone"
            show_safety_score = False
            shortest_route_note = SCHOOLZONE_NOTE
        else:
            logger.info(
                "Schoolzone route rejected by time limit: %.0fs vs %.0fs",
                schoolzone_route.summary.total_time_s,
                shortest_route.summary.total_time_s,
            )

    if alternative_route is None and payload.enable_detour:
        # 두 경로가 사실상 같으면 보여줄 대안이 없다. 최단경로의 방지턱 구간을
        # 기준으로 경유지를 만들어 우회 경로를 찾는다.
        plan = await _plan_detour(
            tmap_client=tmap_client,
            payload=payload,
            settings=settings,
            base_route=shortest_route,
            base_evaluation=evaluate(shortest_route),
            evaluate=evaluate,
        )
        tmap_call_count += plan.tmap_calls
        if plan.found and plan.route is not None:
            alternative_route = plan.route
            alternative_kind = "detour"
            waypoints = plan.waypoint_coordinates

    final_routes = [shortest_route]
    if alternative_route is not None:
        final_routes.insert(0, alternative_route)

    matches_by_route_id = {
        route.id: evaluate(route).matches for route in final_routes
    }
    try:
        uphill_bump_ids_by_route_id = await _elevation_client(
            request
        ).classify_uphill_bumps(final_routes, matches_by_route_id)
    except Exception as exc:  # noqa: BLE001
        logger.warning(
            "Elevation lookup failed; using CSV downhill scores: %s",
            exc,
        )
        uphill_bump_ids_by_route_id = {}

    candidates = build_candidate_routes(
        final_routes,
        matches_by_route_id,
        alert_distances_m=alert_distances_m,
        min_alert_impact_score=min_alert_impact_score,
        max_time_over_fastest_ratio=payload.max_time_over_fastest_ratio,
        max_distance_over_shortest_ratio=payload.max_distance_over_shortest_ratio,
        uphill_bump_ids_by_route_id=uphill_bump_ids_by_route_id,
        routes_are_eligible=True,
        baseline_fastest_time_s=shortest_route.summary.total_time_s,
        baseline_shortest_distance_m=shortest_route.summary.total_distance_m,
    )

    # build_candidate_routes는 안심점수 순으로 정렬한다. 스쿨존 회피 경로는
    # 점수와 무관하게 안심경로이므로 순서를 여기서 다시 확정한다.
    recommended_id = (
        alternative_route.id if alternative_route is not None else shortest_route.id
    )
    candidates = _order_candidates(candidates, recommended_id, shortest_route.id)
    for candidate in candidates:
        if candidate.id == recommended_id and alternative_route is not None:
            candidate.is_schoolzone_avoid = alternative_kind == "schoolzone"
            candidate.waypoints = waypoints

    recommended = candidates[0] if candidates else None
    fastest = next(
        (item for item in candidates if item.id == shortest_route.id),
        recommended,
    )

    response = RouteRecommendResponse(
        recommended_route_id=recommended.id if recommended else None,
        fastest_route_id=fastest.id if fastest else None,
        alternative_kind=alternative_kind,
        show_safety_score=show_safety_score,
        shortest_route_note=shortest_route_note,
        detour_waypoint_count=len(waypoints),
        tmap_call_count=tmap_call_count,
        buffer_m=buffer_m,
        raw_candidate_count=raw_candidate_count,
        deduplicated_candidate_count=len(final_routes),
        eligible_candidate_count=len(candidates),
        candidate_count=len(candidates),
        option_errors=errors,
        option_diagnostics=option_diagnostics,
        processing_time_ms=round((time.perf_counter() - request_started) * 1000, 1),
        candidates=candidates,
    )
    if len(cache) >= _ROUTE_CACHE_MAX_ENTRIES:
        cache.pop(next(iter(cache)))
    cache[cache_key] = (now, response)
    return response


@router.get("/bumps/nearby", response_model=NearbyBumpsResponse)
async def nearby_bumps(
    request: Request,
    lat: float = Query(..., ge=-90, le=90),
    lon: float = Query(..., ge=-180, le=180),
    radius_m: float = Query(300, gt=0, le=5000),
) -> NearbyBumpsResponse:
    repository = _repository(request)
    matches = repository.nearby(lat, lon, radius_m)
    return NearbyBumpsResponse(
        count=len(matches),
        bumps=[to_bump_match(item) for item in matches],
    )
