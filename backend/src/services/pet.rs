//! PET (Point quEry Transformer) crowd counting with a native Rust runtime.
//!
//! Image decoding, letterboxing, ImageNet normalization, PET inference, score
//! filtering, and coordinate restoration all run in Rust. The model weights
//! are loaded directly from `PET_Finetuned.safetensors` by Candle; there is no
//! Python inference process and no ONNX export step.

/// Result of one inference pass.
#[derive(Debug, Clone)]
pub struct EstimateOutput {
    pub count: usize,
    /// Normalized `(x, y)` points in `[0, 1]` relative to the original image.
    pub points: Vec<[f64; 2]>,
}

#[cfg(feature = "native-pet")]
mod imp {
    use super::EstimateOutput;
    use crate::error::{AppError, AppResult};
    use crate::services::pet_native::PetModel;
    use candle_core::{Device, Tensor};
    use image::imageops::{self, FilterType};
    use image::GenericImageView;
    use std::path::Path;
    use std::sync::Mutex;

    /// ImageNet RGB means — used as letterbox fill so padded pixels normalize
    /// to approximately zero.
    const MEAN: [u8; 3] = [123, 116, 104];
    const STD: [f32; 3] = [0.229, 0.224, 0.225];

    pub struct PetEngine {
        model: Mutex<PetModel>,
        canvas_w: u32,
        canvas_h: u32,
        threshold: f32,
    }

    impl PetEngine {
        /// Load the SafeTensors checkpoint once at startup. PET is a CPU model
        /// by default, so this has no libtorch/CUDA installation requirement.
        pub fn load(path: &Path, canvas_w: u32, canvas_h: u32, threshold: f32) -> AppResult<Self> {
            if !path.exists() {
                return Err(AppError::Unavailable(format!(
                    "PET SafeTensors checkpoint not found at {} — put Awiros' \
                     PET_Finetuned.safetensors there or set PET_MODEL_PATH",
                    path.display()
                )));
            }
            let is_safetensors = path
                .extension()
                .and_then(|extension| extension.to_str())
                .is_some_and(|extension| extension.eq_ignore_ascii_case("safetensors"));
            if !is_safetensors {
                return Err(AppError::Unavailable(format!(
                    "PET_MODEL_PATH must point to PET_Finetuned.safetensors, got {}",
                    path.display()
                )));
            }
            if canvas_w == 0 || canvas_h == 0 || canvas_w % 256 != 0 || canvas_h % 256 != 0 {
                return Err(AppError::Unavailable(format!(
                    "PET canvas dimensions must be positive multiples of 256; got {canvas_w}x{canvas_h}"
                )));
            }
            if !threshold.is_finite() || !(0.0..=1.0).contains(&threshold) {
                return Err(AppError::Unavailable(format!(
                    "PET_THRESHOLD must be in [0, 1]; got {threshold}"
                )));
            }

            let model = PetModel::load(path).map_err(|error| {
                AppError::Unavailable(format!(
                    "cannot load PET SafeTensors checkpoint {}: {error}",
                    path.display()
                ))
            })?;
            tracing::info!(
                "native PET model loaded from {} (CPU, canvas {canvas_w}x{canvas_h}, threshold {threshold})",
                path.display()
            );
            Ok(Self {
                model: Mutex::new(model),
                canvas_w,
                canvas_h,
                threshold,
            })
        }

        /// Estimate the number and positions of people in JPEG/PNG bytes.
        /// CPU-heavy work is invoked from `spawn_blocking` by the HTTP route.
        pub fn estimate(&self, image_bytes: &[u8]) -> AppResult<EstimateOutput> {
            let original = image::load_from_memory(image_bytes)
                .map_err(|error| AppError::BadRequest(format!("failed to decode image: {error}")))?
                .to_rgb8();
            let (original_w, original_h) = original.dimensions();
            if original_w == 0 || original_h == 0 {
                return Err(AppError::BadRequest("image has zero dimensions".into()));
            }

            // Preserve aspect ratio, anchor the resized image at the top-left,
            // and fill the remaining canvas with the ImageNet mean. This is
            // the normalized NCHW input contract expected by the PET model.
            let canvas_w = self.canvas_w;
            let canvas_h = self.canvas_h;
            let scale = f64::min(
                canvas_w as f64 / original_w as f64,
                canvas_h as f64 / original_h as f64,
            );
            let resized_w = ((original_w as f64 * scale).round() as u32).clamp(1, canvas_w);
            let resized_h = ((original_h as f64 * scale).round() as u32).clamp(1, canvas_h);
            let resized = imageops::resize(&original, resized_w, resized_h, FilterType::Triangle);
            let mut canvas = image::ImageBuffer::from_pixel(canvas_w, canvas_h, image::Rgb(MEAN));
            imageops::replace(&mut canvas, &resized, 0, 0);

            // Convert HWC u8 RGB to ImageNet-normalized NCHW f32.
            let plane = (canvas_w as usize) * (canvas_h as usize);
            let mut channels = [
                Vec::with_capacity(plane),
                Vec::with_capacity(plane),
                Vec::with_capacity(plane),
            ];
            for pixel in canvas.pixels() {
                let [red, green, blue] = pixel.0;
                channels[0].push((red as f32 / 255.0 - 0.485) / STD[0]);
                channels[1].push((green as f32 / 255.0 - 0.456) / STD[1]);
                channels[2].push((blue as f32 / 255.0 - 0.406) / STD[2]);
            }
            let mut data = Vec::with_capacity(3 * plane);
            for channel in channels {
                data.extend(channel);
            }
            let input = Tensor::from_vec(
                data,
                (1, 3, canvas_h as usize, canvas_w as usize),
                &Device::Cpu,
            )
            .map_err(|error| AppError::Internal(format!("PET input tensor error: {error}")))?;

            let raw_points = self
                .model
                .lock()
                .unwrap_or_else(|poisoned| poisoned.into_inner())
                .infer(
                    &input,
                    canvas_h as usize,
                    canvas_w as usize,
                    resized_h as usize,
                    resized_w as usize,
                    self.threshold,
                )
                .map_err(|error| AppError::Internal(format!("PET inference failed: {error}")))?;

            let points = raw_points
                .into_iter()
                .map(|[row, col]| {
                    map_to_original(
                        row,
                        col,
                        scale,
                        canvas_w,
                        canvas_h,
                        original_w,
                        original_h,
                    )
                })
                .collect::<Vec<_>>();
            Ok(EstimateOutput {
                count: points.len(),
                points,
            })
        }
    }

