// lib.rs - Library exports for maze-gpu-renderer
// Provides public API for external use of the renderer components

pub mod material_loader;
pub mod animation;
pub mod error_handling;
pub mod types;
pub mod cube_test;
pub mod geometry_builder;

#[cfg(feature = "ai-diagnosis")]
pub mod claude_agent;
#[cfg(feature = "ai-diagnosis")]
pub mod ai_error_handler;

// Re-export commonly used types
pub use material_loader::{MaterialRegistry, TextureSet, MaterialParams, TextureFileNames, PbrTexture};
pub use animation::{AnimationState, Vec3 as AnimVec3, TweenGroup, Easing};
pub use types::{MazeCell, MazeData, Point3, MazeDimensions};
pub use cube_test::CubeTestRenderer;
pub use geometry_builder::{GeometryBuilder, GeometryConfig, GeometryOutput, build_maze_geometry};

#[cfg(feature = "ai-diagnosis")]
pub use claude_agent::{ClaudeRenderAssistant, RenderParams};
#[cfg(feature = "ai-diagnosis")]
pub use ai_error_handler::{AiResultExt, initialize_ai_error_handler, diagnose_and_print};