// cube_test.rs - Simple rotating cube renderer for pipeline validation
// Minimal implementation to verify Cloud Run → Browser pipeline works

use anyhow::{anyhow, Context, Result};
use bytemuck::{Pod, Zeroable};
use image::{ImageBuffer, ImageFormat, Rgba};
use log::info;
use std::io::Write;
use std::path::Path;
use std::sync::Arc;
use std::time::{Duration, Instant};
use wgpu::util::DeviceExt;

use crate::error_handling::{padded_bytes_per_row, unpad_rows, validate_format_features};

const CUBE_TEST_WGSL: &str = include_str!(concat!(
    env!("CARGO_MANIFEST_DIR"),
    "/src/shaders/cube_test.wgsl"
));

const WORKGROUP_X: u32 = 8;
const WORKGROUP_Y: u32 = 8;

/// Cube test uniforms (32 bytes, matches shader)
#[repr(C, align(16))]
#[derive(Debug, Copy, Clone, Pod, Zeroable)]
struct CubeUniforms {
    time: f32,
    aspect_ratio: f32,
    fov: f32,
    _padding: f32,
}

impl Default for CubeUniforms {
    fn default() -> Self {
        Self {
            time: 0.0,
            aspect_ratio: 1.0,
            fov: 45.0,
            _padding: 0.0,
        }
    }
}

/// Cube test renderer - minimal compute shader based renderer
pub struct CubeTestRenderer {
    device: Arc<wgpu::Device>,
    queue: Arc<wgpu::Queue>,

    // Pipeline
    compute_pipeline: wgpu::ComputePipeline,

    // Resources
    uniform_buffer: wgpu::Buffer,
    vertex_buffer: wgpu::Buffer,
    edge_buffer: wgpu::Buffer,
    output: wgpu::Texture,
    bind_group: wgpu::BindGroup,

    // State
    width: u32,
    height: u32,
    uniforms: CubeUniforms,
    start_time: Instant,
}

