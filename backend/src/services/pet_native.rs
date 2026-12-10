//! Native Rust implementation of Awiros' PET crowd-counting model.
//!
//! The checkpoint is a PyTorch `state_dict` in SafeTensors format. SafeTensors
//! stores weights, not an executable graph, so this module implements the
//! matching VGG16-BN/FPN, progressive-window transformer, quadtree split, and
//! point-query heads directly with Candle (CPU). It does not invoke Python,
//! libtorch, ONNX, or an external inference process.

use candle_core::{DType, Device, Result as CandleResult, Tensor};
use candle_nn::{
    batch_norm, conv2d, layer_norm, linear, BatchNorm, Conv2d, Conv2dConfig, LayerNorm, Linear,
    Module, ModuleT, VarBuilder,
};

const HIDDEN: usize = 256;
const HEADS: usize = 8;
const FEED_FORWARD: usize = 512;
const ENCODER_WINDOWS: [(usize, usize); 4] = [(16, 32), (16, 32), (8, 16), (8, 16)];
const COORDINATE_DIM: usize = 2;
const NUM_CLASSES_WITH_BACKGROUND: usize = 2;
const POSITION_TEMPERATURE: f64 = 10_000.0;
const POSITION_SCALE: f64 = std::f64::consts::TAU;

/// The portion of a PET prediction needed by the HTTP layer (row, column in
/// normalized letterboxed-canvas coordinates).
pub(crate) type ModelPoint = [f32; 2];

/// Loaded PET parameters and architecture. All tensors are CPU tensors, and
/// inference is stateless after construction.
pub(crate) struct PetModel {
    backbone: VggBackbone,
    fpn: FeaturePyramid,
    input_proj_4x: Conv2d,
    input_proj_8x: Conv2d,
    context_encoder: Vec<EncoderLayer>,
    quadtree_splitter: Conv2d,
    sparse: PointQueryBranch,
    dense: PointQueryBranch,
}

impl PetModel {
    pub(crate) fn load(path: &std::path::Path) -> CandleResult<Self> {
        let weights = std::fs::read(path).map_err(candle_core::Error::wrap)?;
        let device = Device::Cpu;
        let vb = VarBuilder::from_buffered_safetensors(weights, DType::F32, &device)?;

        let backbone = VggBackbone::new(&vb)?;
        let fpn = FeaturePyramid::new(&vb)?;
        let input_proj_4x = conv2d(
            HIDDEN,
            HIDDEN,
            1,
            Conv2dConfig::default(),
            vb.pp("input_proj").pp("0"),
        )?;
        let input_proj_8x = conv2d(
            HIDDEN,
            HIDDEN,
            1,
            Conv2dConfig::default(),
            vb.pp("input_proj").pp("1"),
        )?;

        let context_encoder = (0..ENCODER_WINDOWS.len())
            .map(|index| EncoderLayer::new(vb.pp("context_encoder").pp("encoder").pp("layers").pp(index)))
            .collect::<CandleResult<Vec<_>>>()?;

        // AvgPool2d has no learned parameters; the original Conv2d is the
        // second item in the quadtree_splitter Sequential.
        let quadtree_splitter = conv2d(
            HIDDEN,
            1,
            1,
            Conv2dConfig::default(),
            vb.pp("quadtree_splitter").pp("1"),
        )?;

        let sparse = PointQueryBranch::new(vb.pp("quadtree_sparse"), 8, 8, 16, 1)?;
        let dense = PointQueryBranch::new(vb.pp("quadtree_dense"), 4, 4, 8, 2)?;

        Ok(Self {
            backbone,
            fpn,
            input_proj_4x,
            input_proj_8x,
            context_encoder,
            quadtree_splitter,
            sparse,
            dense,
        })
    }

