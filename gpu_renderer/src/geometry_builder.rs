// geometry_builder.rs - 3D geometry generation for maze visualization
//
// Generates floor, wall, wall cap, and column geometry from maze data.
// Wall height = hexagon diameter, thickness = 5% of diameter.

use crate::types::{MazeCell, MazeData, Point3};
use std::collections::HashMap;

/// Material type identifiers (stored in 7th float of material data)
pub const MATERIAL_FLOOR: f32 = 0.0;
pub const MATERIAL_WALL: f32 = 1.0;
pub const MATERIAL_CAP: f32 = 2.0;
pub const MATERIAL_COLUMN: f32 = 3.0;

/// Output from geometry generation
#[derive(Debug, Default)]
pub struct GeometryOutput {
    /// Vertex positions (x, y, z per vertex, 3 vertices per triangle)
    pub vertices: Vec<f32>,
    /// Vertex normals (nx, ny, nz per vertex)
    pub normals: Vec<f32>,
    /// Material data per triangle (r, g, b, metallic, roughness, emissive, material_type)
    pub materials: Vec<f32>,
    /// UV coordinates (u, v per vertex) - for texture mapping
    pub uvs: Vec<f32>,
    /// Statistics
    pub floor_triangles: usize,
    pub wall_triangles: usize,
    pub cap_triangles: usize,
    pub column_triangles: usize,
}

impl GeometryOutput {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn total_triangles(&self) -> usize {
        self.vertices.len() / 9 // 3 vertices * 3 components per triangle
    }

    /// Merge another GeometryOutput into this one
    pub fn merge(&mut self, other: GeometryOutput) {
        self.vertices.extend(other.vertices);
        self.normals.extend(other.normals);
        self.materials.extend(other.materials);
        self.uvs.extend(other.uvs);
        self.floor_triangles += other.floor_triangles;
        self.wall_triangles += other.wall_triangles;
        self.cap_triangles += other.cap_triangles;
        self.column_triangles += other.column_triangles;
    }
}

/// Configuration for geometry generation
#[derive(Debug, Clone)]
pub struct GeometryConfig {
    /// Wall height as multiplier of hex diameter (default: 1.0)
    pub wall_height_multiplier: f32,
    /// Wall thickness as fraction of hex diameter (default: 0.05)
    pub wall_thickness_fraction: f32,
    /// Cap thickness as fraction of wall height (default: 0.02)
    pub cap_thickness_fraction: f32,
    /// Column height as multiplier of maze diameter (default: 10.0 for pencil effect)
    pub column_height_multiplier: f32,
    /// Whether to generate the support column (default: true)
    pub generate_column: bool,
    /// Floor material properties
    pub floor_material: MaterialProps,
    /// Wall material properties
    pub wall_material: MaterialProps,
    /// Cap material properties (base, glow added dynamically)
    pub cap_material: MaterialProps,
    /// Column material properties (bronze)
    pub column_material: MaterialProps,
}

impl Default for GeometryConfig {
    fn default() -> Self {
        Self {
            wall_height_multiplier: 1.0,
            wall_thickness_fraction: 0.05,
            cap_thickness_fraction: 0.02,
            column_height_multiplier: 10.0,  // Tall pencil-like column
            generate_column: true,
            floor_material: MaterialProps {
                albedo: [0.02, 0.02, 0.03], // Dark reflective
                metallic: 0.95,
                roughness: 0.05,
                emissive: 0.0,
            },
            wall_material: MaterialProps {
                albedo: [0.15, 0.15, 0.15], // Carbon fiber gray
                metallic: 0.0,
                roughness: 0.8,
                emissive: 0.0,
            },
            cap_material: MaterialProps {
                albedo: [0.3, 0.1, 0.4], // Purple-ish base
                metallic: 0.3,
                roughness: 0.4,
                emissive: 0.2, // Base glow
            },
            column_material: MaterialProps {
                albedo: [0.8, 0.5, 0.2], // Bronze color
                metallic: 0.9,
                roughness: 0.3,
                emissive: 0.0,
            },
        }
    }
}

/// Material properties for geometry
#[derive(Debug, Clone, Copy)]
pub struct MaterialProps {
    pub albedo: [f32; 3],
    pub metallic: f32,
    pub roughness: f32,
    pub emissive: f32,
}

