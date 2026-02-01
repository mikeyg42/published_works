// types.rs - Shared type definitions for maze data structures
use serde::{Deserialize, Deserializer, Serialize};

#[derive(Debug, Clone, Copy, Serialize, Deserialize, Default)]
pub struct Point3 {
    pub x: f32,
    pub y: f32,
    pub z: f32,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct MazeCell {
    pub id: String,
    pub q: i32,
    pub r: i32,
    pub s: i32,
    pub center: Point3,
    #[serde(rename = "isWall")]
    pub is_wall: bool,
    pub vertices: Vec<Point3>,
    /// Component ID for grouping cells (optional, for glow effects)
    #[serde(rename = "componentId", default)]
    pub component_id: Option<u32>,
    /// Indices of edges that border non-wall cells (for wall extrusion)
    /// If not provided, computed from neighbor analysis
    #[serde(rename = "wallEdges", default)]
    pub wall_edges: Option<Vec<usize>>,
}

/// MazeDimensions supports multiple JSON formats:
/// 1. Library format: { "width": 2.0, "height": 2.0, "rows": 1, "cols": 1 }
/// 2. Test format: { "rows": 20, "cols": 33, "hexWidth": 41, "hexHeight": 47.34 }
#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct MazeDimensions {
    #[serde(alias = "hexWidth", deserialize_with = "deserialize_number_to_f32", default)]
    pub width: f32,
    #[serde(alias = "hexHeight", deserialize_with = "deserialize_number_to_f32", default)]
    pub height: f32,
    #[serde(default)]
    pub rows: u32,
    #[serde(default)]
    pub cols: u32,
}

/// Custom deserializer that accepts both integer and float values
fn deserialize_number_to_f32<'de, D>(deserializer: D) -> Result<f32, D::Error>
where
    D: Deserializer<'de>,
{
    use serde::de::Error;

    #[derive(Deserialize)]
    #[serde(untagged)]
    enum NumberOrFloat {
        Int(i64),
        Float(f64),
    }

    match NumberOrFloat::deserialize(deserializer)? {
        NumberOrFloat::Int(i) => Ok(i as f32),
        NumberOrFloat::Float(f) => Ok(f as f32),
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct MazeData {
    #[serde(rename = "hexagons", default)]
    pub cells: Vec<MazeCell>,
    #[serde(rename = "graph", default)]
    pub connectivity: Vec<Vec<i32>>,
    #[serde(default)]
    pub solution: Option<Vec<String>>,
    #[serde(default)]
    pub dimensions: MazeDimensions,
}