    /// Run the original PET inference path for a single letterboxed image.
    pub(crate) fn infer(
        &self,
        image: &Tensor,
        canvas_h: usize,
        canvas_w: usize,
        valid_h: usize,
        valid_w: usize,
        threshold: f32,
    ) -> CandleResult<Vec<ModelPoint>> {
        let (c3, c4, c5) = self.backbone.forward(image)?;
        let (p3, p4) = self.fpn.forward(&c3, &c4, &c5)?;
        let feature_4x = self.input_proj_4x.forward(&p3)?;
        let feature_8x = self.input_proj_8x.forward(&p4)?;
        let (_, _, h4, w4) = feature_4x.dims4()?;
        let (_, _, h8, w8) = feature_8x.dims4()?;

        if canvas_h % 256 != 0 || canvas_w % 256 != 0 {
            candle_core::bail!(
                "PET canvas must use dimensions that are multiples of 256; got {canvas_w}x{canvas_h}"
            );
        }
        if h4 * 4 != canvas_h || w4 * 4 != canvas_w || h8 * 8 != canvas_h || w8 * 8 != canvas_w {
            candle_core::bail!(
                "unexpected PET feature dimensions: canvas={canvas_w}x{canvas_h}, 4x={w4}x{h4}, 8x={w8}x{h8}"
            );
        }

        // The backbone Joiner creates a mask and sine position embedding for
        // each FPN scale. Nearest resizing of the input mask makes the valid
        // rectangle ceil-divide by the scale factor.
        let valid_h8 = ceil_div(valid_h, 8).min(h8);
        let valid_w8 = ceil_div(valid_w, 8).min(w8);
        let pos_8x = sine_position_embedding(h8, w8, valid_h8, valid_w8, image.device())?;
        let mask_8x = padding_mask(h8, w8, valid_h8, valid_w8, image.device())?;

        // Progressive rectangle-window encoder (same 4 layers and window
        // sizes as tools/pet_export/pet/models/pet.py).
        // Candle tensors are reference-counted, so cloning preserves the
        // original 8x features for the sparse query branch at negligible cost.
        let mut encoded = feature_8x.clone();
        for (index, (window_h, window_w)) in ENCODER_WINDOWS.iter().copied().enumerate() {
            let memory_windows = window_partition(&encoded, window_h, window_w)?;
            let position_windows = window_partition(&pos_8x, window_h, window_w)?;
            let mask_windows = window_partition(&mask_8x, window_h, window_w)?
                .squeeze(2)?
                .contiguous()?;
            let encoded_windows = self.context_encoder[index].forward(
                &memory_windows,
                &position_windows,
                &mask_windows,
            )?;
            encoded = window_reverse(&encoded_windows, window_h, window_w, h8, w8)?;
        }

        // PET's quadtree splitter pools each 128x64 input-pixel region to one
        // 8x16 cell at the 8x feature scale, then upsamples the split map with
        // nearest-neighbour semantics for the two point-query grids.
        let pooled = encoded.avg_pool2d_with_stride((8, 16), (8, 16))?;
        let split_map = candle_nn::ops::sigmoid(&self.quadtree_splitter.forward(&pooled)?)?;
        let dense_div = split_map
            .upsample_nearest2d(h4, w4)?
            .flatten_all()?
            .to_vec1::<f32>()?;
        let sparse_div = split_map
            .upsample_nearest2d(h8, w8)?
            .flatten_all()?
            .to_vec1::<f32>()?
            .into_iter()
            .map(|value| 1.0 - value)
            .collect::<Vec<_>>();

        let mut points = self.sparse.infer(
            &encoded,
            &pos_8x,
            &mask_8x,
            &feature_8x,
            &sparse_div,
            canvas_h,
            canvas_w,
            valid_h,
            valid_w,
            threshold,
            image.device(),
        )?;
        points.extend(self.dense.infer(
            &encoded,
            &pos_8x,
            &mask_8x,
            &feature_4x,
            &dense_div,
            canvas_h,
            canvas_w,
            valid_h,
            valid_w,
            threshold,
            image.device(),
        )?);
        Ok(points)
    }
}

struct ConvBnRelu {
    conv: Conv2d,
    bn: BatchNorm,
}

impl ConvBnRelu {
    fn new(
        body: &VarBuilder<'_>,
        conv_index: &str,
        bn_index: &str,
        input_channels: usize,
        output_channels: usize,
    ) -> CandleResult<Self> {
        let conv = conv2d(
            input_channels,
            output_channels,
            3,
            Conv2dConfig {
                padding: 1,
                ..Default::default()
            },
            body.pp(conv_index),
        )?;
        let bn = batch_norm(output_channels, 1e-5, body.pp(bn_index))?;
        Ok(Self { conv, bn })
    }

    fn forward(&self, input: &Tensor) -> CandleResult<Tensor> {
        self.bn.forward_t(&self.conv.forward(input)?, false)?.relu()
    }
}

