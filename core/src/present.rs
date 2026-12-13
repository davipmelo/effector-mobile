//! Shows a rendered texture on screen without reading it back: a wgpu surface on the app's
//! `CAMetalLayer`. The app decides where the image goes (`rect`, in the layer's pixels), so
//! zooming and panning only redraw; they never re-render the stack.
//!
//! The working textures hold sRGB-encoded values (as the desktop shows them), so the surface is a
//! plain (non-sRGB) 8-bit format: values go to the screen as they are and the layer is tagged sRGB
//! by the app.

use crate::gpu::{T, gpu};

const SHADER: &str = r#"
struct U {
    rect: vec4<f32>,   // x, y, w, h of the image in the surface (pixels)
    info: vec4<f32>,   // has image (0/1), texture w, texture h, -
    bg: vec4<f32>,
};
@group(0) @binding(0) var<uniform> u: U;
@group(0) @binding(1) var tex: texture_2d<f32>;
@group(0) @binding(2) var smp: sampler;

@vertex
fn vs(@builtin(vertex_index) i: u32) -> @builtin(position) vec4<f32> {
    let p = vec2<f32>(f32((i << 1u) & 2u), f32(i & 2u));
    return vec4<f32>(p * 2.0 - 1.0, 0.0, 1.0);
}

@fragment
fn fs(@builtin(position) pos: vec4<f32>) -> @location(0) vec4<f32> {
    let uv = (pos.xy - u.rect.xy) / u.rect.zw;
    if (u.info.x < 0.5 || uv.x < 0.0 || uv.y < 0.0 || uv.x > 1.0 || uv.y > 1.0) {
        return vec4<f32>(u.bg.rgb, 1.0);
    }
    // when the image is shown smaller than its pixels, average 4 samples (less shimmer on grain,
    // dither and other fine patterns)
    let texel = 1.0 / u.info.yz;
    let k = max(u.info.yz / u.rect.zw, vec2<f32>(1.0)) * 0.25 * texel;
    var c = textureSampleLevel(tex, smp, uv + vec2<f32>(-k.x, -k.y), 0.0);
    c += textureSampleLevel(tex, smp, uv + vec2<f32>(k.x, -k.y), 0.0);
    c += textureSampleLevel(tex, smp, uv + vec2<f32>(-k.x, k.y), 0.0);
    c += textureSampleLevel(tex, smp, uv + vec2<f32>(k.x, k.y), 0.0);
    c *= 0.25;
    let a = clamp(c.a, 0.0, 1.0);
    return vec4<f32>(mix(u.bg.rgb, clamp(c.rgb, vec3<f32>(0.0), vec3<f32>(1.0)), a), 1.0);
}
"#;

pub struct Presenter {
    surface: wgpu::Surface<'static>,
    config: wgpu::SurfaceConfiguration,
    pipeline: wgpu::RenderPipeline,
    layout: wgpu::BindGroupLayout,
    sampler: wgpu::Sampler,
    uniforms: wgpu::Buffer,
}

