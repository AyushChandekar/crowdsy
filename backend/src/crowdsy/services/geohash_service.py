"""Spatial grid service built on geohash encoding.

Provides geohash-based tile operations for the Crowdsy crowd-density
system: GPS-to-tile conversion, tile bounds, neighbour lookup, density
calculation, and density classification.
"""

from __future__ import annotations

import math
from typing import Literal

import geohash as pgh  # python-geohash

from crowdsy.config import settings

# ── Type aliases ────────────────────────────────────────────────────────────
DensityLevel = Literal["GREEN", "YELLOW", "RED"]

# Base-32 alphabet used by standard geohash encoding.
_BASE32 = "0123456789bcdefghjkmnpqrstuvwxyz"

# Pre-computed neighbor direction map (used by python-geohash internally
# but we expose our own helper for the 8 surrounding tiles).


# ── Encoding / Decoding ────────────────────────────────────────────────────


def lat_lon_to_tile_id(lat: float, lon: float, precision: int = 7) -> str:
    """Convert a GPS coordinate to a geohash tile ID.

    Parameters
    ----------
    lat : float
        Latitude in degrees (-90 to 90).
    lon : float
        Longitude in degrees (-180 to 180).
    precision : int
        Geohash character length (default 7 -- ~153 m x 153 m cells).

    Returns
    -------
    str
        Geohash string of the requested precision.
    """
    return pgh.encode(lat, lon, precision=precision)


def tile_id_to_lat_lon(tile_id: str) -> tuple[float, float]:
    """Decode a geohash tile ID to its centre ``(lat, lon)``.

    Returns
    -------
    tuple[float, float]
        ``(latitude, longitude)`` of the tile centre.
    """
    lat, lon = pgh.decode(tile_id)
    return float(lat), float(lon)


def get_tile_bounds(tile_id: str) -> dict[str, float]:
    """Return the bounding box of a geohash tile.

    Returns
    -------
    dict with keys ``min_lat``, ``max_lat``, ``min_lon``, ``max_lon``.
    """
    bbox = pgh.bbox(tile_id)
    return {
        "min_lat": bbox["s"],
        "max_lat": bbox["n"],
        "min_lon": bbox["w"],
        "max_lon": bbox["e"],
    }


# ── Neighbour lookup ───────────────────────────────────────────────────────


def get_neighboring_tiles(tile_id: str) -> list[str]:
    """Return the 8 surrounding geohash tile IDs.

    The order is: N, NE, E, SE, S, SW, W, NW.
    """
    n = pgh.neighbors(tile_id)
    # python-geohash.neighbors() returns a list of the 8 neighbors
    # in order: [N, NE, E, SE, S, SW, W, NW].
    # Some versions return a dict; handle both forms.
    if isinstance(n, dict):
        # Keys follow compass directions.
        order = ["n", "ne", "e", "se", "s", "sw", "w", "nw"]
        # If the dict does not have diagonal keys, compute them.
        result: list[str] = []
        if "ne" in n:
            for d in order:
                result.append(n[d])
        else:
            # Only cardinal directions available -- derive diagonals.
            result = [
                n.get("n", ""),
                _diagonal(tile_id, "n", "e"),
                n.get("e", ""),
                _diagonal(tile_id, "s", "e"),
                n.get("s", ""),
                _diagonal(tile_id, "s", "w"),
                n.get("w", ""),
                _diagonal(tile_id, "n", "w"),
            ]
        return result

    # List form -- already in correct order.
    return list(n)


def _diagonal(tile_id: str, lat_dir: str, lon_dir: str) -> str:
    """Compute a diagonal neighbour by stepping first lat, then lon."""
    mid = pgh.neighbors(tile_id)
    if isinstance(mid, dict):
        intermediate = mid[lat_dir]
    else:
        # Determine index based on direction.
        _dir_idx = {"n": 0, "e": 2, "s": 4, "w": 6}
        intermediate = mid[_dir_idx[lat_dir]]
    nbrs2 = pgh.neighbors(intermediate)
    if isinstance(nbrs2, dict):
        return nbrs2[lon_dir]
    _dir_idx2 = {"n": 0, "e": 2, "s": 4, "w": 6}
    return nbrs2[_dir_idx2[lon_dir]]