struct VggBackbone {
    body1: Vec<ConvBnRelu>,
    body2: Vec<ConvBnRelu>,
    body3: Vec<ConvBnRelu>,
    body4: Vec<ConvBnRelu>,
}

impl VggBackbone {
    fn new(vb: &VarBuilder<'_>) -> CandleResult<Self> {
        let root = vb.pp("backbone").pp("0");
        let body1 = root.pp("body1");
        let body2 = root.pp("body2");
        let body3 = root.pp("body3");
        let body4 = root.pp("body4");
        Ok(Self {
            body1: vec![
                ConvBnRelu::new(&body1, "0", "1", 3, 64)?,
                ConvBnRelu::new(&body1, "3", "4", 64, 64)?,
                ConvBnRelu::new(&body1, "7", "8", 64, 128)?,
                ConvBnRelu::new(&body1, "10", "11", 128, 128)?,
            ],
            body2: vec![
                ConvBnRelu::new(&body2, "1", "2", 128, 256)?,
                ConvBnRelu::new(&body2, "4", "5", 256, 256)?,
                ConvBnRelu::new(&body2, "7", "8", 256, 256)?,
            ],
            body3: vec![
                ConvBnRelu::new(&body3, "1", "2", 256, 512)?,
                ConvBnRelu::new(&body3, "4", "5", 512, 512)?,
                ConvBnRelu::new(&body3, "7", "8", 512, 512)?,
            ],
            body4: vec![
                ConvBnRelu::new(&body4, "1", "2", 512, 512)?,
                ConvBnRelu::new(&body4, "4", "5", 512, 512)?,
                ConvBnRelu::new(&body4, "7", "8", 512, 512)?,
            ],
        })
    }

    fn forward(&self, input: &Tensor) -> CandleResult<(Tensor, Tensor, Tensor)> {
        // The body splits mirror torchvision's VGG16-BN `features[:13]`,
        // `[13:23]`, `[23:33]`, and `[33:43]` slices in backbone_vgg.py.
        let mut x = self.body1[0].forward(input)?;
        x = self.body1[1].forward(&x)?;
        x = x.max_pool2d(2)?;
        x = self.body1[2].forward(&x)?;
        x = self.body1[3].forward(&x)?;

        x = x.max_pool2d(2)?;
        for layer in &self.body2 {
            x = layer.forward(&x)?;
        }
        let c3 = x;

        x = c3.max_pool2d(2)?;
        for layer in &self.body3 {
            x = layer.forward(&x)?;
        }
        let c4 = x;

        x = c4.max_pool2d(2)?;
        for layer in &self.body4 {
            x = layer.forward(&x)?;
        }
        Ok((c3, c4, x))
    }
}

struct FeaturePyramid {
    p3_1: Conv2d,
    p3_2: Conv2d,
    p4_1: Conv2d,
    p4_2: Conv2d,
    p5_1: Conv2d,
    p5_2: Conv2d,
}

impl FeaturePyramid {
    fn new(vb: &VarBuilder<'_>) -> CandleResult<Self> {
        let root = vb.pp("backbone").pp("0").pp("fpn");
        let conv = |input, output, kernel, padding, name: &str| {
            conv2d(
                input,
                output,
                kernel,
                Conv2dConfig {
                    padding,
                    ..Default::default()
                },
                root.pp(name),
            )
        };
        Ok(Self {
            p5_1: conv(512, HIDDEN, 1, 0, "P5_1")?,
            p5_2: conv(HIDDEN, HIDDEN, 3, 1, "P5_2")?,
            p4_1: conv(512, HIDDEN, 1, 0, "P4_1")?,
            p4_2: conv(HIDDEN, HIDDEN, 3, 1, "P4_2")?,
            p3_1: conv(256, HIDDEN, 1, 0, "P3_1")?,
            p3_2: conv(HIDDEN, HIDDEN, 3, 1, "P3_2")?,
        })
    }

