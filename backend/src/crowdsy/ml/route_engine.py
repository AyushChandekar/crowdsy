"""A* pathfinding engine for safe-route computation.

Supports two preferences (per SRS):
    - **nearest** : minimise geographic distance only.
    - **safest**  : minimise a multi-objective cost function
      ``Cost = w1 * distance + w2 * density_risk + w3 * weather_risk``.

The search operates on a regular lat/lon grid whose cell size defaults to
100 m (``GRID_SIZE_METERS``).  Eight-directional movement is allowed.
"""

from __future__ import annotations

import heapq
import logging
import math
from dataclasses import dataclass, field
from typing import Any, Callable, Literal, Optional

from crowdsy.config import settings

logger = logging.getLogger(__name__)

# Earth radius in metres (WGS-84 mean).
_EARTH_RADIUS_M = 6_371_000.0

# Precomputed sqrt(2) for diagonal cost.
_SQRT2 = math.sqrt(2.0)

# Eight directions: (row_delta, col_delta, distance_multiplier).
_DIRECTIONS = [
    (-1, 0, 1.0),
    (1, 0, 1.0),
    (0, -1, 1.0),
    (0, 1, 1.0),
    (-1, -1, _SQRT2),
    (-1, 1, _SQRT2),
    (1, -1, _SQRT2),
    (1, 1, _SQRT2),
]


@dataclass(order=True)
class _Node:
    """Priority-queue entry for A*."""

    f: float
    g: float = field(compare=False)
    row: int = field(compare=False)
    col: int = field(compare=False)