    /// Map normalized PET `(row, column)` coordinates back to normalized
    /// `(x, y)` coordinates on the uploaded image.
    fn map_to_original(
        row_norm: f32,
        col_norm: f32,
        scale: f64,
        canvas_w: u32,
        canvas_h: u32,
        original_w: u32,
        original_h: u32,
    ) -> [f64; 2] {
        let row = (row_norm as f64 * canvas_h as f64).clamp(0.0, (canvas_h - 1) as f64);
        let col = (col_norm as f64 * canvas_w as f64).clamp(0.0, (canvas_w - 1) as f64);
        let scale = if scale > 0.0 { scale } else { 1.0 };
        let original_y = (row / scale).clamp(0.0, original_h.saturating_sub(1) as f64);
        let original_x = (col / scale).clamp(0.0, original_w.saturating_sub(1) as f64);
        [
            original_x / original_w.max(1) as f64,
            original_y / original_h.max(1) as f64,
        ]
    }

}

#[cfg(not(feature = "native-pet"))]
mod imp {
    use super::EstimateOutput;
    use crate::error::{AppError, AppResult};
    use std::path::Path;

    /// Stub used if a developer explicitly disables the native PET feature.
    pub struct PetEngine;

    impl PetEngine {
        pub fn load(_path: &Path, _width: u32, _height: u32, _threshold: f32) -> AppResult<Self> {
            Err(AppError::Unavailable(
                "this build has the `native-pet` feature disabled; rebuild with default features to enable PET crowd estimation".into(),
            ))
        }

        pub fn estimate(&self, _image_bytes: &[u8]) -> AppResult<EstimateOutput> {
            Err(AppError::Unavailable(
                "this build has the `native-pet` feature disabled".into(),
            ))
        }
    }
}

pub use imp::*;

#[cfg(test)]
mod tests {
    /// Verify the stable binary-softmax identity used by the PET postprocessor.
    #[test]
    fn binary_softmax_equals_sigmoid_delta() {
        let sigmoid = |value: f32| 1.0 / (1.0 + (-value).exp());
        for (l0, l1) in [(0.0f32, 0.0f32), (1.5, -2.0), (-0.3, 2.2), (5.0, 5.5)] {
            let (e0, e1) = (l0.exp(), l1.exp());
            let softmax_class1 = e1 / (e0 + e1);
            assert!((sigmoid(l1 - l0) - softmax_class1).abs() < 1e-6);
        }
    }

    #[cfg(feature = "native-pet")]
    #[test]
    fn missing_model_reports_clear_error() {
        let engine = super::PetEngine::load(
            std::path::Path::new("missing-PET_Finetuned.safetensors"),
            1024,
            768,
            0.25,
        );
        let message = match engine {
            Err(error) => error.to_string(),
            Ok(_) => panic!("a missing checkpoint must not load"),
        };
        assert!(message.contains("PET SafeTensors checkpoint not found"));
    }

    /// End-to-end inference with the manually installed SafeTensors file:
    /// `PET_MODEL_PATH=countModel/PET_Finetuned.safetensors cargo test -- --ignored`.
    #[cfg(feature = "native-pet")]
    #[test]
    #[ignore = "requires PET_Finetuned.safetensors; CPU inference is intentionally opt-in"]
    fn inference_on_native_checkpoint() {
        let path = std::env::var("PET_MODEL_PATH")
            .unwrap_or_else(|_| "countModel/PET_Finetuned.safetensors".into());
        let engine = super::PetEngine::load(std::path::Path::new(&path), 1024, 768, 0.25)
            .expect("checkpoint should load");
        let png: &[u8] = &[
            0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48,
            0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x02, 0x00, 0x00,
            0x00, 0x90, 0x77, 0x53, 0xDE, 0x00, 0x00, 0x00, 0x0C, 0x49, 0x44, 0x41, 0x54, 0x08,
            0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00, 0x00, 0x03, 0x01, 0x01, 0x00, 0x18, 0xDD, 0x8D,
            0xB0, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
        ];
        let output = engine.estimate(png).expect("inference should run");
        assert_eq!(output.points.len(), output.count);
        for point in output.points {
            assert!((0.0..=1.0).contains(&point[0]));
            assert!((0.0..=1.0).contains(&point[1]));
        }
    }
}