    fn forward(
        &self,
        c3: &Tensor,
        c4: &Tensor,
        c5: &Tensor,
    ) -> CandleResult<(Tensor, Tensor)> {
        let (_, _, c3_h, c3_w) = c3.dims4()?;
        let (_, _, c4_h, c4_w) = c4.dims4()?;
        let p5_lateral = self.p5_1.forward(c5)?;
        let p5_upsampled = p5_lateral.upsample_nearest2d(c4_h, c4_w)?;
        // The PET backbone computes P5_2 even though its Joiner consumes only
        // the 4x and 8x pyramid outputs. Keep the operation here for parity.
        let _p5 = self.p5_2.forward(&p5_lateral)?;

        let p4_lateral = self.p4_1.forward(c4)?;
        let p4 = p4_lateral.broadcast_add(&p5_upsampled)?;
        let p4_upsampled = p4.upsample_nearest2d(c3_h, c3_w)?;
        let p4_out = self.p4_2.forward(&p4)?;

        let p3_lateral = self.p3_1.forward(c3)?;
        let p3_out = self.p3_2.forward(&p3_lateral.broadcast_add(&p4_upsampled)?)?;
        Ok((p3_out, p4_out))
    }
}

struct MultiHeadAttention {
    q_proj: Linear,
    k_proj: Linear,
    v_proj: Linear,
    out_proj: Linear,
    heads: usize,
    hidden: usize,
}

impl MultiHeadAttention {
    fn new(vb: VarBuilder<'_>, hidden: usize, heads: usize) -> CandleResult<Self> {
        let packed_weight = vb.get((3 * hidden, hidden), "in_proj_weight")?;
        let packed_bias = vb.get(3 * hidden, "in_proj_bias")?;
        let q_proj = Linear::new(
            packed_weight.narrow(0, 0, hidden)?,
            Some(packed_bias.narrow(0, 0, hidden)?),
        );
        let k_proj = Linear::new(
            packed_weight.narrow(0, hidden, hidden)?,
            Some(packed_bias.narrow(0, hidden, hidden)?),
        );
        let v_proj = Linear::new(
            packed_weight.narrow(0, 2 * hidden, hidden)?,
            Some(packed_bias.narrow(0, 2 * hidden, hidden)?),
        );
        let out_proj = linear(hidden, hidden, vb.pp("out_proj"))?;
        Ok(Self {
            q_proj,
            k_proj,
            v_proj,
            out_proj,
            heads,
            hidden,
        })
    }

    /// Batch-first equivalent of PyTorch MultiheadAttention; mask values are
    /// `0` for valid keys and `1` for padded keys.
    fn forward(
        &self,
        query: &Tensor,
        key: &Tensor,
        value: &Tensor,
        key_padding_mask: Option<&Tensor>,
    ) -> CandleResult<Tensor> {
        let (batch, query_len, _) = query.dims3()?;
        let (_, key_len, _) = key.dims3()?;
        let head_dim = self.hidden / self.heads;

        let q = self
            .q_proj
            .forward(query)?
            .reshape((batch, query_len, self.heads, head_dim))?
            .transpose(1, 2)?
            .contiguous()?;
        let k = self
            .k_proj
            .forward(key)?
            .reshape((batch, key_len, self.heads, head_dim))?
            .transpose(1, 2)?
            .contiguous()?;
        let v = self
            .v_proj
            .forward(value)?
            .reshape((batch, key_len, self.heads, head_dim))?
            .transpose(1, 2)?
            .contiguous()?;

        let mut scores = q
            .matmul(&k.transpose(2, 3)?.contiguous()?)?
            .broadcast_mul(&Tensor::new(
                (head_dim as f32).sqrt().recip(),
                query.device(),
            )?)?;
        if let Some(mask) = key_padding_mask {
            let mask_values = mask
                .flatten_all()?
                .to_vec1::<f32>()?
                .into_iter()
                .map(|value| if value > 0.5 { -10_000.0_f32 } else { 0.0 })
                .collect::<Vec<_>>();
            let mask = Tensor::from_vec(mask_values, (batch, 1, 1, key_len), query.device())?;
            scores = scores.broadcast_add(&mask)?;
        }

        let weights = candle_nn::ops::softmax(&scores, 3)?;
        let attended = weights
            .matmul(&v)?
            .transpose(1, 2)?
            .contiguous()?
            .reshape((batch, query_len, self.hidden))?;
        self.out_proj.forward(&attended)
    }
}

struct EncoderLayer {
    self_attn: MultiHeadAttention,
    linear1: Linear,
    linear2: Linear,
    norm1: LayerNorm,
    norm2: LayerNorm,
}

