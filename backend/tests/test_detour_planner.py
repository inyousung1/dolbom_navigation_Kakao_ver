import unittest

from app.models.schemas import RouteSummary
from app.services.detour_planner import (
    RouteEvaluation,
    penalty_clusters,
    plan_detour,
    waypoints_for_cluster,
)
from app.services.geo import haversine_m
from app.services.speed_bump_repository import MatchedBump, SpeedBump
from app.services.tmap_client import TmapRoute


def _bump(bump_id: int, lat: float, lon: float, impact: float = 1.0) -> SpeedBump:
    return SpeedBump(
        id=bump_id,
        province="서울특별시",
        district="중구",
        road_name="테스트로",
        address="테스트로 1",
        bump_type="원호형",
        height_cm=10.0,
        width_cm=360.0,
        lat=lat,
        lon=lon,
        continuous_yn="N",
        separated_sidewalk_yn="N",
        density_count=1,
        slope_degree=0.0,
        impact_score=impact,
        meter_penalty=0.0,
    )


def _match(bump: SpeedBump, along_m: float) -> MatchedBump:
    return MatchedBump(
        bump=bump,
        distance_from_route_m=3.0,
        distance_along_route_m=along_m,
    )


def _route(polyline, time_s=600.0, distance_m=1000.0) -> TmapRoute:
    return TmapRoute(
        search_option=0,
        summary=RouteSummary(total_distance_m=distance_m, total_time_s=time_s),
        polyline=polyline,
        raw_feature_count=1,
    )


# 서울 도심을 동쪽으로 가로지르는 직선 경로
STRAIGHT_LINE = [(37.5000, 127.0000 + 0.001 * i) for i in range(40)]


class PenaltyClusterTest(unittest.TestCase):
    def test_groups_nearby_bumps_into_one_cluster(self):
        matches = [
            _match(_bump(1, 37.5, 127.001), 100.0),
            _match(_bump(2, 37.5, 127.0011), 150.0),
            _match(_bump(3, 37.5, 127.0012), 190.0),
        ]

        clusters = penalty_clusters(matches, STRAIGHT_LINE)

        self.assertEqual(len(clusters), 1)
        self.assertEqual(clusters[0].bump_count, 3)
        self.assertAlmostEqual(clusters[0].center_m, 145.0)

    def test_splits_when_gap_exceeds_threshold(self):
        matches = [
            _match(_bump(1, 37.5, 127.001), 100.0),
            _match(_bump(2, 37.5, 127.004), 500.0),
        ]

        clusters = penalty_clusters(matches, STRAIGHT_LINE)

        self.assertEqual(len(clusters), 2)

    def test_sorted_by_penalty_descending(self):
        matches = [
            _match(_bump(1, 37.5, 127.001, impact=1.0), 100.0),
            _match(_bump(2, 37.5, 127.004, impact=5.0), 800.0),
        ]

        clusters = penalty_clusters(matches, STRAIGHT_LINE)

        self.assertGreater(clusters[0].penalty, clusters[1].penalty)

    def test_ignores_zero_penalty_clusters(self):
        matches = [_match(_bump(1, 37.5, 127.001, impact=0.0), 100.0)]

        self.assertEqual(penalty_clusters(matches, STRAIGHT_LINE), [])


class WaypointGenerationTest(unittest.TestCase):
    def test_generates_two_sides_per_offset(self):
        waypoints = waypoints_for_cluster(STRAIGHT_LINE, 500.0, (300.0, 600.0))

        self.assertEqual(len(waypoints), 4)

    def test_offsets_are_perpendicular_to_travel_direction(self):
        # 동쪽으로 향하는 직선이므로 법선은 남북 방향이다.
        waypoints = waypoints_for_cluster(STRAIGHT_LINE, 500.0, (300.0,))

        for lat, lon in waypoints:
            self.assertAlmostEqual(lon, 127.0 + 0.001 * 5, places=2)
        latitudes = sorted(lat for lat, _ in waypoints)
        self.assertLess(latitudes[0], 37.5)
        self.assertGreater(latitudes[1], 37.5)

    def test_offset_distance_matches_request(self):
        waypoints = waypoints_for_cluster(STRAIGHT_LINE, 500.0, (300.0,))
        center = (37.5000, 127.0 + 0.001 * 5)

        for waypoint in waypoints:
            self.assertAlmostEqual(haversine_m(center, waypoint), 300.0, delta=15.0)

    def test_handles_long_straight_segments(self):
        # 꼭짓점이 두 개뿐이라 보간하지 않으면 진행방향 벡터가 0이 된다.
        sparse = [(37.5, 127.0), (37.5, 127.05)]

        self.assertEqual(len(waypoints_for_cluster(sparse, 2000.0, (300.0,))), 2)


