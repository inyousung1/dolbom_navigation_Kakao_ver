from functools import lru_cache
import os
from pathlib import Path
from typing import List, Optional

from dotenv import load_dotenv


load_dotenv()


class Settings:
    def __init__(self) -> None:
        self.tmap_app_key = os.getenv("TMAP_APP_KEY", "").strip()
        self.tmap_route_api_url = os.getenv(
            "TMAP_ROUTE_API_URL", "https://apis.openapi.sk.com/tmap/routes"
        ).strip()
        self.elevation_api_url = os.getenv(
            "ELEVATION_API_URL",
            "https://api.open-elevation.com/api/v1/lookup",
        ).strip()
        self.elevation_api_enabled = self._parse_bool(
            os.getenv("ELEVATION_API_ENABLED", "true")
        )
        self.elevation_sample_offset_m = float(
            os.getenv("ELEVATION_SAMPLE_OFFSET_M", "20")
        )
        self.speed_bump_csv_path = Path(
            os.getenv(
                "SPEED_BUMP_CSV_PATH",
                r"E:\전국방지턱\전국_방지턱_좌표검증완료_유형수정본.csv",
            )
        )
        self.default_route_buffer_m = float(os.getenv("DEFAULT_ROUTE_BUFFER_M", "10"))
        self.default_min_alert_impact_score = float(
            os.getenv("DEFAULT_MIN_ALERT_IMPACT_SCORE", "0.75")
        )
        self.default_alert_distances_m = self._parse_int_list(
            os.getenv("DEFAULT_ALERT_DISTANCES_M", "300,100")
        )
        self.enable_api_docs = self._parse_bool(
            os.getenv("ENABLE_API_DOCS", "true")
        )

        # 경로 2종만 호출한다. 최단경로와 스쿨존 회피 경로.
        self.shortest_search_option = int(os.getenv("SHORTEST_SEARCH_OPTION", "0"))
        self.schoolzone_search_option = int(os.getenv("SCHOOLZONE_SEARCH_OPTION", "19"))

        # 스쿨존 회피 경로는 안심점수와 무관하게 채택한다. 방지턱 데이터 품질이 낮아
        # 안심점수보다 스쿨존 회피 여부가 더 신뢰할 만하다는 판단.
        # 시간 상한을 두고 싶으면 SCHOOLZONE_MAX_TIME_OVER_RATIO를 설정한다(예: 0.25).
        self.schoolzone_max_time_over_ratio = self._parse_optional_float(
            os.getenv("SCHOOLZONE_MAX_TIME_OVER_RATIO", "")
        )

        # 최단경로와 스쿨존 회피 경로가 같을 때만 경유지 우회를 시도한다.
        self.detour_offsets_m = self._parse_float_list(
            os.getenv("DETOUR_OFFSETS_M", "300,600")
        )
        self.detour_max_rounds = int(os.getenv("DETOUR_MAX_ROUNDS", "2"))
        self.detour_max_time_over_ratio = float(
            os.getenv("DETOUR_MAX_TIME_OVER_RATIO", "0.15")
        )

    @staticmethod
    def _parse_optional_float(value: str) -> Optional[float]:
        value = value.strip()
        if not value:
            return None
        try:
            return float(value)
        except ValueError:
            return None

    @staticmethod
    def _parse_float_list(value: str) -> List[float]:
        parsed: List[float] = []
        for item in value.split(","):
            item = item.strip()
            if item:
                try:
                    parsed.append(float(item))
                except ValueError:
                    continue
        return parsed or [300.0, 600.0]

    @staticmethod
    def _parse_int_list(value: str) -> List[int]:
        parsed: List[int] = []
        for item in value.split(","):
            item = item.strip()
            if item:
                parsed.append(int(item))
        return parsed or [300, 100]

    @staticmethod
    def _parse_bool(value: str) -> bool:
        return value.strip().lower() in {"1", "true", "yes", "on"}


@lru_cache(maxsize=1)
def get_settings() -> Settings:
    return Settings()
