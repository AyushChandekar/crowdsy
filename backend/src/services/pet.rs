//! PET (Point quEry Transformer) crowd estimation — ONNX Runtime inference.
//!
//! This replaces the Python/PyTorch/OpenCV service with a fully Rust
//! pipeline: decode → letterbox → ImageNet normalisation → ONNX Runtime
//! (CPU baseline) → score thresholding → coordinate mapping back to the
//! original image.
//!
//! # ONNX contract (produced by `tools/pet_export/export_onnx.py`)
//!
//! * Inputs
//!   * `images` — `[1, 3, H, W]` f32, ImageNet-normalised NCHW on a fixed
//!     letterboxed canvas (`PET_CANVAS_WIDTH` × `PET_CANVAS_HEIGHT`).
//!   * `valid_mask` — `[1, H, W]` i64, **1 on padded pixels** (matches the
//!     `NestedTensor.mask` convention documented in `pet.py`).
//! * Outputs (raw, unfiltered — thresholding happens here in Rust so
//!   `PET_THRESHOLD` stays tunable without re-exporting the model)
//!   * `sparse_logits` / `sparse_points` — `[1, Qs, 2]`
//!   * `dense_logits` / `dense_points` — `[1, Qd, 2]`
//!   * `pred_points` are normalised `(row, col)` in \[0, 1\] relative to the
//!     canvas; scores are the class-1 softmax probability, computed here as
//!     `sigmoid(logit₁ − logit₀)` (identical to the Python
//!     `softmax(pred_logits, -1)[..., 1] > threshold` filter).
//!
//! The engine is intentionally small and self-contained so the model can be
//! optimised or swapped later without touching the API.

use crate::error::{AppError, AppResult};

/// Result of one inference pass.
#[derive(Debug, Clone)]
pub struct EstimateOutput {
    pub count: usize,
    /// Normalised `(x, y)` points in \[0, 1\] relative to the original image.
    pub points: Vec<[f64; 2]>,
}

#[cfg(feature = "onnx")]
mod imp {
    use super::EstimateOutput;
    use crate::error::{AppError, AppResult};
    use image::imageops::{self, FilterType};
    use image::GenericImageView;
    use std::path::Path;
    use std::sync::Mutex;

    /// ImageNet RGB means — used both as the letterbox fill colour (so
    /// padded pixels normalise to ≈0) and for the normalisation itself.
    const MEAN: [u8; 3] = [123, 116, 104];
    const STD: [f32; 3] = [0.229, 0.224, 0.225];

    pub struct PetEngine {
        session: Mutex<ort::session::Session>,
        canvas_w: u32,
        canvas_h: u32,
        threshold: f32,
    }

    impl PetEngine {
        /// Load the ONNX model. Call once at startup (CPU execution provider
        /// is the reliable default; GPU EPs can be added via `ort` features).
        pub fn load(path: &Path, canvas_w: u32, canvas_h: u32, threshold: f32) -> AppResult<Self> {
            if !path.exists() {
                return Err(AppError::Unavailable(format!(
                    "PET model not found at {} — run tools/pet_export/export_onnx.py \
                     and place pet.onnx there (see README, Model setup)",
                    path.display()
                )));
            }
            let env = ort::init()
                .build()
                .map_err(|e| AppError::Unavailable(format!("ONNX Runtime init failed: {e}")))?;
            let session = ort::session::Session::builder(&env)
                .map_err(|e| AppError::Internal(format!("ONNX session builder failed: {e}")))?
                .commit_from_file(path)
                .map_err(|e| {
                    AppError::Unavailable(format!(
                        "cannot load PET model {}: {e}",
                        path.display()
                    ))
                })?;
            tracing::info!(
                "PET ONNX model loaded from {} (canvas {canvas_w}x{canvas_h}, threshold {threshold})",
                path.display()
            );
            Ok(Self {
                session: Mutex::new(session),
                canvas_w,
                canvas_h,
                threshold,
            })
        }

