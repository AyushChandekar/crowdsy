#!/usr/bin/env python3
"""Export the PET crowd-counting model to ONNX for the Crowdsy Rust backend.

This is a ONE-TIME conversion step (run it on your development machine, not
at server runtime). It loads the original PyTorch weights
(``PET_Finetuned.safetensors``) and writes ``backend/models/pet.onnx``.

Contract produced here ( consumed by ``backend/src/services/pet.rs`` ):

Inputs
    images      [1, 3, H, W]  float32 — ImageNet-normalised NCHW letterboxed
                              to the canvas (default 1024x768)
    valid_mask  [1, H, W]     int64  — 1 on padded pixels, 0 on real pixels
                              (the NestedTensor.mask convention)

Outputs (raw — the Rust side applies the score threshold)
    sparse_logits [1, Qs, 2]  float32
    sparse_points [1, Qs, 2]  float32 — normalised (row, col) in [0, 1]
    dense_logits  [1, Qd, 2]  float32
    dense_points  [1, Qd, 2]  float32

Usage
    cd tools/pet_export
    python -m venv .venv && . .venv/Scripts/activate     # Windows
    pip install -r requirements.txt
    python export_onnx.py --weights /path/to/PET_Finetuned.safetensors
    # optional: --output ../backend/models/pet.onnx --canvas 1024x768

Troubleshooting
    * ``FileNotFoundError`` for the weights → download/copy
      ``PET_Finetuned.safetensors`` first (it is git-ignored on purpose).
    * ``onnxruntime`` version mismatch warnings → re-run
      ``pip install -r requirements.txt`` to align versions.
    * An op fails to export → try ``--opset 16`` or ``--opset 12``.
    * Counts differ noticeably from the Python service → try a larger canvas
      closer to your typical input size, e.g. ``--canvas 1280x960``
      (the Python service ran at native resolution up to 2560 px).
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))

import torch
import torch.nn.functional as F
from torch import nn

from pet.models import build_model
from pet.util.misc import NestedTensor


def make_args(device: str = "cpu", threshold: float = 0.25, resume: str = ""):
    """Identical defaults to the Python service's ``_make_pet_args`` so the
    architecture matches the saved weights exactly."""
    import argparse as ap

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
        "threshold": threshold,
        "device": device,
        "resume": resume,
        "upper_bound": -1,
        "seed": 42,
    }
    return ap.Namespace(**defaults)


class PetOnnxWrapper(nn.Module):
    """Reimplements PET's eval forward for ONNX export.

    Differences from ``PET.forward`` (all deliberate):

    * takes a pre-built ``NestedTensor`` (images + mask) instead of a python
      list, so no dynamic padding happens inside the graph;
    * always executes BOTH quadtree branches (sparse + dense) — the original
      data-dependent ``if`` cannot be traced safely;
    * returns raw ``pred_logits`` / ``pred_points`` instead of thresholding,
      so the backend can tune ``PET_THRESHOLD`` without re-exporting.
    """

    def __init__(self, model: nn.Module):
        super().__init__()
        self.model = model

    def forward(self, images: torch.Tensor, valid_mask: torch.Tensor):
        m = self.model
        samples = NestedTensor(images, valid_mask.to(torch.bool))

        # ── PET.forward (backbone → projections → context) ────────────────
        features, pos = m.backbone(samples)
        dense_input_embed = m.pos_embed(samples)
        features["4x"] = NestedTensor(
            m.input_proj[0](features["4x"].tensors), features["4x"].mask
        )
        features["8x"] = NestedTensor(
            m.input_proj[1](features["8x"].tensors), features["8x"].mask
        )

        src, mask = features[m.encode_feats].decompose()
        src_pos_embed = pos[m.encode_feats]
        encode_src = m.context_encoder(src, src_pos_embed, mask)
        context_info = (encode_src, src_pos_embed, mask)

        # ── pet_forward (both branches forced) ────────────────────────────
        bs, _, src_h, src_w = src.shape
        sp_h, sp_w = src_h, src_w
        ds_h, ds_w = int(src_h * 2), int(src_w * 2)
        split_map = m.quadtree_splitter(encode_src)
        split_map_dense = F.interpolate(split_map, (ds_h, ds_w)).reshape(bs, -1)
        split_map_sparse = 1 - F.interpolate(split_map, (sp_h, sp_w)).reshape(bs, -1)

        base_kwargs = {"test": True, "dense_input_embed": dense_input_embed}

        sparse_kwargs = dict(
            base_kwargs,
            div=split_map_sparse.reshape(bs, sp_h, sp_w),
            dec_win_size=[16, 8],
        )
        outputs_sparse = m.quadtree_sparse(samples, features, context_info, **sparse_kwargs)

        dense_kwargs = dict(
            base_kwargs,
            div=split_map_dense.reshape(bs, ds_h, ds_w),
            dec_win_size=[8, 4],
        )
        outputs_dense = m.quadtree_dense(samples, features, context_info, **dense_kwargs)

        # ── raw 'pred*' tensors (thresholding happens in Rust) ────────────
        return (
            outputs_sparse["pred_logits"].unsqueeze(0),
            outputs_sparse["pred_points"].unsqueeze(0),
            outputs_dense["pred_logits"].unsqueeze(0),
            outputs_dense["pred_points"].unsqueeze(0),
        )


def load_model(weights: Path, threshold: float) -> nn.Module:
    if not weights.exists():
        sys.exit(
            f"ERROR: weights not found: {weights}\n"
            "Place PET_Finetuned.safetensors (the original trained weights) "
            "at that path or pass --weights."
        )
    args = make_args(threshold=threshold, resume=str(weights))
    model, _ = build_model(args)

    if weights.suffix == ".safetensors":
        from safetensors.torch import load_file

        state_dict = load_file(str(weights), device="cpu")
    else:
        state_dict = torch.load(str(weights), map_location="cpu")
        if isinstance(state_dict, dict) and "model" in state_dict:
            state_dict = state_dict["model"]

    model.load_state_dict(state_dict, strict=True)
    model.eval()
    return model


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument(
        "--weights",
        type=Path,
        default=HERE / "PET_Finetuned.safetensors",
        help="path to PET_Finetuned.safetensors (or a .pth checkpoint)",
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=HERE.parent.parent / "backend" / "models" / "pet.onnx",
        help="where to write the ONNX file",
    )
    parser.add_argument(
        "--canvas",
        default="1024x768",
        help="inference canvas WIDTHxHEIGHT, both multiples of 256 (default 1024x768)",
    )
    parser.add_argument("--threshold", type=float, default=0.25)
    parser.add_argument("--opset", type=int, default=17)
    args = parser.parse_args()

    try:
        width_s, height_s = args.canvas.lower().split("x")
        canvas_w, canvas_h = int(width_s), int(height_s)
    except ValueError:
        sys.exit(f"ERROR: --canvas must look like 1024x768, got {args.canvas!r}")
    if canvas_w % 256 or canvas_h % 256:
        sys.exit(
            f"ERROR: canvas dimensions must be multiples of 256 "
            f"(the model pads to 256-blocks), got {canvas_w}x{canvas_h}"
        )

    print(f"Loading weights: {args.weights}")
    model = load_model(args.weights, args.threshold)
    wrapper = PetOnnxWrapper(model)
    wrapper.eval()

    dummy_images = torch.zeros(1, 3, canvas_h, canvas_w)
    dummy_mask = torch.zeros(1, canvas_h, canvas_w, dtype=torch.int64)

    args.output.parent.mkdir(parents=True, exist_ok=True)
    print(f"Exporting ONNX (opset {args.opset}) → {args.output}")
    with torch.no_grad():
        torch.onnx.export(
            wrapper,
            (dummy_images, dummy_mask),
            str(args.output),
            input_names=["images", "valid_mask"],
            output_names=[
                "sparse_logits",
                "sparse_points",
                "dense_logits",
                "dense_points",
            ],
            dynamic_axes={
                # batch and canvas are fixed; the query count depends on the
                # image content (quadtree splitter), so keep it dynamic.
                "sparse_logits": {1: "num_queries_sparse"},
                "sparse_points": {1: "num_queries_sparse"},
                "dense_logits": {1: "num_queries_dense"},
                "dense_points": {1: "num_queries_dense"},
            },
            opset_version=args.opset,
            do_constant_folding=True,
        )

    size_mb = args.output.stat().st_size / (1024 * 1024)
    print(f"Done: {args.output} ({size_mb:.1f} MB)")

    # ── Optional sanity check with onnxruntime ─────────────────────────────
    try:
        import numpy as np
        import onnxruntime as ort

        sess = ort.InferenceSession(str(args.output), providers=["CPUExecutionProvider"])
        outputs = sess.run(
            None,
            {
                "images": dummy_images.numpy(),
                "valid_mask": dummy_mask.numpy(),
            },
        )
        names = ["sparse_logits", "sparse_points", "dense_logits", "dense_points"]
        for name, arr in zip(names, outputs):
            print(f"  {name}: shape={arr.shape} dtype={arr.dtype}")
        print("onnxruntime sanity check passed ✓")
    except ImportError:
        print("(onnxruntime not installed — skipping sanity check)")
    except Exception as exc:  # noqa: BLE001 — report, don't fail the export
        print(f"WARNING: onnxruntime sanity check failed: {exc}")
        print("The file was written; if the backend cannot load it, re-run "
              "with a different --opset and/or open an issue with this message.")


if __name__ == "__main__":
    main()