impl CubeTestRenderer {
    pub async fn new(width: u32, height: u32, use_vulkan: bool) -> Result<Self> {
        anyhow::ensure!(width > 0 && height > 0, "Invalid dimensions: {}x{}", width, height);

        let backends = if use_vulkan {
            wgpu::Backends::VULKAN
        } else {
            wgpu::Backends::PRIMARY
        };

        let instance = wgpu::Instance::new(wgpu::InstanceDescriptor {
            backends,
            dx12_shader_compiler: Default::default(),
            flags: wgpu::InstanceFlags::empty(),
            gles_minor_version: wgpu::Gles3MinorVersion::Automatic,
        });

        let adapter = instance
            .request_adapter(&wgpu::RequestAdapterOptions {
                power_preference: wgpu::PowerPreference::HighPerformance,
                compatible_surface: None,
                force_fallback_adapter: false,
            })
            .await
            .context("No suitable GPU adapter found")?;

        info!("Using GPU: {}", adapter.get_info().name);

        let limits = adapter.limits();
        anyhow::ensure!(
            width <= limits.max_texture_dimension_2d && height <= limits.max_texture_dimension_2d,
            "Requested {}x{} exceeds device limit {}",
            width,
            height,
            limits.max_texture_dimension_2d
        );

        let (device, queue) = adapter
            .request_device(
                &wgpu::DeviceDescriptor {
                    label: Some("CubeTest Device"),
                    required_features: wgpu::Features::empty(),
                    required_limits: wgpu::Limits {
                        max_texture_dimension_2d: width.max(height),
                        ..Default::default()
                    },
                    memory_hints: Default::default(),
                },
                None,
            )
            .await
            .context("Failed to create GPU device")?;

        let device = Arc::new(device);
        let queue = Arc::new(queue);

        // Set up error handler
        device.on_uncaptured_error(Box::new(|error| {
            log::error!("WebGPU Error in CubeTest: {:?}", error);
        }));

        // Validate format support
        validate_format_features(&device, wgpu::TextureFormat::Rgba8Unorm, "STORAGE_READ_WRITE")
            .context("Rgba8Unorm not supported for storage")?;

        // Create shader module
        let shader = device.create_shader_module(wgpu::ShaderModuleDescriptor {
            label: Some("Cube Test Shader"),
            source: wgpu::ShaderSource::Wgsl(CUBE_TEST_WGSL.into()),
        });

        // Bind group layout
        let bind_group_layout = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
            label: Some("Cube Test BGL"),
            entries: &[
                // @binding(0): uniforms
                wgpu::BindGroupLayoutEntry {
                    binding: 0,
                    visibility: wgpu::ShaderStages::COMPUTE,
                    ty: wgpu::BindingType::Buffer {
                        ty: wgpu::BufferBindingType::Uniform,
                        has_dynamic_offset: false,
                        min_binding_size: Some(std::num::NonZeroU64::new(16).unwrap()),
                    },
                    count: None,
                },
                // @binding(1): output_texture
                wgpu::BindGroupLayoutEntry {
                    binding: 1,
                    visibility: wgpu::ShaderStages::COMPUTE,
                    ty: wgpu::BindingType::StorageTexture {
                        access: wgpu::StorageTextureAccess::WriteOnly,
                        format: wgpu::TextureFormat::Rgba8Unorm,
                        view_dimension: wgpu::TextureViewDimension::D2,
                    },
                    count: None,
                },
                // @binding(2): vertices storage buffer
                wgpu::BindGroupLayoutEntry {
                    binding: 2,
                    visibility: wgpu::ShaderStages::COMPUTE,
                    ty: wgpu::BindingType::Buffer {
                        ty: wgpu::BufferBindingType::Storage { read_only: true },
                        has_dynamic_offset: false,
                        min_binding_size: None,
                    },
                    count: None,
                },
                // @binding(3): edges storage buffer
                wgpu::BindGroupLayoutEntry {
                    binding: 3,
                    visibility: wgpu::ShaderStages::COMPUTE,
                    ty: wgpu::BindingType::Buffer {
                        ty: wgpu::BufferBindingType::Storage { read_only: true },
                        has_dynamic_offset: false,
                        min_binding_size: None,
                    },
                    count: None,
                },
            ],
        });

        // Pipeline layout
        let pipeline_layout = device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor {
            label: Some("Cube Test PL"),
            bind_group_layouts: &[&bind_group_layout],
            push_constant_ranges: &[],
        });

        // Compute pipeline
        let compute_pipeline = device.create_compute_pipeline(&wgpu::ComputePipelineDescriptor {
            label: Some("Cube Test Pipeline"),
            layout: Some(&pipeline_layout),
            module: &shader,
            entry_point: "main",
            compilation_options: Default::default(),
            cache: None,
        });

        // Create uniforms
        let mut uniforms = CubeUniforms::default();
        uniforms.aspect_ratio = width as f32 / height as f32;

        let uniform_buffer = device.create_buffer_init(&wgpu::util::BufferInitDescriptor {
            label: Some("Cube Uniforms"),
            contents: bytemuck::bytes_of(&uniforms),
            usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
        });

        // Create vertex buffer (8 vertices of a unit cube)
        let cube_vertices: [f32; 24] = [
            -0.5, -0.5, -0.5, // 0: back-bottom-left
             0.5, -0.5, -0.5, // 1: back-bottom-right
             0.5,  0.5, -0.5, // 2: back-top-right
            -0.5,  0.5, -0.5, // 3: back-top-left
            -0.5, -0.5,  0.5, // 4: front-bottom-left
             0.5, -0.5,  0.5, // 5: front-bottom-right
             0.5,  0.5,  0.5, // 6: front-top-right
            -0.5,  0.5,  0.5, // 7: front-top-left
        ];
        let vertex_buffer = device.create_buffer_init(&wgpu::util::BufferInitDescriptor {
            label: Some("Cube Vertices"),
            contents: bytemuck::cast_slice(&cube_vertices),
            usage: wgpu::BufferUsages::STORAGE,
        });

        // Create edge buffer (12 edges as pairs of vertex indices)
        let cube_edges: [u32; 24] = [
            // Back face
            0, 1,  1, 2,  2, 3,  3, 0,
            // Front face
            4, 5,  5, 6,  6, 7,  7, 4,
            // Connecting edges
            0, 4,  1, 5,  2, 6,  3, 7,
        ];
        let edge_buffer = device.create_buffer_init(&wgpu::util::BufferInitDescriptor {
            label: Some("Cube Edges"),
            contents: bytemuck::cast_slice(&cube_edges),
            usage: wgpu::BufferUsages::STORAGE,
        });

        // Create output texture
        let output = device.create_texture(&wgpu::TextureDescriptor {
            label: Some("Cube Output"),
            size: wgpu::Extent3d {
                width,
                height,
                depth_or_array_layers: 1,
            },
            mip_level_count: 1,
            sample_count: 1,
            dimension: wgpu::TextureDimension::D2,
            format: wgpu::TextureFormat::Rgba8Unorm,
            usage: wgpu::TextureUsages::STORAGE_BINDING | wgpu::TextureUsages::COPY_SRC,
            view_formats: &[],
        });

        // Create bind group
        let bind_group = device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: Some("Cube Test BG"),
            layout: &bind_group_layout,
            entries: &[
                wgpu::BindGroupEntry {
                    binding: 0,
                    resource: uniform_buffer.as_entire_binding(),
                },
                wgpu::BindGroupEntry {
                    binding: 1,
                    resource: wgpu::BindingResource::TextureView(
                        &output.create_view(&Default::default()),
                    ),
                },
                wgpu::BindGroupEntry {
                    binding: 2,
                    resource: vertex_buffer.as_entire_binding(),
                },
                wgpu::BindGroupEntry {
                    binding: 3,
                    resource: edge_buffer.as_entire_binding(),
                },
            ],
        });

        Ok(Self {
            device,
            queue,
            compute_pipeline,
            uniform_buffer,
            vertex_buffer,
            edge_buffer,
            output,
            bind_group,
            width,
            height,
            uniforms,
            start_time: Instant::now(),
        })
    }

    /// Render a single frame with the given time value
    pub fn render_frame(&mut self, time: f32) -> Result<()> {
        // Update uniforms
        self.uniforms.time = time;
        self.queue.write_buffer(
            &self.uniform_buffer,
            0,
            bytemuck::bytes_of(&self.uniforms),
        );

        // Create command encoder
        let mut encoder = self.device.create_command_encoder(&wgpu::CommandEncoderDescriptor {
            label: Some("Cube Render Encoder"),
        });

        // Compute pass
        {
            let mut cpass = encoder.begin_compute_pass(&wgpu::ComputePassDescriptor {
                label: Some("Cube Render Pass"),
                timestamp_writes: None,
            });
            cpass.set_pipeline(&self.compute_pipeline);
            cpass.set_bind_group(0, &self.bind_group, &[]);

            let gx = (self.width + WORKGROUP_X - 1) / WORKGROUP_X;
            let gy = (self.height + WORKGROUP_Y - 1) / WORKGROUP_Y;
            cpass.dispatch_workgroups(gx, gy, 1);
        }

        self.queue.submit(Some(encoder.finish()));
        Ok(())
    }

    /// Render at current elapsed time since creation
    pub fn render_frame_auto(&mut self) -> Result<()> {
        let elapsed = self.start_time.elapsed().as_secs_f32();
        self.render_frame(elapsed)
    }

    /// Save current output texture to PNG file
    pub async fn save_image<P: AsRef<Path>>(&self, path: P) -> Result<()> {
        let path = path.as_ref();
        if let Some(parent) = path.parent() {
            tokio::fs::create_dir_all(parent)
                .await
                .with_context(|| format!("Failed to create {}", parent.display()))?;
        }

        let png = self.save_image_to_buffer().await?;
        tokio::fs::write(path, &png)
            .await
            .with_context(|| format!("Failed writing PNG {}", path.display()))?;

        info!("Saved cube test image to {}", path.display());
        Ok(())
    }

    /// Encode current output texture as PNG bytes (for HTTP server)
    pub async fn save_image_to_buffer(&self) -> Result<Vec<u8>> {
        // Create staging buffer with padded rows
        let bpr_unpadded = self.width * 4;
        let bpr_padded = padded_bytes_per_row(self.width, 4);
        let size = (bpr_padded as u64) * (self.height as u64);

        let staging = self.device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("Cube Readback Buffer"),
            size,
            usage: wgpu::BufferUsages::MAP_READ | wgpu::BufferUsages::COPY_DST,
            mapped_at_creation: false,
        });

        // Copy texture to buffer
        let mut encoder = self.device.create_command_encoder(&wgpu::CommandEncoderDescriptor {
            label: Some("Cube Copy Encoder"),
        });

        encoder.copy_texture_to_buffer(
            wgpu::ImageCopyTexture {
                texture: &self.output,
                mip_level: 0,
                origin: wgpu::Origin3d::ZERO,
                aspect: wgpu::TextureAspect::All,
            },
            wgpu::ImageCopyBuffer {
                buffer: &staging,
                layout: wgpu::ImageDataLayout {
                    offset: 0,
                    bytes_per_row: Some(bpr_padded),
                    rows_per_image: Some(self.height),
                },
            },
            wgpu::Extent3d {
                width: self.width,
                height: self.height,
                depth_or_array_layers: 1,
            },
        );

        self.queue.submit(Some(encoder.finish()));

        // Map buffer async
        let slice = staging.slice(..);
        let (tx, mut rx) = tokio::sync::oneshot::channel();
        slice.map_async(wgpu::MapMode::Read, move |res| {
            tx.send(res).ok();
        });

        // Poll device until mapping completes
        let map_res = tokio::time::timeout(Duration::from_secs(10), async {
            loop {
                self.device.poll(wgpu::Maintain::Poll);
                if let Ok(res) = rx.try_recv() {
                    break res;
                }
                tokio::time::sleep(Duration::from_millis(5)).await;
            }
        })
        .await
        .map_err(|_| anyhow!("Timed out mapping readback buffer"))??;

        // Read and unpad data
        let padded = slice.get_mapped_range();
        let raw = unpad_rows(&padded, self.width, self.height, 4);
        drop(padded);
        staging.unmap();

        // Y-flip to conventional image top-left origin
        let row = (self.width * 4) as usize;
        let mut flipped = vec![0u8; raw.len()];
        for y in 0..(self.height as usize) {
            let src_y = (self.height as usize - 1) - y;
            flipped[y * row..y * row + row]
                .copy_from_slice(&raw[src_y * row..src_y * row + row]);
        }

        // Encode PNG
        let img = ImageBuffer::<Rgba<u8>, _>::from_raw(self.width, self.height, flipped)
            .ok_or_else(|| anyhow!("Failed to create image buffer"))?;
        let mut png = Vec::new();
        img.write_to(&mut std::io::Cursor::new(&mut png), ImageFormat::Png)?;
        Ok(png)
    }

    /// Get dimensions
    pub fn dimensions(&self) -> (u32, u32) {
        (self.width, self.height)
    }
}