class PlanDetourTest(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self.base_route = _route(STRAIGHT_LINE, time_s=600.0)
        self.base_matches = [_match(_bump(1, 37.5, 127.005), 500.0)]
        self.base_evaluation = RouteEvaluation(score=90.0, matches=self.base_matches)

    async def test_adopts_improved_route(self):
        better = _route(STRAIGHT_LINE, time_s=620.0)
        calls = []

        async def fetch_route(pass_list):
            calls.append(list(pass_list))
            return better

        plan = await plan_detour(
            fetch_route=fetch_route,
            evaluate=lambda route: RouteEvaluation(score=95.0, matches=[]),
            base_route=self.base_route,
            base_evaluation=self.base_evaluation,
            offsets_m=(300.0,),
            max_rounds=1,
            max_time_over_ratio=0.15,
        )

        self.assertTrue(plan.found)
        self.assertEqual(plan.score, 95.0)
        self.assertEqual(len(plan.waypoints), 1)
        self.assertEqual(len(calls), 2)  # 좌/우 두 후보를 병렬 호출

    async def test_rejects_route_that_does_not_improve(self):
        async def fetch_route(pass_list):
            return _route(STRAIGHT_LINE, time_s=610.0)

        plan = await plan_detour(
            fetch_route=fetch_route,
            evaluate=lambda route: RouteEvaluation(score=90.0, matches=[]),
            base_route=self.base_route,
            base_evaluation=self.base_evaluation,
            offsets_m=(300.0,),
            max_rounds=1,
            max_time_over_ratio=0.15,
        )

        self.assertFalse(plan.found)
        self.assertIsNone(plan.route)

    async def test_rejects_route_over_time_limit(self):
        async def fetch_route(pass_list):
            return _route(STRAIGHT_LINE, time_s=900.0)  # +50%

        plan = await plan_detour(
            fetch_route=fetch_route,
            evaluate=lambda route: RouteEvaluation(score=99.0, matches=[]),
            base_route=self.base_route,
            base_evaluation=self.base_evaluation,
            offsets_m=(300.0,),
            max_rounds=1,
            max_time_over_ratio=0.15,
        )

        self.assertFalse(plan.found)

    async def test_survives_failed_requests(self):
        async def fetch_route(pass_list):
            raise RuntimeError("TMAP down")

        plan = await plan_detour(
            fetch_route=fetch_route,
            evaluate=lambda route: RouteEvaluation(score=99.0, matches=[]),
            base_route=self.base_route,
            base_evaluation=self.base_evaluation,
            offsets_m=(300.0,),
            max_rounds=1,
            max_time_over_ratio=0.15,
        )

        self.assertFalse(plan.found)

    async def test_stops_when_no_penalty_clusters_remain(self):
        async def fetch_route(pass_list):
            raise AssertionError("should not be called")

        plan = await plan_detour(
            fetch_route=fetch_route,
            evaluate=lambda route: RouteEvaluation(score=100.0, matches=[]),
            base_route=self.base_route,
            base_evaluation=RouteEvaluation(score=100.0, matches=[]),
            offsets_m=(300.0,),
            max_rounds=2,
            max_time_over_ratio=0.15,
        )

        self.assertFalse(plan.found)
        self.assertEqual(plan.tmap_calls, 0)

    async def test_never_exceeds_tmap_waypoint_limit(self):
        # 매 라운드 개선되는 상황에서도 경유지가 5개를 넘지 않아야 한다.
        scores = iter(range(91, 200))

        async def fetch_route(pass_list):
            self.assertLessEqual(len(pass_list), 5)
            return _route(STRAIGHT_LINE, time_s=610.0)

        far_apart = [
            _match(_bump(index, 37.5, 127.0 + 0.005 * index), 500.0 * index)
            for index in range(1, 9)
        ]
        plan = await plan_detour(
            fetch_route=fetch_route,
            evaluate=lambda route: RouteEvaluation(
                score=float(next(scores)), matches=far_apart
            ),
            base_route=self.base_route,
            base_evaluation=RouteEvaluation(score=90.0, matches=far_apart),
            offsets_m=(300.0,),
            max_rounds=8,
            max_time_over_ratio=0.15,
        )

        self.assertLessEqual(len(plan.waypoints), 5)


if __name__ == "__main__":
    unittest.main()