impl EncoderLayer {
    fn new(vb: VarBuilder<'_>) -> CandleResult<Self> {
        Ok(Self {
            self_attn: MultiHeadAttention::new(vb.pp("self_attn"), HIDDEN, HEADS)?,
            linear1: linear(HIDDEN, FEED_FORWARD, vb.pp("linear1"))?,
            linear2: linear(FEED_FORWARD, HIDDEN, vb.pp("linear2"))?,
            norm1: layer_norm(HIDDEN, 1e-5, vb.pp("norm1"))?,
            norm2: layer_norm(HIDDEN, 1e-5, vb.pp("norm2"))?,
        })
    }

    fn forward(&self, src: &Tensor, pos: &Tensor, mask: &Tensor) -> CandleResult<Tensor> {
        let qk = src.broadcast_add(pos)?;
        let attended = self.self_attn.forward(&qk, &qk, src, Some(mask))?;
        let src = self.norm1.forward(&src.broadcast_add(&attended)?)?;
        let feed_forward = self.linear2.forward(&self.linear1.forward(&src)?.relu()?)?;
        self.norm2.forward(&src.broadcast_add(&feed_forward)?)
    }
}

struct DecoderLayer {
    self_attn: MultiHeadAttention,
    cross_attn: MultiHeadAttention,
    linear1: Linear,
    linear2: Linear,
    norm1: LayerNorm,
    norm2: LayerNorm,
    norm3: LayerNorm,
}

impl DecoderLayer {
    fn new(vb: VarBuilder<'_>) -> CandleResult<Self> {
        Ok(Self {
            self_attn: MultiHeadAttention::new(vb.pp("self_attn"), HIDDEN, HEADS)?,
            cross_attn: MultiHeadAttention::new(vb.pp("multihead_attn"), HIDDEN, HEADS)?,
            linear1: linear(HIDDEN, FEED_FORWARD, vb.pp("linear1"))?,
            linear2: linear(FEED_FORWARD, HIDDEN, vb.pp("linear2"))?,
            norm1: layer_norm(HIDDEN, 1e-5, vb.pp("norm1"))?,
            norm2: layer_norm(HIDDEN, 1e-5, vb.pp("norm2"))?,
            norm3: layer_norm(HIDDEN, 1e-5, vb.pp("norm3"))?,
        })
    }

    fn forward(
        &self,
        tgt: &Tensor,
        query_pos: &Tensor,
        memory: &Tensor,
        memory_pos: &Tensor,
        memory_mask: &Tensor,
    ) -> CandleResult<Tensor> {
        let qk = tgt.broadcast_add(query_pos)?;
        let attended = self.self_attn.forward(&qk, &qk, tgt, None)?;
        let tgt = self.norm1.forward(&tgt.broadcast_add(&attended)?)?;

        let query = tgt.broadcast_add(query_pos)?;
        let key = memory.broadcast_add(memory_pos)?;
        let attended = self
            .cross_attn
            .forward(&query, &key, memory, Some(memory_mask))?;
        let tgt = self.norm2.forward(&tgt.broadcast_add(&attended)?)?;

        let feed_forward = self.linear2.forward(&self.linear1.forward(&tgt)?.relu()?)?;
        self.norm3.forward(&tgt.broadcast_add(&feed_forward)?)
    }
}

struct PointQueryBranch {
    class_embed: Linear,
    coordinate_mlp: [Linear; 3],
    decoder_layers: Vec<DecoderLayer>,
    decoder_norm: LayerNorm,
    stride: usize,
    query_window_h: usize,
    query_window_w: usize,
    memory_window_h: usize,
    memory_window_w: usize,
}

impl PointQueryBranch {
    fn new(
        vb: VarBuilder<'_>,
        stride: usize,
        query_window_h: usize,
        query_window_w: usize,
        memory_divisor: usize,
    ) -> CandleResult<Self> {
        let coordinate = vb.pp("coord_embed").pp("layers");
        let decoder = vb.pp("transformer").pp("decoder");
        let decoder_layers = (0..2)
            .map(|index| DecoderLayer::new(decoder.pp("layers").pp(index)))
            .collect::<CandleResult<Vec<_>>>()?;
        Ok(Self {
            class_embed: linear(HIDDEN, NUM_CLASSES_WITH_BACKGROUND, vb.pp("class_embed"))?,
            coordinate_mlp: [
                linear(HIDDEN, HIDDEN, coordinate.pp("0"))?,
                linear(HIDDEN, HIDDEN, coordinate.pp("1"))?,
                linear(HIDDEN, COORDINATE_DIM, coordinate.pp("2"))?,
            ],
            decoder_layers,
            decoder_norm: layer_norm(HIDDEN, 1e-5, decoder.pp("norm"))?,
            stride,
            query_window_h,
            query_window_w,
            memory_window_h: query_window_h / memory_divisor,
            memory_window_w: query_window_w / memory_divisor,
        })
    }