/// Main geometry builder
pub struct GeometryBuilder {
    config: GeometryConfig,
    hex_diameter: f32,
    wall_height: f32,
    wall_thickness: f32,
    cap_thickness: f32,
}

impl GeometryBuilder {
    pub fn new(config: GeometryConfig) -> Self {
        Self {
            config,
            hex_diameter: 0.0,
            wall_height: 0.0,
            wall_thickness: 0.0,
            cap_thickness: 0.0,
        }
    }

    /// Build all geometry from maze data
    pub fn build(&mut self, maze: &MazeData) -> GeometryOutput {
        if maze.cells.is_empty() {
            log::warn!("Empty maze data, returning empty geometry");
            return GeometryOutput::new();
        }

        // Calculate hex diameter from first cell with vertices
        self.hex_diameter = self.calculate_hex_diameter(maze);
        self.wall_height = self.hex_diameter * self.config.wall_height_multiplier;
        self.wall_thickness = self.hex_diameter * self.config.wall_thickness_fraction;
        self.cap_thickness = self.wall_height * self.config.cap_thickness_fraction;

        log::info!(
            "Geometry config: hex_diameter={:.2}, wall_height={:.2}, wall_thickness={:.2}, cap_thickness={:.2}",
            self.hex_diameter, self.wall_height, self.wall_thickness, self.cap_thickness
        );

        // Build cell lookup for neighbor detection
        let cell_lookup = self.build_cell_lookup(maze);

        let mut output = GeometryOutput::new();

        // Generate floor for all cells
        let floor = self.generate_floor_triangles(maze);
        output.merge(floor);

        // Generate walls and caps for wall cells
        let (walls, caps) = self.generate_walls_and_caps(maze, &cell_lookup);
        output.merge(walls);
        output.merge(caps);

        // Generate support column under the maze
        let column = self.generate_column(maze);
        output.merge(column);

        log::info!(
            "Generated geometry: {} floor, {} wall, {} cap, {} column triangles (total: {})",
            output.floor_triangles, output.wall_triangles, output.cap_triangles,
            output.column_triangles, output.total_triangles()
        );

        output
    }

    /// Calculate hexagon diameter from vertex data
    fn calculate_hex_diameter(&self, maze: &MazeData) -> f32 {
        for cell in &maze.cells {
            if cell.vertices.len() >= 2 {
                // Diameter is distance between opposite vertices (index 0 and 3 for regular hex)
                if cell.vertices.len() >= 4 {
                    let v0 = &cell.vertices[0];
                    let v3 = &cell.vertices[3];
                    let dx = v3.x - v0.x;
                    let dz = v3.z - v0.z;
                    return (dx * dx + dz * dz).sqrt();
                }
                // Fallback: use distance from center to vertex * 2
                let v = &cell.vertices[0];
                let c = &cell.center;
                let dx = v.x - c.x;
                let dz = v.z - c.z;
                return (dx * dx + dz * dz).sqrt() * 2.0;
            }
        }
        // Default fallback
        1.0
    }