# ── Density calculation ────────────────────────────────────────────────────


def calculate_density(
    user_count: int,
    opencv_count: int = 0,
    area: float | None = None,
) -> float:
    """Calculate crowd density as persons per square metre.

    Formula::

        D = (N_gps + C_opencv) / A

    Parameters
    ----------
    user_count:
        Number of GPS-reporting users in the tile.
    opencv_count:
        Additional count from OpenCV-based detection.
    area:
        Tile area in square metres.  Defaults to ``settings.TILE_AREA``
        (10 000 m^2 for a 100 m x 100 m cell).

    Returns
    -------
    float
        Density value (persons / m^2).
    """
    if area is None:
        area = settings.TILE_AREA
    if area <= 0:
        raise ValueError("area must be positive")
    return (user_count + opencv_count) / area


def classify_density(
    density: float,
    low_threshold: float | None = None,
    high_threshold: float | None = None,
) -> DensityLevel:
    """Classify a density value into GREEN / YELLOW / RED.

    Parameters
    ----------
    density:
        Persons per square metre.
    low_threshold:
        Below this value the zone is GREEN.  Defaults to
        ``settings.DENSITY_THRESHOLD_LOW`` (0.5).
    high_threshold:
        At or above this value the zone is RED.  Defaults to
        ``settings.DENSITY_THRESHOLD_HIGH`` (2.0).

    Returns
    -------
    ``"GREEN"``, ``"YELLOW"``, or ``"RED"``.
    """
    if low_threshold is None:
        low_threshold = settings.DENSITY_THRESHOLD_LOW
    if high_threshold is None:
        high_threshold = settings.DENSITY_THRESHOLD_HIGH

    if density < low_threshold:
        return "GREEN"
    elif density >= high_threshold:
        return "RED"
    else:
        return "YELLOW"


# ── Tile enumeration within bounds ─────────────────────────────────────────


def get_tiles_in_bounds(
    min_lat: float,
    min_lon: float,
    max_lat: float,
    max_lon: float,
    precision: int = 7,
) -> list[str]:
    """Return all geohash tile IDs whose centres fall within the given bbox.

    The approach:
    1. Estimate the lat/lon step size for the requested precision.
    2. Walk the bounding box in those steps.
    3. Encode each sample point and collect unique geohashes.

    Parameters
    ----------
    min_lat, min_lon, max_lat, max_lon:
        Bounding box in degrees.
    precision:
        Geohash character length.

    Returns
    -------
    Deduplicated list of geohash strings covering the bounding box.
    """
    # Approximate cell dimensions for each precision level (degrees).
    # These are rough -- good enough for enumeration step size.
    _lat_err = [45.0, 5.625, 0.703125, 0.0878906, 0.0109863,
                0.00137329, 0.000171661, 0.0000214577, 0.00000268221,
                3.35276e-7, 4.19095e-8, 5.23869e-9]
    _lon_err = [90.0, 11.25, 1.40625, 0.175781, 0.0219727,
                0.00274658, 0.000343323, 0.0000429153, 0.00000536442,
                6.70552e-7, 8.38190e-8, 1.04774e-8]

    idx = min(precision, len(_lat_err) - 1)
    lat_step = _lat_err[idx] * 2  # full cell height
    lon_step = _lon_err[idx] * 2  # full cell width

    # Use half-step sampling to avoid missing tiles at boundaries.
    sample_step_lat = lat_step * 0.5
    sample_step_lon = lon_step * 0.5

    seen: set[str] = set()
    lat = min_lat
    while lat <= max_lat + sample_step_lat:
        lon = min_lon
        while lon <= max_lon + sample_step_lon:
            clamped_lat = max(-90.0, min(90.0, lat))
            clamped_lon = max(-180.0, min(180.0, lon))
            gh = pgh.encode(clamped_lat, clamped_lon, precision=precision)
            seen.add(gh)
            lon += sample_step_lon
        lat += sample_step_lat

    return sorted(seen)