    #[allow(clippy::too_many_arguments)]
    fn infer(
        &self,
        encoded: &Tensor,
        memory_pos: &Tensor,
        memory_mask: &Tensor,
        query_features: &Tensor,
        div: &[f32],
        canvas_h: usize,
        canvas_w: usize,
        valid_h: usize,
        valid_w: usize,
        threshold: f32,
        device: &Device,
    ) -> CandleResult<Vec<ModelPoint>> {
        let (_, _, grid_h, grid_w) = query_features.dims4()?;
        if grid_h != canvas_h / self.stride || grid_w != canvas_w / self.stride {
            candle_core::bail!(
                "query grid mismatch: stride={} grid={}x{} canvas={}x{}",
                self.stride,
                grid_w,
                grid_h,
                canvas_w,
                canvas_h
            );
        }
        if div.len() != grid_h * grid_w {
            candle_core::bail!("quadtree split grid has an unexpected size")
        }

        let query_pos_data = query_position_embedding(
            grid_h,
            grid_w,
            self.stride,
            canvas_h,
            canvas_w,
            valid_h,
            valid_w,
        );
        let query_pos = Tensor::from_vec(
            query_pos_data,
            (1, HIDDEN, grid_h, grid_w),
            device,
        )?;
        let point_data = normalized_query_points(
            grid_h,
            grid_w,
            self.stride,
            canvas_h,
            canvas_w,
        );
        let points_map = Tensor::from_vec(point_data, (1, 2, grid_h, grid_w), device)?;

        let query_pos_windows = window_partition(
            &query_pos,
            self.query_window_h,
            self.query_window_w,
        )?;
        let query_feature_windows = window_partition(
            query_features,
            self.query_window_h,
            self.query_window_w,
        )?;
        let point_windows = window_partition(
            &points_map,
            self.query_window_h,
            self.query_window_w,
        )?;
        let selected = selected_windows(
            div,
            grid_h,
            grid_w,
            self.query_window_h,
            self.query_window_w,
        );
        if selected.is_empty() {
            return Ok(Vec::new());
        }
        let selected_count = selected.len();
        let indices = Tensor::from_vec(selected, (selected_count,), device)?;
        let query_pos = query_pos_windows.index_select(&indices, 0)?;
        let mut tgt = query_feature_windows.index_select(&indices, 0)?;
        let points = point_windows.index_select(&indices, 0)?;

        let (memory_h, memory_w) = encoded.dims4().map(|dims| (dims.2, dims.3))?;
        if memory_h % self.memory_window_h != 0 || memory_w % self.memory_window_w != 0 {
            candle_core::bail!("memory dimensions are not divisible by decoder window size")
        }
        let memory_windows = window_partition(
            encoded,
            self.memory_window_h,
            self.memory_window_w,
        )?
        .index_select(&indices, 0)?;
        let memory_pos_windows = window_partition(
            memory_pos,
            self.memory_window_h,
            self.memory_window_w,
        )?
        .index_select(&indices, 0)?;
        let memory_mask_windows = window_partition(
            memory_mask,
            self.memory_window_h,
            self.memory_window_w,
        )?
        .squeeze(2)?
        .index_select(&indices, 0)?
        .contiguous()?;

        for layer in &self.decoder_layers {
            tgt = layer.forward(
                &tgt,
                &query_pos,
                &memory_windows,
                &memory_pos_windows,
                &memory_mask_windows,
            )?;
        }
        let hidden = self.decoder_norm.forward(&tgt)?;

        let logits = self.class_embed.forward(&hidden)?.flatten_all()?.to_vec1::<f32>()?;
        let mut offsets = self.coordinate_mlp[0].forward(&hidden)?.relu()?;
        offsets = self.coordinate_mlp[1].forward(&offsets)?.relu()?;
        offsets = self.coordinate_mlp[2].forward(&offsets)?;
        offsets = candle_nn::ops::sigmoid(&offsets)?;
        offsets = ((&offsets - 0.5)? * 2.0)?;

        let offset_y = offsets
            .narrow(2, 0, 1)?
            .affine(256.0 / canvas_h as f64, 0.0)?;
        let offset_x = offsets
            .narrow(2, 1, 1)?
            .affine(256.0 / canvas_w as f64, 0.0)?;
        let offsets = Tensor::cat(&[&offset_y, &offset_x], 2)?;
        let points = points.broadcast_add(&offsets)?.flatten_all()?.to_vec1::<f32>()?;

        let num_queries = points.len() / 2;
        if logits.len() != num_queries * NUM_CLASSES_WITH_BACKGROUND {
            candle_core::bail!("PET class head and point head returned incompatible shapes")
        }
        let mut kept = Vec::new();
        for query in 0..num_queries {
            let l0 = logits[2 * query];
            let l1 = logits[2 * query + 1];
            // softmax([l0, l1])[1] = sigmoid(l1 - l0)
            let score = 1.0 / (1.0 + (l0 - l1).exp());
            if score > threshold {
                kept.push([points[2 * query], points[2 * query + 1]]);
            }
        }
        Ok(kept)
    }
}

