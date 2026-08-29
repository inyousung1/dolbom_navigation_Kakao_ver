import unittest

from app.models.schemas import Coordinate, RouteRecommendRequest


class RouteRecommendRequestTest(unittest.TestCase):
    def test_defaults_to_shortest_and_schoolzone_options(self):
        request = RouteRecommendRequest(
            origin=Coordinate(lat=37.0, lon=127.0),
            destination=Coordinate(lat=37.1, lon=127.1),
        )

        self.assertEqual(request.search_options, [0, 19])

    def test_detour_is_enabled_by_default(self):
        request = RouteRecommendRequest(
            origin=Coordinate(lat=37.0, lon=127.0),
            destination=Coordinate(lat=37.1, lon=127.1),
        )

        self.assertTrue(request.enable_detour)


if __name__ == "__main__":
    unittest.main()