    /// Build lookup from (q, r) coordinates to cell data
    fn build_cell_lookup<'a>(&self, maze: &'a MazeData) -> HashMap<(i32, i32), &'a MazeCell> {
        maze.cells.iter()
            .map(|cell| ((cell.q, cell.r), cell))
            .collect()
    }

    /// Get axial neighbor offsets for hexagonal grid (pointy-top)
    fn hex_neighbor_offsets() -> [(i32, i32); 6] {
        [
            (1, 0),   // East
            (1, -1),  // Northeast
            (0, -1),  // Northwest
            (-1, 0),  // West
            (-1, 1),  // Southwest
            (0, 1),   // Southeast
        ]
    }

    /// Check if a neighbor exists and is not a wall
    fn has_non_wall_neighbor(&self, cell: &MazeCell, edge_index: usize, lookup: &HashMap<(i32, i32), &MazeCell>) -> bool {
        let offsets = Self::hex_neighbor_offsets();
        if edge_index >= offsets.len() {
            return false;
        }

        let (dq, dr) = offsets[edge_index];
        let neighbor_key = (cell.q + dq, cell.r + dr);

        match lookup.get(&neighbor_key) {
            Some(neighbor) => !neighbor.is_wall,
            None => true, // Edge of maze, treat as needing a wall
        }
    }

    /// Generate floor triangles for all cells
    fn generate_floor_triangles(&self, maze: &MazeData) -> GeometryOutput {
        let mut output = GeometryOutput::new();

        for cell in &maze.cells {
            let n = cell.vertices.len();
            if n < 3 {
                continue;
            }

            let c = [cell.center.x, cell.center.y, cell.center.z];

            // Material: wall cells get slightly brighter floor, non-wall get dark reflective
            let (mat, mat_type) = if cell.is_wall {
                // Wall cell floor - will be mostly covered by walls but visible at edges
                ([0.03, 0.03, 0.04], MATERIAL_FLOOR)
            } else {
                // Navigable floor - dark with iridescent reflection
                (self.config.floor_material.albedo, MATERIAL_FLOOR)
            };

            // Fan triangulation
            for i in 0..n {
                let next = (i + 1) % n;
                let v0 = &cell.vertices[i];
                let v1 = &cell.vertices[next];

                // Triangle: center, v0, v1
                output.vertices.extend_from_slice(&c);
                output.vertices.extend_from_slice(&[v0.x, v0.y, v0.z]);
                output.vertices.extend_from_slice(&[v1.x, v1.y, v1.z]);

                // Normals pointing up
                for _ in 0..3 {
                    output.normals.extend_from_slice(&[0.0, 1.0, 0.0]);
                }

                // Material (7 floats per triangle)
                output.materials.extend_from_slice(&[
                    mat[0], mat[1], mat[2],
                    self.config.floor_material.metallic,
                    self.config.floor_material.roughness,
                    self.config.floor_material.emissive,
                    mat_type,
                ]);

                // UVs (using normalized hex position)
                let cx = cell.center.x;
                let cz = cell.center.z;
                output.uvs.extend_from_slice(&[0.5, 0.5]); // center
                output.uvs.extend_from_slice(&[
                    0.5 + (v0.x - cx) / self.hex_diameter,
                    0.5 + (v0.z - cz) / self.hex_diameter,
                ]);
                output.uvs.extend_from_slice(&[
                    0.5 + (v1.x - cx) / self.hex_diameter,
                    0.5 + (v1.z - cz) / self.hex_diameter,
                ]);

                output.floor_triangles += 1;
            }
        }

        output
    }

    /// Generate wall and cap geometry for wall cells
    fn generate_walls_and_caps(&self, maze: &MazeData, lookup: &HashMap<(i32, i32), &MazeCell>) -> (GeometryOutput, GeometryOutput) {
        let mut walls = GeometryOutput::new();
        let mut caps = GeometryOutput::new();

        for cell in &maze.cells {
            if !cell.is_wall {
                continue;
            }

            let n = cell.vertices.len();
            if n < 3 {
                continue;
            }

            // Determine which edges need walls
            let edges_needing_walls: Vec<usize> = if let Some(ref wall_edges) = cell.wall_edges {
                wall_edges.clone()
            } else {
                // Compute from neighbors: wall edges are those bordering non-wall cells
                (0..n)
                    .filter(|&i| self.has_non_wall_neighbor(cell, i, lookup))
                    .collect()
            };

            // Get component_id for glow (default to 0)
            let component_id = cell.component_id.unwrap_or(0);

            // Generate wall for each edge that needs it
            for edge_idx in edges_needing_walls {
                let next_idx = (edge_idx + 1) % n;
                let v0 = &cell.vertices[edge_idx];
                let v1 = &cell.vertices[next_idx];

                // Generate wall quad (2 triangles)
                let wall_geom = self.generate_wall_quad(v0, v1, cell.center.y);
                walls.merge(wall_geom);

                // Generate cap strip on top of this wall edge
                let cap_geom = self.generate_cap_strip(v0, v1, cell.center.y, component_id);
                caps.merge(cap_geom);
            }

            // Also generate the top surface of the wall cell (raised floor)
            let top_geom = self.generate_wall_top(cell);
            walls.merge(top_geom);
        }

        (walls, caps)
    }

    /// Generate a wall quad between two vertices
    fn generate_wall_quad(&self, v0: &Point3, v1: &Point3, base_y: f32) -> GeometryOutput {
        let mut output = GeometryOutput::new();

        // Wall extends from base_y to base_y + wall_height
        let top_y = base_y + self.wall_height;

        // Calculate wall normal (perpendicular to edge, pointing outward)
        let edge_dx = v1.x - v0.x;
        let edge_dz = v1.z - v0.z;
        let edge_len = (edge_dx * edge_dx + edge_dz * edge_dz).sqrt();

        if edge_len < 1e-6 {
            return output;
        }

        // Normal perpendicular to edge (rotate 90 degrees in XZ plane)
        let nx = -edge_dz / edge_len;
        let nz = edge_dx / edge_len;
        let normal = [nx, 0.0, nz];

        // Four corners of the wall quad
        let bl = [v0.x, base_y, v0.z]; // bottom-left
        let br = [v1.x, base_y, v1.z]; // bottom-right
        let tl = [v0.x, top_y, v0.z];  // top-left
        let tr = [v1.x, top_y, v1.z];  // top-right

        // Triangle 1: bl, br, tr
        output.vertices.extend_from_slice(&bl);
        output.vertices.extend_from_slice(&br);
        output.vertices.extend_from_slice(&tr);

        // Triangle 2: bl, tr, tl
        output.vertices.extend_from_slice(&bl);
        output.vertices.extend_from_slice(&tr);
        output.vertices.extend_from_slice(&tl);

        // Normals for both triangles (6 vertices)
        for _ in 0..6 {
            output.normals.extend_from_slice(&normal);
        }

        // Materials (carbon fiber look)
        let mat = &self.config.wall_material;
        for _ in 0..2 {
            output.materials.extend_from_slice(&[
                mat.albedo[0], mat.albedo[1], mat.albedo[2],
                mat.metallic, mat.roughness, mat.emissive,
                MATERIAL_WALL,
            ]);
        }

        // UVs for texture mapping (tiling based on edge length and height)
        let u_scale = edge_len / self.hex_diameter;
        let v_scale = self.wall_height / self.hex_diameter;

        output.uvs.extend_from_slice(&[0.0, 0.0]); // bl
        output.uvs.extend_from_slice(&[u_scale, 0.0]); // br
        output.uvs.extend_from_slice(&[u_scale, v_scale]); // tr
        output.uvs.extend_from_slice(&[0.0, 0.0]); // bl
        output.uvs.extend_from_slice(&[u_scale, v_scale]); // tr
        output.uvs.extend_from_slice(&[0.0, v_scale]); // tl

        output.wall_triangles += 2;
        output
    }

    /// Generate a thin glowing cap strip on top of a wall edge
    fn generate_cap_strip(&self, v0: &Point3, v1: &Point3, base_y: f32, component_id: u32) -> GeometryOutput {
        let mut output = GeometryOutput::new();

        let wall_top_y = base_y + self.wall_height;
        let cap_top_y = wall_top_y + self.cap_thickness;

        // Cap is a thin horizontal strip on top of the wall
        // Slight inset from the wall edge for visual distinction
        let inset = self.wall_thickness * 0.1;

        // Calculate edge direction
        let edge_dx = v1.x - v0.x;
        let edge_dz = v1.z - v0.z;
        let edge_len = (edge_dx * edge_dx + edge_dz * edge_dz).sqrt();

        if edge_len < 1e-6 {
            return output;
        }

        // Perpendicular direction (inward)
        let perp_x = edge_dz / edge_len * inset;
        let perp_z = -edge_dx / edge_len * inset;

        // Four corners of cap (slightly inset)
        let outer_bl = [v0.x, wall_top_y, v0.z];
        let outer_br = [v1.x, wall_top_y, v1.z];
        let inner_bl = [v0.x + perp_x, cap_top_y, v0.z + perp_z];
        let inner_br = [v1.x + perp_x, cap_top_y, v1.z + perp_z];

        // Top surface (2 triangles)
        // Triangle 1: outer_bl, outer_br, inner_br
        output.vertices.extend_from_slice(&outer_bl);
        output.vertices.extend_from_slice(&outer_br);
        output.vertices.extend_from_slice(&inner_br);

        // Triangle 2: outer_bl, inner_br, inner_bl
        output.vertices.extend_from_slice(&outer_bl);
        output.vertices.extend_from_slice(&inner_br);
        output.vertices.extend_from_slice(&inner_bl);

        // Normals pointing up with slight outward tilt
        let cap_normal = [perp_x * 0.3, 0.95, perp_z * 0.3];
        for _ in 0..6 {
            output.normals.extend_from_slice(&cap_normal);
        }

        // Material with emissive glow (component_id encoded for shader lookup)
        let mat = &self.config.cap_material;
        // Encode component_id in the material type field's decimal places
        let mat_type = MATERIAL_CAP + (component_id as f32) * 0.001;

        for _ in 0..2 {
            output.materials.extend_from_slice(&[
                mat.albedo[0], mat.albedo[1], mat.albedo[2],
                mat.metallic, mat.roughness, mat.emissive,
                mat_type,
            ]);
        }

        // Simple UVs
        output.uvs.extend_from_slice(&[0.0, 0.0]);
        output.uvs.extend_from_slice(&[1.0, 0.0]);
        output.uvs.extend_from_slice(&[1.0, 1.0]);
        output.uvs.extend_from_slice(&[0.0, 0.0]);
        output.uvs.extend_from_slice(&[1.0, 1.0]);
        output.uvs.extend_from_slice(&[0.0, 1.0]);

        output.cap_triangles += 2;
        output
    }

    /// Generate raised top surface for wall cells
    fn generate_wall_top(&self, cell: &MazeCell) -> GeometryOutput {
        let mut output = GeometryOutput::new();

        let n = cell.vertices.len();
        if n < 3 {
            return output;
        }

        let top_y = cell.center.y + self.wall_height;
        let c = [cell.center.x, top_y, cell.center.z];

        // Fan triangulation for top surface
        for i in 0..n {
            let next = (i + 1) % n;
            let v0 = &cell.vertices[i];
            let v1 = &cell.vertices[next];

            // Triangle with raised Y
            output.vertices.extend_from_slice(&c);
            output.vertices.extend_from_slice(&[v0.x, top_y, v0.z]);
            output.vertices.extend_from_slice(&[v1.x, top_y, v1.z]);

            // Normals pointing up
            for _ in 0..3 {
                output.normals.extend_from_slice(&[0.0, 1.0, 0.0]);
            }

            // Wall material
            let mat = &self.config.wall_material;
            output.materials.extend_from_slice(&[
                mat.albedo[0], mat.albedo[1], mat.albedo[2],
                mat.metallic, mat.roughness, mat.emissive,
                MATERIAL_WALL,
            ]);

            // UVs
            let cx = cell.center.x;
            let cz = cell.center.z;
            output.uvs.extend_from_slice(&[0.5, 0.5]);
            output.uvs.extend_from_slice(&[
                0.5 + (v0.x - cx) / self.hex_diameter,
                0.5 + (v0.z - cz) / self.hex_diameter,
            ]);
            output.uvs.extend_from_slice(&[
                0.5 + (v1.x - cx) / self.hex_diameter,
                0.5 + (v1.z - cz) / self.hex_diameter,
            ]);

            output.wall_triangles += 1;
        }

        output
    }

    /// Generate a hexagonal column under the maze
    /// The column is centered at the maze centroid and extends downward
    fn generate_column(&self, maze: &MazeData) -> GeometryOutput {
        let mut output = GeometryOutput::new();

        if !self.config.generate_column || maze.cells.is_empty() {
            return output;
        }

        // Calculate maze bounding box and centroid
        let mut min_x = f32::MAX;
        let mut max_x = f32::MIN;
        let mut min_z = f32::MAX;
        let mut max_z = f32::MIN;

        for cell in &maze.cells {
            for v in &cell.vertices {
                min_x = min_x.min(v.x);
                max_x = max_x.max(v.x);
                min_z = min_z.min(v.z);
                max_z = max_z.max(v.z);
            }
        }

        let center_x = (min_x + max_x) / 2.0;
        let center_z = (min_z + max_z) / 2.0;
        let maze_width = max_x - min_x;
        let maze_depth = max_z - min_z;
        let maze_diameter = maze_width.max(maze_depth);

        // Column parameters
        let column_radius = maze_diameter * 0.45; // Slightly smaller than maze
        let column_height = maze_diameter * self.config.column_height_multiplier;
        let column_top_y = 0.0; // Flush with floor
        let column_bottom_y = -column_height;

        // Material
        let mat = &self.config.column_material;

        // Generate hexagonal column (6 sides)
        let num_sides = 6;
        let angle_step = std::f32::consts::TAU / num_sides as f32;

        // Generate vertices for top and bottom rings
        let mut top_ring: Vec<(f32, f32)> = Vec::with_capacity(num_sides);
        let mut bottom_ring: Vec<(f32, f32)> = Vec::with_capacity(num_sides);

        for i in 0..num_sides {
            let angle = angle_step * i as f32;
            let x = center_x + column_radius * angle.cos();
            let z = center_z + column_radius * angle.sin();
            top_ring.push((x, z));
            bottom_ring.push((x, z));
        }

        // Generate side quads (each side is 2 triangles)
        for i in 0..num_sides {
            let i_next = (i + 1) % num_sides;

            let (x0, z0) = top_ring[i];
            let (x1, z1) = top_ring[i_next];

            // Four corners of the quad
            let tl = (x0, column_top_y, z0);      // Top-left
            let tr = (x1, column_top_y, z1);      // Top-right
            let bl = (x0, column_bottom_y, z0);   // Bottom-left
            let br = (x1, column_bottom_y, z1);   // Bottom-right

            // Calculate outward normal for this face
            let edge_x = x1 - x0;
            let edge_z = z1 - z0;
            let nx = -edge_z;
            let nz = edge_x;
            let len = (nx * nx + nz * nz).sqrt();
            let nx = nx / len;
            let nz = nz / len;

            // Triangle 1: tl, bl, br
            output.vertices.extend_from_slice(&[
                tl.0, tl.1, tl.2,
                bl.0, bl.1, bl.2,
                br.0, br.1, br.2,
            ]);
            output.normals.extend_from_slice(&[
                nx, 0.0, nz,
                nx, 0.0, nz,
                nx, 0.0, nz,
            ]);

            // Triangle 2: tl, br, tr
            output.vertices.extend_from_slice(&[
                tl.0, tl.1, tl.2,
                br.0, br.1, br.2,
                tr.0, tr.1, tr.2,
            ]);
            output.normals.extend_from_slice(&[
                nx, 0.0, nz,
                nx, 0.0, nz,
                nx, 0.0, nz,
            ]);

            // Materials for both triangles
            for _ in 0..2 {
                output.materials.extend_from_slice(&[
                    mat.albedo[0], mat.albedo[1], mat.albedo[2],
                    mat.metallic, mat.roughness, mat.emissive,
                    MATERIAL_COLUMN,
                ]);
            }

            // Cylindrical UV mapping
            let u0 = i as f32 / num_sides as f32;
            let u1 = (i + 1) as f32 / num_sides as f32;
            let v_top = 0.0;
            let v_bottom = 1.0;

            // UVs for triangle 1: tl, bl, br
            output.uvs.extend_from_slice(&[
                u0, v_top,
                u0, v_bottom,
                u1, v_bottom,
            ]);
            // UVs for triangle 2: tl, br, tr
            output.uvs.extend_from_slice(&[
                u0, v_top,
                u1, v_bottom,
                u1, v_top,
            ]);

            output.column_triangles += 2;
        }

        // Generate bottom cap (hexagon facing down)
        for i in 1..(num_sides - 1) {
            let (x0, z0) = bottom_ring[0];
            let (x1, z1) = bottom_ring[i];
            let (x2, z2) = bottom_ring[i + 1];

            output.vertices.extend_from_slice(&[
                x0, column_bottom_y, z0,
                x2, column_bottom_y, z2, // Reversed for downward normal
                x1, column_bottom_y, z1,
            ]);
            output.normals.extend_from_slice(&[
                0.0, -1.0, 0.0,
                0.0, -1.0, 0.0,
                0.0, -1.0, 0.0,
            ]);
            output.materials.extend_from_slice(&[
                mat.albedo[0], mat.albedo[1], mat.albedo[2],
                mat.metallic, mat.roughness, mat.emissive,
                MATERIAL_COLUMN,
            ]);
            // Simple planar UV for bottom cap
            output.uvs.extend_from_slice(&[
                0.5, 0.5,
                0.5 + (x2 - center_x) / (column_radius * 2.0),
                0.5 + (z2 - center_z) / (column_radius * 2.0),
                0.5 + (x1 - center_x) / (column_radius * 2.0),
                0.5 + (z1 - center_z) / (column_radius * 2.0),
            ]);

            output.column_triangles += 1;
        }

        log::info!(
            "Generated column: center=({:.2}, {:.2}), radius={:.2}, height={:.2}, {} triangles",
            center_x, center_z, column_radius, column_height, output.column_triangles
        );

        output
    }
}