fn position_encoding_values(
    y: usize,
    x: usize,
    height: usize,
    width: usize,
    valid_h: usize,
    valid_w: usize,
) -> ([f32; HIDDEN / 2], [f32; HIDDEN / 2]) {
    // PositionEmbeddingSine uses cumulative sums of the not-padded mask.
    // For a top-left anchored rectangle this gives the clamped cumulative
    // coordinate in one axis, with the other axis zeroed outside its valid
    // denominator exactly as the Python implementation does.
    let y_embed = if x < valid_w && valid_h > 0 {
        (y + 1).min(valid_h) as f64 / (valid_h as f64 + 1e-6) * POSITION_SCALE
    } else {
        0.0
    };
    let x_embed = if y < valid_h && valid_w > 0 {
        (x + 1).min(valid_w) as f64 / (valid_w as f64 + 1e-6) * POSITION_SCALE
    } else {
        0.0
    };
    let _ = (height, width); // documented by arguments; dimensions bound callers' coordinates.

    let mut pos_y = [0.0f32; HIDDEN / 2];
    let mut pos_x = [0.0f32; HIDDEN / 2];
    for index in 0..HIDDEN / 2 {
        let dim = POSITION_TEMPERATURE.powf((2 * (index / 2)) as f64 / (HIDDEN / 2) as f64);
        let y_phase = y_embed / dim;
        let x_phase = x_embed / dim;
        if index % 2 == 0 {
            pos_y[index] = y_phase.sin() as f32;
            pos_x[index] = x_phase.sin() as f32;
        } else {
            pos_y[index] = y_phase.cos() as f32;
            pos_x[index] = x_phase.cos() as f32;
        }
    }
    (pos_y, pos_x)
}

fn sine_position_embedding(
    height: usize,
    width: usize,
    valid_h: usize,
    valid_w: usize,
    device: &Device,
) -> CandleResult<Tensor> {
    let plane = height * width;
    let mut data = vec![0.0f32; HIDDEN * plane];
    for y in 0..height {
        for x in 0..width {
            let (pos_y, pos_x) = position_encoding_values(y, x, height, width, valid_h, valid_w);
            let pixel = y * width + x;
            for channel in 0..HIDDEN / 2 {
                data[channel * plane + pixel] = pos_y[channel];
                data[(channel + HIDDEN / 2) * plane + pixel] = pos_x[channel];
            }
        }
    }
    Tensor::from_vec(data, (1, HIDDEN, height, width), device)
}

fn query_position_embedding(
    grid_h: usize,
    grid_w: usize,
    stride: usize,
    canvas_h: usize,
    canvas_w: usize,
    valid_h: usize,
    valid_w: usize,
) -> Vec<f32> {
    let plane = grid_h * grid_w;
    let mut data = vec![0.0f32; HIDDEN * plane];
    for query_y in 0..grid_h {
        let y = query_y * stride + stride / 2;
        for query_x in 0..grid_w {
            let x = query_x * stride + stride / 2;
            let (pos_y, pos_x) = position_encoding_values(y, x, canvas_h, canvas_w, valid_h, valid_w);
            let index = query_y * grid_w + query_x;
            for channel in 0..HIDDEN / 2 {
                data[channel * plane + index] = pos_y[channel];
                data[(channel + HIDDEN / 2) * plane + index] = pos_x[channel];
            }
        }
    }
    data
}

