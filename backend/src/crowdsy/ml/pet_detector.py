"""PET (Point quEry Transformer) crowd estimation detector.

Replaces the previous OpenCV Haar/HOG detector with a transformer-based
point-detection model that predicts per-person (x, y) coordinates.

The model is loaded lazily on first use and kept in memory for subsequent
calls, matching the singleton pattern used by the rest of the ML service.
"""

from __future__ import annotations

import logging
from pathlib import Path
from typing import Optional

import cv2
import numpy as np

logger = logging.getLogger(__name__)


class PETCrowdDetector:
    """Estimate the number of people visible in an image using the PET model.

    Parameters
    ----------
    weights_path:
        Path to the ``.safetensors`` or ``.pth`` weights file.
    device:
        PyTorch device string (``"cpu"`` or ``"cuda"``).
    threshold:
        Confidence threshold for point detections (default 0.5).
    upper_bound:
        Max image side length for inference; -1 caps at 2560.
    """

    def __init__(
        self,
        weights_path: str | Path,
        device: str = "cpu",
        threshold: float = 0.5,
        upper_bound: int = -1,
    ) -> None:
        import torch

        self._weights_path = Path(weights_path)
        self._threshold = threshold
        self._upper_bound = upper_bound

        # Resolve device
        if device in ("gpu", "cuda") and not torch.cuda.is_available():
            logger.warning("CUDA not available, falling back to CPU")
            device = "cpu"
        self._device = torch.device(device)

        self._model = None  # lazy load

    # ── Lazy model loading ──────────────────────────────────────────────

    def _ensure_model(self):
        """Build and load the PET model on first use."""
        if self._model is not None:
            return

        import torch
        from safetensors.torch import load_file as load_safetensors

        # Build model via PET's build_model() with an args namespace
        from crowdsy.ml.pet.models import build_model

        args = _make_pet_args(
            device=str(self._device),
            threshold=self._threshold,
            resume=str(self._weights_path),
        )

        model, _ = build_model(args)
        model.to(self._device)
        model.eval()

        # Load weights
        if not self._weights_path.exists():
            raise FileNotFoundError(
                f"PET weights not found: {self._weights_path}"
            )

        if self._weights_path.suffix == ".safetensors":
            state_dict = load_safetensors(str(self._weights_path), device="cpu")
        else:
            checkpoint = torch.load(str(self._weights_path), map_location="cpu")
            if isinstance(checkpoint, dict) and "model" in checkpoint:
                state_dict = checkpoint["model"]
            else:
                state_dict = checkpoint

        model.load_state_dict(state_dict, strict=True)

        self._model = model
        logger.info(
            "PET model loaded from %s on device=%s",
            self._weights_path,
            self._device,
        )

    # ── Public API ──────────────────────────────────────────────────────

    def detect_from_bytes(self, image_bytes: bytes) -> int:
        """Decode a JPEG/PNG byte buffer and return the estimated person count."""
        count, _ = self.detect_with_points(image_bytes)
        return count

    def detect_with_points(
        self, image_bytes: bytes
    ) -> tuple[int, list[list[float]]]:
        """Decode a JPEG/PNG byte buffer and return (count, points_xy).

        Returns
        -------
        count : int
            Number of detected persons.
        points_xy : list[list[float]]
            List of [x, y] coordinates for each detected person.
        """
        buf = np.frombuffer(image_bytes, dtype=np.uint8)
        image = cv2.imdecode(buf, cv2.IMREAD_COLOR)
        if image is None:
            raise ValueError("Failed to decode image from bytes")
        return self._detect(image)

    def detect_from_image(self, image_path: str) -> int:
        """Load an image from *image_path* and return the estimated person count."""
        image = cv2.imread(image_path)
        if image is None:
            raise FileNotFoundError(f"Cannot read image at {image_path}")
        count, _ = self._detect(image)
        return count

    # ── Core detection logic ────────────────────────────────────────────

    def _detect(self, image_bgr: np.ndarray) -> tuple[int, list[list[float]]]:
        """Run PET inference on a BGR image and return (count, points_xy)."""
        import torch
        import torchvision.transforms as standard_transforms

        from crowdsy.ml.pet.util.misc import nested_tensor_from_tensor_list

        self._ensure_model()

        # Preprocessing
        frame_rgb = cv2.cvtColor(image_bgr, cv2.COLOR_BGR2RGB)
        resized_rgb, scale = self._resize_for_eval(frame_rgb)
        resized_h, resized_w = resized_rgb.shape[:2]

        # Transform to tensor
        transform = standard_transforms.Compose([
            standard_transforms.ToTensor(),
            standard_transforms.Normalize(
                mean=[0.485, 0.456, 0.406],
                std=[0.229, 0.224, 0.225],
            ),
        ])
        from PIL import Image

        img = Image.fromarray(resized_rgb)
        img_tensor = transform(img)
        samples = nested_tensor_from_tensor_list([img_tensor]).to(self._device)

        # Inference
        with torch.no_grad():
            outputs = self._model(samples, test=True)

        # Extract points
        outputs_points = outputs["pred_points"]
        if outputs_points.dim() == 3:
            outputs_points = outputs_points[0]
        pred_points = outputs_points.detach().cpu().numpy()

        if pred_points.size == 0:
            return 0, []

        img_h, img_w = samples.tensors.shape[-2:]

        # Scale from normalised to pixel coordinates
        pred_points[:, 0] *= float(img_h)
        pred_points[:, 1] *= float(img_w)

        # Clip to resized image bounds
        pred_points[:, 0] = np.clip(pred_points[:, 0], 0.0, float(resized_h - 1))
        pred_points[:, 1] = np.clip(pred_points[:, 1], 0.0, float(resized_w - 1))

        # Undo resize scaling
        if scale != 1.0:
            pred_points = pred_points / float(scale)

        # Clip to original image bounds
        orig_h, orig_w = image_bgr.shape[:2]
        pred_points[:, 0] = np.clip(pred_points[:, 0], 0.0, float(orig_h - 1))
        pred_points[:, 1] = np.clip(pred_points[:, 1], 0.0, float(orig_w - 1))

        # Convert from (row, col) → (x, y)
        points_xy = np.stack([pred_points[:, 1], pred_points[:, 0]], axis=1)
        count = int(points_xy.shape[0])

        # Normalized points for client-side drawing
        orig_h, orig_w = image_bgr.shape[:2]
        normalized_points = []
        for pt in points_xy:
            normalized_points.append([
                float(pt[0]) / float(orig_w),
                float(pt[1]) / float(orig_h)
            ])

        logger.debug("PET detected %d persons", count)

        # Save output JSON and image
        try:
            import json
            import uuid
            from crowdsy.config import settings
            output_dir = Path(settings.PET_OUTPUT_DIR)
            output_dir.mkdir(parents=True, exist_ok=True)
            run_id = uuid.uuid4().hex[:8]

            # Save JSON
            out_json = output_dir / f"prediction_{run_id}.json"
            with open(out_json, "w") as f:
                json.dump({
                    "count": count, 
                    "points": points_xy.tolist(),
                    "normalized_points": normalized_points
                }, f)

            # Save annotated image
            out_img = output_dir / f"prediction_{run_id}.png"
            annotated_img = image_bgr.copy()
            for pt in points_xy:
                cv2.circle(annotated_img, (int(pt[0]), int(pt[1])), 2, (0, 0, 255), -1)
            cv2.imwrite(str(out_img), annotated_img)
            
            logger.info(f"Saved prediction outputs to {output_dir} with run ID {run_id}")
        except Exception as e:
            logger.error(f"Failed to save PET outputs: {e}")

        return count, normalized_points

    # ── Helpers ─────────────────────────────────────────────────────────

    def _resize_for_eval(self, frame_rgb: np.ndarray) -> tuple[np.ndarray, float]:
        """Resize image for evaluation, capping at upper_bound or 2560."""
        h, w = frame_rgb.shape[:2]
        max_size = max(h, w)
        if self._upper_bound != -1 and max_size > self._upper_bound:
            scale = float(self._upper_bound) / float(max_size)
        elif max_size > 2560:
            scale = 2560.0 / float(max_size)
        else:
            scale = 1.0
        if scale == 1.0:
            return frame_rgb, scale
        new_w = max(1, int(round(w * scale)))
        new_h = max(1, int(round(h * scale)))
        resized = cv2.resize(frame_rgb, (new_w, new_h), interpolation=cv2.INTER_LINEAR)
        return resized, scale


def _make_pet_args(**overrides) -> object:
    """Create a minimal namespace object mimicking PET's argparse args.

    Uses the same defaults as ``PET/test.py:get_args_parser()`` to ensure
    the model architecture matches the saved weights.
    """
    import argparse

    defaults = {
        "backbone": "vgg16_bn",
        "position_embedding": "sine",
        "dec_layers": 2,
        "dim_feedforward": 512,
        "hidden_dim": 256,
        "dropout": 0.0,
        "nheads": 8,
        "set_cost_class": 1.0,
        "set_cost_point": 0.05,
        "ce_loss_coef": 1.0,
        "point_loss_coef": 5.0,
        "eos_coef": 0.5,
        "dataset_file": "SHA",
        "data_path": "./data/ShanghaiTech/PartA",
        "threshold": 0.5,
        "device": "cpu",
        "resume": "",
        "upper_bound": -1,
        "seed": 42,
    }
    defaults.update(overrides)
    return argparse.Namespace(**defaults)
