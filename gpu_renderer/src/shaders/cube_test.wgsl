// cube_test.wgsl - Simple rotating cube renderer for pipeline validation
// Minimal compute shader that renders a wireframe cube rotating in 3D space

// === UNIFORMS ===
struct CubeUniforms {
    time: f32,              // Animation time in seconds
    aspect_ratio: f32,      // width / height
    fov: f32,               // Field of view in degrees
    _padding: f32,          // Align to 16 bytes
}

@group(0) @binding(0) var<uniform> uniforms: CubeUniforms;
@group(0) @binding(1) var output_texture: texture_storage_2d<rgba8unorm, write>;
@group(0) @binding(2) var<storage, read> vertices: array<vec3<f32>>;
@group(0) @binding(3) var<storage, read> edges: array<vec2<u32>>;

// === CONSTANTS ===
const PI: f32 = 3.14159265359;
const EDGE_THICKNESS: f32 = 0.008; // Wireframe edge thickness

// === TRANSFORMATION MATRICES ===

fn rotation_x(angle: f32) -> mat3x3<f32> {
    let c = cos(angle);
    let s = sin(angle);
    return mat3x3<f32>(
        vec3<f32>(1.0, 0.0, 0.0),
        vec3<f32>(0.0, c, -s),
        vec3<f32>(0.0, s, c),
    );
}

fn rotation_y(angle: f32) -> mat3x3<f32> {
    let c = cos(angle);
    let s = sin(angle);
    return mat3x3<f32>(
        vec3<f32>(c, 0.0, s),
        vec3<f32>(0.0, 1.0, 0.0),
        vec3<f32>(-s, 0.0, c),
    );
}

fn rotation_z(angle: f32) -> mat3x3<f32> {
    let c = cos(angle);
    let s = sin(angle);
    return mat3x3<f32>(
        vec3<f32>(c, -s, 0.0),
        vec3<f32>(s, c, 0.0),
        vec3<f32>(0.0, 0.0, 1.0),
    );
}

// Combined rotation around all three axes
fn rotation_matrix(time: f32) -> mat3x3<f32> {
    // Rotate at different speeds on each axis for interesting motion
    let rx = rotation_x(time * 0.7);
    let ry = rotation_y(time * 0.5);
    let rz = rotation_z(time * 0.3);
    return rz * ry * rx;
}

// === PROJECTION ===

// Simple perspective projection
fn perspective_project(pos: vec3<f32>, fov_deg: f32, aspect: f32) -> vec3<f32> {
    // Camera at z = 3.0 looking at origin
    let camera_pos = vec3<f32>(0.0, 0.0, 3.0);
    let view_pos = pos - camera_pos;

    // Perspective divide
    let fov_rad = fov_deg * PI / 180.0;
    let f = 1.0 / tan(fov_rad * 0.5);

    if (view_pos.z >= 0.0) {
        return vec3<f32>(10.0, 10.0, 1.0); // Behind camera, offscreen
    }

    let proj_x = (view_pos.x * f / -view_pos.z) / aspect;
    let proj_y = view_pos.y * f / -view_pos.z;

    return vec3<f32>(proj_x, proj_y, -view_pos.z);
}

// Convert normalized device coordinates [-1,1] to pixel coordinates
fn ndc_to_pixel(ndc: vec2<f32>, dims: vec2<u32>) -> vec2<f32> {
    return vec2<f32>(
        (ndc.x * 0.5 + 0.5) * f32(dims.x),
        (ndc.y * 0.5 + 0.5) * f32(dims.y),
    );
}

// === LINE RENDERING ===

// Distance from point to line segment
fn point_to_segment_distance(p: vec2<f32>, a: vec2<f32>, b: vec2<f32>) -> f32 {
    let pa = p - a;
    let ba = b - a;
    let h = clamp(dot(pa, ba) / dot(ba, ba), 0.0, 1.0);
    return length(pa - ba * h);
}

// === MAIN COMPUTE SHADER ===

@compute @workgroup_size(8, 8)
fn main(@builtin(global_invocation_id) global_id: vec3<u32>) {
    let dims = textureDimensions(output_texture);
    if (global_id.x >= dims.x || global_id.y >= dims.y) {
        return;
    }

    // Current pixel position
    let pixel_pos = vec2<f32>(f32(global_id.x), f32(global_id.y));

    // Background color (dark gray)
    var color = vec3<f32>(0.1, 0.1, 0.15);
    var alpha = 1.0;

    // Get rotation matrix from time
    let rot = rotation_matrix(uniforms.time);

    // Transform and project all 8 cube vertices
    var projected: array<vec3<f32>, 8>;
    for (var i = 0u; i < 8u; i++) {
        let rotated = rot * vertices[i];
        projected[i] = perspective_project(rotated, uniforms.fov, uniforms.aspect_ratio);
    }

    // Check distance to each edge
    var min_dist = 1000.0;
    var edge_depth = 1000.0;

    for (var i = 0u; i < 12u; i++) {
        let edge = edges[i];
        let v0 = projected[edge.x];
        let v1 = projected[edge.y];

        // Skip edges behind camera
        if (v0.z < 0.1 || v1.z < 0.1) {
            continue;
        }

        // Convert to pixel coordinates
        let p0 = ndc_to_pixel(v0.xy, dims);
        let p1 = ndc_to_pixel(v1.xy, dims);

        // Calculate distance from pixel to edge
        let dist = point_to_segment_distance(pixel_pos, p0, p1);

        if (dist < min_dist) {
            min_dist = dist;
            edge_depth = (v0.z + v1.z) * 0.5; // Average depth
        }
    }

    // Draw edge if close enough
    let edge_width = EDGE_THICKNESS * f32(max(dims.x, dims.y));
    if (min_dist < edge_width) {
        // Anti-aliasing using smoothstep
        let edge_alpha = 1.0 - smoothstep(0.0, edge_width, min_dist);

        // Color based on depth (closer = brighter)
        let depth_factor = clamp((5.0 - edge_depth) / 3.0, 0.0, 1.0);
        let edge_color = mix(
            vec3<f32>(0.3, 0.5, 0.7),  // Far edges (blue-ish)
            vec3<f32>(0.7, 0.9, 1.0),  // Near edges (bright)
            depth_factor
        );

        // Blend edge with background
        color = mix(color, edge_color, edge_alpha);
    }

    // Add subtle grid pattern to background for depth reference
    let grid_size = 50.0;
    let grid_x = abs(fract(pixel_pos.x / grid_size) - 0.5);
    let grid_y = abs(fract(pixel_pos.y / grid_size) - 0.5);
    if (grid_x < 0.02 || grid_y < 0.02) {
        color = mix(color, vec3<f32>(0.15, 0.15, 0.2), 0.3);
    }

    // Write final color
    textureStore(output_texture, vec2<i32>(global_id.xy), vec4<f32>(color, alpha));
}