fn normalized_query_points(
    grid_h: usize,
    grid_w: usize,
    stride: usize,
    canvas_h: usize,
    canvas_w: usize,
) -> Vec<f32> {
    let plane = grid_h * grid_w;
    let mut data = vec![0.0f32; 2 * plane];
    for query_y in 0..grid_h {
        let y = query_y * stride + stride / 2;
        for query_x in 0..grid_w {
            let x = query_x * stride + stride / 2;
            let index = query_y * grid_w + query_x;
            data[index] = y as f32 / canvas_h as f32;
            data[plane + index] = x as f32 / canvas_w as f32;
        }
    }
    data
}

fn padding_mask(
    height: usize,
    width: usize,
    valid_h: usize,
    valid_w: usize,
    device: &Device,
) -> CandleResult<Tensor> {
    let mut data = vec![1.0f32; height * width];
    for y in 0..valid_h.min(height) {
        for x in 0..valid_w.min(width) {
            data[y * width + x] = 0.0;
        }
    }
    Tensor::from_vec(data, (1, 1, height, width), device)
}

/// Partition `[B,C,H,W]` maps in the same row-major order as the PET Python
/// `window_partition`, returning `[B*num_windows, window_h*window_w, C]`.
fn window_partition(input: &Tensor, window_h: usize, window_w: usize) -> CandleResult<Tensor> {
    let (batch, channels, height, width) = input.dims4()?;
    if height % window_h != 0 || width % window_w != 0 {
        candle_core::bail!(
            "window size {window_h}x{window_w} does not divide input {width}x{height}"
        );
    }
    input
        .permute((0, 2, 3, 1))?
        .contiguous()?
        .reshape((
            batch,
            height / window_h,
            window_h,
            width / window_w,
            window_w,
            channels,
        ))?
        .permute((0, 1, 3, 2, 4, 5))?
        .contiguous()?
        .reshape((
            batch * (height / window_h) * (width / window_w),
            window_h * window_w,
            channels,
        ))
}

fn window_reverse(
    windows: &Tensor,
    window_h: usize,
    window_w: usize,
    height: usize,
    width: usize,
) -> CandleResult<Tensor> {
    let (window_count, sequence, channels) = windows.dims3()?;
    if sequence != window_h * window_w {
        candle_core::bail!("window sequence length does not match its rectangle")
    }
    if height % window_h != 0 || width % window_w != 0 {
        candle_core::bail!("window size does not divide the feature map")
    }
    let windows_per_image = (height / window_h) * (width / window_w);
    if window_count % windows_per_image != 0 {
        candle_core::bail!("window count does not match feature-map dimensions")
    }
    let batch = window_count / windows_per_image;
    windows
        .contiguous()?
        .reshape((
            batch,
            height / window_h,
            width / window_w,
            window_h,
            window_w,
            channels,
        ))?
        .permute((0, 1, 3, 2, 4, 5))?
        .contiguous()?
        .reshape((batch, height, width, channels))?
        .permute((0, 3, 1, 2))?
        .contiguous()
}

fn selected_windows(
    div: &[f32],
    grid_h: usize,
    grid_w: usize,
    window_h: usize,
    window_w: usize,
) -> Vec<u32> {
    let mut selected = Vec::new();
    let windows_per_row = grid_w / window_w;
    for window_y in 0..(grid_h / window_h) {
        for window_x in 0..windows_per_row {
            let mut should_keep = false;
            'cells: for y in 0..window_h {
                let row_start = (window_y * window_h + y) * grid_w + window_x * window_w;
                for x in 0..window_w {
                    if div[row_start + x] > 0.5 {
                        should_keep = true;
                        break 'cells;
                    }
                }
            }
            if should_keep {
                selected.push((window_y * windows_per_row + window_x) as u32);
            }
        }
    }
    selected
}

fn ceil_div(value: usize, divisor: usize) -> usize {
    value.saturating_add(divisor - 1) / divisor
}