impl Presenter {
    /// # Safety
    /// `layer` must be a `CAMetalLayer` that outlives the presenter.
    pub unsafe fn new(layer: *mut std::ffi::c_void, width: u32, height: u32) -> Result<Presenter, String> {
        let g = gpu();
        let instance = crate::gpu::instance().ok_or("GPU not initialised")?;
        let surface = unsafe { instance.create_surface_unsafe(wgpu::SurfaceTargetUnsafe::CoreAnimationLayer(layer)) }.map_err(|e| format!("surface: {e}"))?;
        let adapter_caps = pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions {
            power_preference: wgpu::PowerPreference::HighPerformance,
            compatible_surface: Some(&surface),
            ..Default::default()
        }))
        .map(|a| surface.get_capabilities(&a))
        .map_err(|e| format!("adapter: {e}"))?;
        let format = [wgpu::TextureFormat::Bgra8Unorm, wgpu::TextureFormat::Rgba8Unorm]
            .into_iter()
            .find(|f| adapter_caps.formats.contains(f))
            .or_else(|| adapter_caps.formats.iter().copied().find(|f| !f.is_srgb()))
            .ok_or("no plain surface format")?;
        let config = wgpu::SurfaceConfiguration {
            usage: wgpu::TextureUsages::RENDER_ATTACHMENT,
            format,
            width: width.max(1),
            height: height.max(1),
            present_mode: wgpu::PresentMode::Fifo,
            desired_maximum_frame_latency: 2,
            alpha_mode: wgpu::CompositeAlphaMode::Opaque,
            view_formats: vec![],
            // sRGB for an 8-bit format: the layer shows our sRGB values as they are
            color_space: wgpu::SurfaceColorSpace::Auto,
        };
        surface.configure(&g.device, &config);
        let module = g.device.create_shader_module(wgpu::ShaderModuleDescriptor { label: Some("present"), source: wgpu::ShaderSource::Wgsl(SHADER.into()) });
        let layout = g.device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
            label: Some("present"),
            entries: &[
                wgpu::BindGroupLayoutEntry {
                    binding: 0,
                    visibility: wgpu::ShaderStages::FRAGMENT,
                    ty: wgpu::BindingType::Buffer { ty: wgpu::BufferBindingType::Uniform, has_dynamic_offset: false, min_binding_size: None },
                    count: None,
                },
                wgpu::BindGroupLayoutEntry {
                    binding: 1,
                    visibility: wgpu::ShaderStages::FRAGMENT,
                    ty: wgpu::BindingType::Texture {
                        sample_type: wgpu::TextureSampleType::Float { filterable: true },
                        view_dimension: wgpu::TextureViewDimension::D2,
                        multisampled: false,
                    },
                    count: None,
                },
                wgpu::BindGroupLayoutEntry { binding: 2, visibility: wgpu::ShaderStages::FRAGMENT, ty: wgpu::BindingType::Sampler(wgpu::SamplerBindingType::Filtering), count: None },
            ],
        });
        let pl = g.device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor { label: Some("present"), bind_group_layouts: &[Some(&layout)], immediate_size: 0 });
        let pipeline = g.device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
            label: Some("present"),
            layout: Some(&pl),
            vertex: wgpu::VertexState { module: &module, entry_point: Some("vs"), buffers: &[], compilation_options: Default::default() },
            fragment: Some(wgpu::FragmentState {
                module: &module,
                entry_point: Some("fs"),
                targets: &[Some(wgpu::ColorTargetState { format, blend: None, write_mask: wgpu::ColorWrites::ALL })],
                compilation_options: Default::default(),
            }),
            primitive: Default::default(),
            depth_stencil: None,
            multisample: Default::default(),
            multiview_mask: None,
            cache: None,
        });
        let sampler = g.device.create_sampler(&wgpu::SamplerDescriptor {
            mag_filter: wgpu::FilterMode::Linear,
            min_filter: wgpu::FilterMode::Linear,
            ..Default::default()
        });
        let uniforms = g.device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("present"),
            size: 48,
            usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
            mapped_at_creation: false,
        });
        Ok(Presenter { surface, config, pipeline, layout, sampler, uniforms })
    }

    pub fn resize(&mut self, width: u32, height: u32) {
        let (w, h) = (width.max(1), height.max(1));
        if (w, h) != (self.config.width, self.config.height) {
            self.config.width = w;
            self.config.height = h;
            self.surface.configure(&gpu().device, &self.config);
        }
    }

    /// Draws `tex` into `rect` (x, y, w, h in surface pixels) over `bg` (sRGB 0..1).
    pub fn draw(&mut self, tex: Option<&T>, rect: [f32; 4], bg: [f32; 3]) -> Result<(), String> {
        let g = gpu();
        let frame = match self.surface.get_current_texture() {
            wgpu::CurrentSurfaceTexture::Success(f) | wgpu::CurrentSurfaceTexture::Suboptimal(f) => f,
            wgpu::CurrentSurfaceTexture::Outdated | wgpu::CurrentSurfaceTexture::Lost => {
                self.surface.configure(&g.device, &self.config);
                return Ok(());
            }
            other => return Err(format!("surface: {other:?}")),
        };
        let (tw, th) = tex.map(|t| (t.w as f32, t.h as f32)).unwrap_or((1.0, 1.0));
        let u: [f32; 12] = [rect[0], rect[1], rect[2].max(1.0), rect[3].max(1.0), if tex.is_some() { 1.0 } else { 0.0 }, tw, th, 0.0, bg[0], bg[1], bg[2], 1.0];
        g.queue.write_buffer(&self.uniforms, 0, bytemuck::cast_slice(&u));
        let view_tex = tex.cloned().unwrap_or_else(|| g.dummy_tex());
        let bind = g.device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: Some("present"),
            layout: &self.layout,
            entries: &[
                wgpu::BindGroupEntry { binding: 0, resource: self.uniforms.as_entire_binding() },
                wgpu::BindGroupEntry { binding: 1, resource: wgpu::BindingResource::TextureView(&view_tex.view) },
                wgpu::BindGroupEntry { binding: 2, resource: wgpu::BindingResource::Sampler(&self.sampler) },
            ],
        });
        let target = frame.texture.create_view(&Default::default());
        let mut enc = g.device.create_command_encoder(&Default::default());
        {
            let mut pass = enc.begin_render_pass(&wgpu::RenderPassDescriptor {
                label: Some("present"),
                color_attachments: &[Some(wgpu::RenderPassColorAttachment {
                    view: &target,
                    depth_slice: None,
                    resolve_target: None,
                    ops: wgpu::Operations { load: wgpu::LoadOp::Clear(wgpu::Color::BLACK), store: wgpu::StoreOp::Store },
                })],
                depth_stencil_attachment: None,
                timestamp_writes: None,
                occlusion_query_set: None,
                multiview_mask: None,
            });
            pass.set_pipeline(&self.pipeline);
            pass.set_bind_group(0, &bind, &[]);
            pass.draw(0..3, 0..1);
        }
        g.queue.submit([enc.finish()]);
        g.queue.present(frame);
        Ok(())
    }
}