        /// Run crowd estimation on a JPEG/PNG byte buffer.
        ///
        /// Blocking CPU work — call from `spawn_blocking`.
        pub fn estimate(&self, image_bytes: &[u8]) -> AppResult<EstimateOutput> {
            let original = image::load_from_memory(image_bytes)
                .map_err(|e| AppError::BadRequest(format!("failed to decode image: {e}")))?
                .to_rgb8();
            let (orig_w, orig_h) = original.dimensions();
            if orig_w == 0 || orig_h == 0 {
                return Err(AppError::BadRequest("image has zero dimensions".into()));
            }

            // ── Letterbox to the export canvas (aspect preserving, content
            //    anchored top-left, padding filled with the ImageNet mean —
            //    structurally the same layout as the Python service's
            //    pad-to-256-multiple `nested_tensor_from_tensor_list`). ─────
            let cw = self.canvas_w;
            let ch = self.canvas_h;
            let scale = f64::min(cw as f64 / orig_w as f64, ch as f64 / orig_h as f64);
            let rw = ((orig_w as f64 * scale).round() as u32).clamp(1, cw);
            let rh = ((orig_h as f64 * scale).round() as u32).clamp(1, ch);
            let resized = imageops::resize(&original, rw, rh, FilterType::Triangle);
            let mut canvas = image::ImageBuffer::from_pixel(cw, ch, image::Rgb(MEAN));
            imageops::replace(&mut canvas, &resized, 0, 0);

            // ── ImageNet normalisation → NCHW f32 ──────────────────────────
            let plane = (ch * cw) as usize;
            let mut data = Vec::with_capacity(3 * plane);
            let mut r_plane = Vec::with_capacity(plane);
            let mut g_plane = Vec::with_capacity(plane);
            let mut b_plane = Vec::with_capacity(plane);
            for pixel in canvas.pixels() {
                let [r, g, b] = pixel.0;
                r_plane.push((r as f32 / 255.0 - 0.485) / STD[0]);
                g_plane.push((g as f32 / 255.0 - 0.456) / STD[1]);
                b_plane.push((b as f32 / 255.0 - 0.406) / STD[2]);
            }
            data.extend_from_slice(&r_plane);
            data.extend_from_slice(&g_plane);
            data.extend_from_slice(&b_plane);

            let images =
                ndarray::Array4::from_shape_vec((1, 3, ch as usize, cw as usize), data)
                    .map_err(|e| AppError::Internal(format!("input tensor error: {e}")))?;

            // ── Valid mask: 0 = real pixel, 1 = letterbox padding ──────────
            let mut mask = vec![1i64; plane];
            for row in 0..rh as usize {
                let start = row * cw as usize;
                for col in 0..rw as usize {
                    mask[start + col] = 0;
                }
            }
            let valid_mask =
                ndarray::Array3::from_shape_vec((1, ch as usize, cw as usize), mask)
                    .map_err(|e| AppError::Internal(format!("mask tensor error: {e}")))?;

            // ── Inference (serialised across requests by the Mutex) ────────
            let mut session = self
                .session
                .lock()
                .unwrap_or_else(|poisoned| poisoned.into_inner());
            let outputs = session
                .run(ort::inputs![
                    "images" => ort::value::TensorRef::from_array_view(&images)?,
                    "valid_mask" => ort::value::TensorRef::from_array_view(&valid_mask)?
                ])
                .map_err(|e| AppError::Internal(format!("PET inference failed: {e}")))?;

            // ── Score filtering (binary softmax, same as the Python path) ──
            let mut kept: Vec<[f64; 2]> = Vec::new();
            for (logits_name, points_name) in [
                ("sparse_logits", "sparse_points"),
                ("dense_logits", "dense_points"),
            ] {
                let logits_v = outputs.get(logits_name).ok_or_else(|| {
                    AppError::Internal(format!("model output '{logits_name}' missing"))
                })?;
                let points_v = outputs.get(points_name).ok_or_else(|| {
                    AppError::Internal(format!("model output '{points_name}' missing"))
                })?;
                let logits = logits_v
                    .try_extract_array::<f32>()
                    .map_err(|e| AppError::Internal(format!("cannot read {logits_name}: {e}")))?;
                let points = points_v
                    .try_extract_array::<f32>()
                    .map_err(|e| AppError::Internal(format!("cannot read {points_name}: {e}")))?;

                // Shapes [1, Q, 2]: rows of (logit₀, logit₁) and of
                // (row_norm, col_norm) respectively.
                let logits_flat: Vec<f32> = logits.iter().copied().collect();
                let points_flat: Vec<f32> = points.iter().copied().collect();
                let queries = points_flat.len() / 2;
                if logits_flat.len() != points_flat.len() {
                    return Err(AppError::Internal(format!(
                        "{logits_name} has {} values but {points_name} has {}",
                        logits_flat.len(),
                        points_flat.len()
                    )));
                }
                for q in 0..queries {
                    let l0 = logits_flat[2 * q];
                    let l1 = logits_flat[2 * q + 1];
                    // softmax([l0, l1])[1] == sigmoid(l1 − l0)
                    let score = 1.0 / (1.0 + (l0 - l1).exp());
                    if score > self.threshold {
                        let row_norm = points_flat[2 * q];
                        let col_norm = points_flat[2 * q + 1];
                        kept.push(map_to_original(
                            row_norm,
                            col_norm,
                            scale,
                            cw,
                            ch,
                            orig_w,
                            orig_h,
                        ));
                    }
                }
            }

            Ok(EstimateOutput {
                count: kept.len(),
                points: kept,
            })
        }
    }

