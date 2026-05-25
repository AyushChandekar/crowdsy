"""OpenCV-based crowd estimation using Haar cascades and HOG descriptors.

Detection pipeline (per SRS):
    1. Haar cascade  -- ``haarcascade_fullbody.xml``
    2. HOG person detector (``cv2.HOGDescriptor_getDefaultPeopleDetector``)
    3. Non-maximum suppression (overlap threshold 0.3)
    4. Minimum bounding-box filter -- width >= 50, height >= 100
    5. Merge both detector outputs and return unique person count.
"""

from __future__ import annotations

import logging
from pathlib import Path

import cv2
import numpy as np

logger = logging.getLogger(__name__)

# Minimum acceptable bounding-box dimensions (pixels).
MIN_BOX_WIDTH = 50
MIN_BOX_HEIGHT = 100


class CrowdDetector:
    """Estimate the number of people visible in an image."""

    def __init__(self) -> None:
        # ── Haar cascade for full-body detection ────────────────────────
        cascade_path = cv2.data.haarcascades + "haarcascade_fullbody.xml"  # type: ignore[attr-defined]
        self._haar_cascade = cv2.CascadeClassifier(cascade_path)
        if self._haar_cascade.empty():
            raise RuntimeError(
                f"Failed to load Haar cascade from {cascade_path}"
            )

        # ── HOG person detector ─────────────────────────────────────────
        self._hog = cv2.HOGDescriptor()
        self._hog.setSVMDetector(cv2.HOGDescriptor_getDefaultPeopleDetector())

        logger.info("CrowdDetector initialised (Haar + HOG)")

    # ── Public API ──────────────────────────────────────────────────────

    def detect_from_image(self, image_path: str) -> int:
        """Load an image from *image_path* and return the estimated person count."""
        image = cv2.imread(image_path)
        if image is None:
            raise FileNotFoundError(f"Cannot read image at {image_path}")
        return self._detect(image)

    def detect_from_bytes(self, image_bytes: bytes) -> int:
        """Decode a JPEG / PNG byte buffer and return the estimated person count."""
        buf = np.frombuffer(image_bytes, dtype=np.uint8)
        image = cv2.imdecode(buf, cv2.IMREAD_COLOR)
        if image is None:
            raise ValueError("Failed to decode image from bytes")
        return self._detect(image)

    # ── Core detection logic ────────────────────────────────────────────

    def _detect(self, image: np.ndarray) -> int:
        """Run Haar + HOG detectors, merge with NMS, and return count.

        Parameters
        ----------
        image:
            BGR image as a NumPy array (as returned by ``cv2.imread``).

        Returns
        -------
        Number of unique persons detected.
        """
        gray = cv2.cvtColor(image, cv2.COLOR_BGR2GRAY)

        # 1. Haar cascade detections
        haar_rects = self._haar_cascade.detectMultiScale(
            gray,
            scaleFactor=1.05,
            minNeighbors=3,
            minSize=(MIN_BOX_WIDTH, MIN_BOX_HEIGHT),
        )
        # haar_rects is either an ndarray of shape (N, 4) or an empty tuple
        haar_boxes = self._rects_to_boxes(haar_rects)

        # 2. HOG detections
        hog_rects, _weights = self._hog.detectMultiScale(
            image,
            winStride=(8, 8),
            padding=(4, 4),
            scale=1.05,
        )
        hog_boxes = self._rects_to_boxes(hog_rects)

        # 3. Merge all detections
        all_boxes = np.vstack([haar_boxes, hog_boxes]) if (len(haar_boxes) and len(hog_boxes)) else (
            haar_boxes if len(haar_boxes) else hog_boxes
        )

        if len(all_boxes) == 0:
            return 0

        # 4. Filter by minimum bounding-box size
        filtered: list[np.ndarray] = []
        for box in all_boxes:
            x1, y1, x2, y2 = box
            w = x2 - x1
            h = y2 - y1
            if w >= MIN_BOX_WIDTH and h >= MIN_BOX_HEIGHT:
                filtered.append(box)

        if not filtered:
            return 0

        boxes_arr = np.array(filtered)

        # 5. Non-maximum suppression
        final_boxes = self._non_max_suppression(boxes_arr, overlap_thresh=0.3)

        count = len(final_boxes)
        logger.debug(
            "Detected %d persons  (haar=%d  hog=%d  pre-NMS=%d)",
            count,
            len(haar_boxes),
            len(hog_boxes),
            len(boxes_arr),
        )
        return count

    # ── Helpers ─────────────────────────────────────────────────────────

    @staticmethod
    def _rects_to_boxes(rects) -> np.ndarray:
        """Convert (x, y, w, h) rectangles to (x1, y1, x2, y2) boxes."""
        if rects is None or len(rects) == 0:
            return np.empty((0, 4), dtype=np.int32)
        rects = np.array(rects, dtype=np.int32).reshape(-1, 4)
        boxes = np.empty_like(rects)
        boxes[:, 0] = rects[:, 0]              # x1
        boxes[:, 1] = rects[:, 1]              # y1
        boxes[:, 2] = rects[:, 0] + rects[:, 2]  # x2 = x + w
        boxes[:, 3] = rects[:, 1] + rects[:, 3]  # y2 = y + h
        return boxes

    @staticmethod
    def _non_max_suppression(
        boxes: np.ndarray,
        overlap_thresh: float = 0.3,
    ) -> np.ndarray:
        """Greedy non-maximum suppression.

        Parameters
        ----------
        boxes:
            Array of shape ``(N, 4)`` with columns ``(x1, y1, x2, y2)``.
        overlap_thresh:
            IoU threshold above which the lower-scored box is suppressed.

        Returns
        -------
        Filtered array of boxes.
        """
        if len(boxes) == 0:
            return boxes

        # Work with floats for division safety.
        boxes_f = boxes.astype(np.float64)
        x1 = boxes_f[:, 0]
        y1 = boxes_f[:, 1]
        x2 = boxes_f[:, 2]
        y2 = boxes_f[:, 3]

        areas = (x2 - x1 + 1) * (y2 - y1 + 1)
        # Sort by bottom-right y coordinate (standard NMS heuristic).
        order = np.argsort(y2)

        keep: list[int] = []
        while len(order) > 0:
            # Pick the last (largest y2) entry.
            i = order[-1]
            keep.append(i)

            # Compute IoU of this box against all remaining.
            xx1 = np.maximum(x1[i], x1[order[:-1]])
            yy1 = np.maximum(y1[i], y1[order[:-1]])
            xx2 = np.minimum(x2[i], x2[order[:-1]])
            yy2 = np.minimum(y2[i], y2[order[:-1]])

            w = np.maximum(0.0, xx2 - xx1 + 1)
            h = np.maximum(0.0, yy2 - yy1 + 1)

            intersection = w * h
            iou = intersection / (areas[i] + areas[order[:-1]] - intersection)

            # Keep boxes whose IoU with the picked box is below the threshold.
            remaining = np.where(iou <= overlap_thresh)[0]
            order = order[remaining]

        return boxes[keep]