class RouteEngine:
    """Compute safe pedestrian routes on a crowd-density grid.

    Parameters
    ----------
    grid_size:
        Edge length (in metres) of one grid cell.  Defaults to the value
        in ``settings.GRID_SIZE_METERS`` (100 m).
    """

    def __init__(self, grid_size: float | None = None) -> None:
        self.grid_size: float = grid_size or settings.GRID_SIZE_METERS

    # ── Public API ──────────────────────────────────────────────────────

    def compute_route(
        self,
        origin: tuple[float, float],
        destination: tuple[float, float],
        crowd_tiles: list[dict[str, Any]],
        weather_data: dict[str, Any] | None = None,
        preference: Literal["nearest", "safest"] = "safest",
    ) -> dict:
        """Plan a route from *origin* to *destination*.

        Parameters
        ----------
        origin / destination:
            ``(lat, lon)`` tuples.
        crowd_tiles:
            List of tile dicts, each containing at least ``lat``, ``lon``,
            and ``densityValue``.  Optionally ``densityLevel``.
        weather_data:
            Dict with optional keys ``rainfall``, ``temperature``,
            ``humidity``, ``aqi``, ``uv_index``.
        preference:
            ``"nearest"`` (distance only) or ``"safest"`` (multi-objective).

        Returns
        -------
        Dict with keys ``route`` (list of ``{"lat": ..., "lon": ...}``),
        ``total_distance`` (metres), ``total_cost``, ``preference``.
        """
        if weather_data is None:
            weather_data = {}

        weights = {
            "distance": settings.ROUTE_WEIGHT_DISTANCE,
            "density": settings.ROUTE_WEIGHT_DENSITY,
            "weather": settings.ROUTE_WEIGHT_WEATHER,
        }

        # 1. Build grid
        grid, bounds, rows, cols = self._build_grid(
            crowd_tiles, origin, destination
        )

        # 2. Map origin/destination to grid cells
        start = self._latlon_to_cell(origin[0], origin[1], bounds, rows, cols)
        goal = self._latlon_to_cell(
            destination[0], destination[1], bounds, rows, cols
        )

        # 3. Define per-cell cost function
        def cost_func(r: int, c: int, dist_mult: float) -> float:
            return self._calculate_cell_cost(
                grid[r][c], weather_data, preference, weights, dist_mult
            )

        # 4. Run A*
        path_cells = self._astar(start, goal, grid, cost_func, rows, cols)

        # 5. Convert cell path back to lat/lon waypoints
        route: list[dict[str, float]] = []
        total_distance = 0.0
        total_cost = 0.0
        prev_ll: tuple[float, float] | None = None

        for r, c in path_cells:
            lat, lon = self._cell_to_latlon(r, c, bounds, rows, cols)
            route.append({"lat": lat, "lon": lon})
            if prev_ll is not None:
                total_distance += self._haversine(
                    prev_ll[0], prev_ll[1], lat, lon
                )
            prev_ll = (lat, lon)
            total_cost += cost_func(r, c, 1.0)

        return {
            "route": route,
            "total_distance": round(total_distance, 2),
            "total_cost": round(total_cost, 4),
            "preference": preference,
        }

    # ── A* implementation ───────────────────────────────────────────────

    def _astar(
        self,
        start: tuple[int, int],
        goal: tuple[int, int],
        grid: list[list[dict]],
        cost_func: Callable[[int, int, float], float],
        rows: int,
        cols: int,
    ) -> list[tuple[int, int]]:
        """A* search on the grid with a Haversine-based heuristic.

        Returns
        -------
        Ordered list of ``(row, col)`` cells from *start* to *goal*
        (inclusive).
        """
        open_set: list[_Node] = []
        sr, sc = start
        gr, gc = goal

        h0 = self._grid_heuristic(sr, sc, gr, gc)
        heapq.heappush(open_set, _Node(f=h0, g=0.0, row=sr, col=sc))

        came_from: dict[tuple[int, int], tuple[int, int] | None] = {start: None}
        g_score: dict[tuple[int, int], float] = {start: 0.0}

        while open_set:
            current = heapq.heappop(open_set)
            cr, cc = current.row, current.col

            if (cr, cc) == goal:
                return self._reconstruct(came_from, goal)

            for dr, dc, dist_mult in _DIRECTIONS:
                nr, nc = cr + dr, cc + dc
                if not (0 <= nr < rows and 0 <= nc < cols):
                    continue

                move_cost = cost_func(nr, nc, dist_mult)
                tentative_g = g_score[(cr, cc)] + move_cost

                if tentative_g < g_score.get((nr, nc), math.inf):
                    g_score[(nr, nc)] = tentative_g
                    h = self._grid_heuristic(nr, nc, gr, gc)
                    came_from[(nr, nc)] = (cr, cc)
                    heapq.heappush(
                        open_set,
                        _Node(f=tentative_g + h, g=tentative_g, row=nr, col=nc),
                    )

        # If no path found, return direct line (fallback).
        logger.warning("A* found no path; returning direct start-goal line.")
        return [start, goal]

    @staticmethod
    def _reconstruct(
        came_from: dict[tuple[int, int], tuple[int, int] | None],
        goal: tuple[int, int],
    ) -> list[tuple[int, int]]:
        path: list[tuple[int, int]] = []
        node: tuple[int, int] | None = goal
        while node is not None:
            path.append(node)
            node = came_from[node]
        path.reverse()
        return path

    @staticmethod
    def _grid_heuristic(r1: int, c1: int, r2: int, c2: int) -> float:
        """Chebyshev distance (consistent with 8-dir movement)."""
        dr = abs(r1 - r2)
        dc = abs(c1 - c2)
        return max(dr, dc) + (_SQRT2 - 1.0) * min(dr, dc)

    # ── Grid construction ───────────────────────────────────────────────

    def _build_grid(
        self,
        tiles: list[dict[str, Any]],
        origin: tuple[float, float],
        destination: tuple[float, float],
    ) -> tuple[list[list[dict]], dict, int, int]:
        """Build a 2-D grid of cells that covers *origin*, *destination*,
        and all *tiles*.

        Returns
        -------
        (grid, bounds, rows, cols)
        """
        all_lats = [t["lat"] for t in tiles] + [origin[0], destination[0]]
        all_lons = [t["lon"] for t in tiles] + [origin[1], destination[1]]

        min_lat = min(all_lats)
        max_lat = max(all_lats)
        min_lon = min(all_lons)
        max_lon = max(all_lons)

        # Add a one-cell margin around the bounding box.
        lat_step = self.grid_size / 111_320.0  # ~metres per degree lat
        mid_lat = (min_lat + max_lat) / 2.0
        lon_step = self.grid_size / (111_320.0 * math.cos(math.radians(mid_lat)))

        min_lat -= lat_step
        max_lat += lat_step
        min_lon -= lon_step
        max_lon += lon_step

        rows = max(int(math.ceil((max_lat - min_lat) / lat_step)), 1)
        cols = max(int(math.ceil((max_lon - min_lon) / lon_step)), 1)

        # Cap to keep performance sane (200x200 target).
        rows = min(rows, 200)
        cols = min(cols, 200)

        bounds = {
            "min_lat": min_lat,
            "max_lat": max_lat,
            "min_lon": min_lon,
            "max_lon": max_lon,
            "lat_step": lat_step,
            "lon_step": lon_step,
        }

        # Initialise empty grid.
        grid: list[list[dict]] = [
            [{"density": 0.0, "level": "LOW"} for _ in range(cols)]
            for _ in range(rows)
        ]

        # Stamp tile densities onto grid cells.
        for tile in tiles:
            r, c = self._latlon_to_cell(
                tile["lat"], tile["lon"], bounds, rows, cols
            )
            grid[r][c]["density"] = tile.get("densityValue", 0.0)
            grid[r][c]["level"] = tile.get("densityLevel", "LOW")

        return grid, bounds, rows, cols

    # ── Coordinate helpers ──────────────────────────────────────────────

    @staticmethod
    def _latlon_to_cell(
        lat: float, lon: float, bounds: dict, rows: int, cols: int
    ) -> tuple[int, int]:
        r = int((lat - bounds["min_lat"]) / bounds["lat_step"])
        c = int((lon - bounds["min_lon"]) / bounds["lon_step"])
        r = max(0, min(r, rows - 1))
        c = max(0, min(c, cols - 1))
        return r, c

    @staticmethod
    def _cell_to_latlon(
        r: int, c: int, bounds: dict, rows: int, cols: int
    ) -> tuple[float, float]:
        lat = bounds["min_lat"] + (r + 0.5) * bounds["lat_step"]
        lon = bounds["min_lon"] + (c + 0.5) * bounds["lon_step"]
        return lat, lon

    def _get_neighbors(
        self, node: tuple[int, int], grid: list[list[dict]]
    ) -> list[tuple[int, int, float]]:
        """Return 8-directional neighbours of *node* with distance multipliers."""
        rows = len(grid)
        cols = len(grid[0]) if rows else 0
        r, c = node
        result: list[tuple[int, int, float]] = []
        for dr, dc, dm in _DIRECTIONS:
            nr, nc = r + dr, c + dc
            if 0 <= nr < rows and 0 <= nc < cols:
                result.append((nr, nc, dm))
        return result

    # ── Cost function ───────────────────────────────────────────────────

    def _calculate_cell_cost(
        self,
        tile: dict,
        weather: dict[str, Any],
        preference: str,
        weights: dict[str, float],
        dist_multiplier: float = 1.0,
    ) -> float:
        """Compute the traversal cost for one cell.

        For ``"nearest"`` preference the cost is pure distance.
        For ``"safest"`` the cost is the weighted combination
        ``w1 * distance + w2 * density_risk + w3 * weather_risk``.
        """
        distance_cost = self.grid_size * dist_multiplier

        if preference == "nearest":
            return distance_cost

        # Density risk: normalise to [0, 1] range using high threshold.
        density = tile.get("density", 0.0)
        density_risk = min(density / max(settings.DENSITY_THRESHOLD_HIGH, 1e-9), 1.0)

        # Weather risk: composite of available environmental factors.
        weather_risk = self._weather_risk_score(weather)

        cost = (
            weights["distance"] * distance_cost
            + weights["density"] * density_risk * self.grid_size
            + weights["weather"] * weather_risk * self.grid_size
        )
        return cost

    @staticmethod
    def _weather_risk_score(weather: dict[str, Any]) -> float:
        """Derive a 0-1 risk score from weather data.

        Factors (each normalised to 0-1, then averaged):
            - rainfall (mm/h): 0 at 0, 1 at >= 50
            - temperature (C): risk if < 5 or > 40
            - humidity (%): risk if > 85
            - AQI: 0 at 0, 1 at >= 300
            - UV index: 0 at 0, 1 at >= 11
        """
        scores: list[float] = []

        rain = weather.get("rainfall")
        if rain is not None:
            scores.append(min(float(rain) / 50.0, 1.0))

        temp = weather.get("temperature")
        if temp is not None:
            t = float(temp)
            if t < 5:
                scores.append(min((5 - t) / 15.0, 1.0))
            elif t > 40:
                scores.append(min((t - 40) / 10.0, 1.0))
            else:
                scores.append(0.0)

        hum = weather.get("humidity")
        if hum is not None:
            h = float(hum)
            scores.append(max(0.0, min((h - 85) / 15.0, 1.0)) if h > 85 else 0.0)

        aqi = weather.get("aqi")
        if aqi is not None:
            scores.append(min(float(aqi) / 300.0, 1.0))

        uv = weather.get("uv_index")
        if uv is not None:
            scores.append(min(float(uv) / 11.0, 1.0))

        if not scores:
            return 0.0
        return sum(scores) / len(scores)

    # ── Haversine ───────────────────────────────────────────────────────

    @staticmethod
    def _haversine(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
        """Great-circle distance in metres between two GPS points."""
        phi1 = math.radians(lat1)
        phi2 = math.radians(lat2)
        dphi = math.radians(lat2 - lat1)
        dlam = math.radians(lon2 - lon1)

        a = (
            math.sin(dphi / 2.0) ** 2
            + math.cos(phi1) * math.cos(phi2) * math.sin(dlam / 2.0) ** 2
        )
        return _EARTH_RADIUS_M * 2.0 * math.atan2(math.sqrt(a), math.sqrt(1.0 - a))