    /// Map a model point (normalised to the letterboxed canvas) back to a
    /// normalised coordinate on the original image.
    ///
    /// Mirrors the Python post-processing: scale by canvas size, clip, undo
    /// the resize, clip to the original bounds, then normalise by the
    /// original width/height. `row_norm` is Y, `col_norm` is X.
    fn map_to_original(
        row_norm: f32,
        col_norm: f32,
        scale: f64,
        canvas_w: u32,
        canvas_h: u32,
        orig_w: u32,
        orig_h: u32,
    ) -> [f64; 2] {
        let row = (row_norm as f64 * canvas_h as f64).clamp(0.0, (canvas_h - 1) as f64);
        let col = (col_norm as f64 * canvas_w as f64).clamp(0.0, (canvas_w - 1) as f64);
        let scale = if scale > 0.0 { scale } else { 1.0 };
        let orig_y = (row / scale).clamp(0.0, (orig_h.saturating_sub(1)) as f64);
        let orig_x = (col / scale).clamp(0.0, (orig_w.saturating_sub(1)) as f64);
        [
            orig_x / orig_w.max(1) as f64,
            orig_y / orig_h.max(1) as f64,
        ]
    }

    // (ImageBuffer::dimensions comes from GenericImageView — imported above.)
}

#[cfg(not(feature = "onnx"))]
mod imp {
    use super::EstimateOutput;
    use crate::error::{AppError, AppResult};
    use std::path::Path;

    /// Stub used when the crate is built with `--no-default-features`.
    pub struct PetEngine;

    impl PetEngine {
        pub fn load(_path: &Path, _w: u32, _h: u32, _t: f32) -> AppResult<Self> {
            Err(AppError::Unavailable(
                "this build has the `onnx` feature disabled — rebuild with \
                 default features to enable PET crowd estimation"
                    .into(),
            ))
        }

        pub fn estimate(&self, _image_bytes: &[u8]) -> AppResult<EstimateOutput> {
            Err(AppError::Unavailable(
                "this build has the `onnx` feature disabled".into(),
            ))
        }
    }
}

pub use imp::*;

#[cfg(test)]
mod tests {
    /// The score filter must match the Python `softmax(...)[..., 1] > thr`.
    #[test]
    fn binary_softmax_equals_sigmoid_delta() {
        let sigmoid = |x: f32| 1.0 / (1.0 + (-x).exp());
        for (l0, l1) in [(0.0f32, 0.0f32), (1.5, -2.0), (-0.3, 2.2), (5.0, 5.5)] {
            let softmax_class1 = {
                let (e0, e1) = (l0.exp(), l1.exp());
                e1 / (e0 + e1)
            };
            assert!(
                (sigmoid(l1 - l0) - softmax_class1).abs() < 1e-6,
                "mismatch at ({l0}, {l1})"
            );
        }
    }

    #[cfg(feature = "onnx")]
    #[test]
    fn missing_model_reports_clear_error() {
        let engine = super::PetEngine::load(
            std::path::Path::new("/nonexistent/pet.onnx"),
            1024,
            768,
            0.25,
        );
        assert!(engine.is_err());
        let msg = engine.unwrap_err().to_string();
        assert!(msg.contains("PET model not found"), "message was: {msg}");
    }

    /// End-to-end inference against the real exported model (run manually):
    /// `PET_MODEL_PATH=/path/to/pet.onnx cargo test -- --ignored`
    #[cfg(feature = "onnx")]
    #[test]
    #[ignore = "requires an exported pet.onnx"]
    fn inference_on_exported_model() {
        let path = std::env::var("PET_MODEL_PATH").unwrap_or_else(|_| "models/pet.onnx".into());
        let engine = match super::PetEngine::load(std::path::Path::new(&path), 1024, 768, 0.25) {
            Ok(e) => e,
            Err(e) => {
                eprintln!("model unavailable, skipping: {e}");
                return;
            }
        };
        // 1×1 red PNG — should decode and run without panicking.
        let png: &[u8] = &[
            0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48,
            0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x02, 0x00, 0x00,
            0x00, 0x90, 0x77, 0x53, 0xDE, 0x00, 0x00, 0x00, 0x0C, 0x49, 0x44, 0x41, 0x54, 0x08,
            0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00, 0x00, 0x03, 0x01, 0x01, 0x00, 0x18, 0xDD, 0x8D,
            0xB0, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
        ];
        let out = engine.estimate(png).expect("inference should run");
        eprintln!("count = {}", out.count);
        assert!(out.points.len() == out.count);
        for p in &out.points {
            assert!((-0.001..=1.001).contains(&p[0]));
            assert!((-0.001..=1.001).contains(&p[1]));
        }
    }
}