/// Convenience function to build geometry with default config
pub fn build_maze_geometry(maze: &MazeData) -> GeometryOutput {
    let config = GeometryConfig::default();
    let mut builder = GeometryBuilder::new(config);
    builder.build(maze)
}

/// Build geometry with custom config
pub fn build_maze_geometry_with_config(maze: &MazeData, config: GeometryConfig) -> GeometryOutput {
    let mut builder = GeometryBuilder::new(config);
    builder.build(maze)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn create_test_hex_cell(q: i32, r: i32, is_wall: bool) -> MazeCell {
        // Create a regular hexagon centered at (q, 0, r)
        let cx = q as f32 * 1.5;
        let cz = r as f32 * 1.732;
        let radius = 0.5;

        let vertices: Vec<Point3> = (0..6)
            .map(|i| {
                let angle = std::f32::consts::PI / 3.0 * i as f32;
                Point3 {
                    x: cx + radius * angle.cos(),
                    y: 0.0,
                    z: cz + radius * angle.sin(),
                }
            })
            .collect();

        MazeCell {
            id: format!("cell_{}_{}", q, r),
            q,
            r,
            s: -q - r,
            center: Point3 { x: cx, y: 0.0, z: cz },
            is_wall,
            vertices,
            component_id: None,
            wall_edges: None,
        }
    }

    #[test]
    fn test_empty_maze() {
        let maze = MazeData::default();
        let output = build_maze_geometry(&maze);
        assert_eq!(output.total_triangles(), 0);
    }

    #[test]
    fn test_single_floor_cell() {
        let maze = MazeData {
            cells: vec![create_test_hex_cell(0, 0, false)],
            ..Default::default()
        };

        let output = build_maze_geometry(&maze);
        assert_eq!(output.floor_triangles, 6); // Hexagon = 6 triangles
        assert_eq!(output.wall_triangles, 0);
        assert_eq!(output.cap_triangles, 0);
    }

    #[test]
    fn test_single_wall_cell() {
        let maze = MazeData {
            cells: vec![create_test_hex_cell(0, 0, true)],
            ..Default::default()
        };

        let output = build_maze_geometry(&maze);
        assert!(output.floor_triangles > 0);
        assert!(output.wall_triangles > 0);
        assert!(output.cap_triangles > 0);
    }

    #[test]
    fn test_wall_neighbors() {
        // Create a 3x1 strip: floor - wall - floor
        let maze = MazeData {
            cells: vec![
                create_test_hex_cell(0, 0, false),
                create_test_hex_cell(1, 0, true),
                create_test_hex_cell(2, 0, false),
            ],
            ..Default::default()
        };

        let output = build_maze_geometry(&maze);

        // Should have walls on edges facing floor cells
        assert!(output.wall_triangles > 0);
        assert!(output.cap_triangles > 0);
    }

    #[test]
    fn test_geometry_sizes() {
        let maze = MazeData {
            cells: vec![create_test_hex_cell(0, 0, true)],
            ..Default::default()
        };

        let output = build_maze_geometry(&maze);

        // Check that all arrays are properly sized
        let num_triangles = output.total_triangles();
        assert_eq!(output.vertices.len(), num_triangles * 9); // 3 vertices * 3 components
        assert_eq!(output.normals.len(), num_triangles * 9);
        assert_eq!(output.materials.len(), num_triangles * 7); // 7 floats per triangle
        assert_eq!(output.uvs.len(), num_triangles * 6); // 3 vertices * 2 components
    }
}
