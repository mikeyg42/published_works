//! Claude Agent SDK integration for AI-powered rendering capabilities
//!
//! This module provides AI assistance for:
//! - Intelligent render parameter optimization
//! - Automated debugging of render failures
//! - Adaptive quality settings based on maze complexity
//! - Natural language render configuration

use anyhow::Result;
use claude_agent_sdk::{query, ClaudeAgentOptions};
use futures::StreamExt;
use log::{info, warn};

use crate::MazeData;

/// AI-powered render parameter optimizer
pub struct ClaudeRenderAssistant {
    /// Base options for Claude queries
    base_options: ClaudeAgentOptions,
}

impl ClaudeRenderAssistant {
    /// Create a new Claude render assistant with default configuration
    pub fn new() -> Self {
        let base_options = ClaudeAgentOptions::builder()
            .system_prompt(
                "You are an expert in GPU rendering, path tracing, and WebGPU. \
                 You help optimize render parameters for hexagonal maze visualization. \
                 Provide concise, technical recommendations."
            )
            .max_turns(3)
            .build();

        Self { base_options }
    }

    /// Create assistant with custom system prompt
    pub fn with_system_prompt(system_prompt: &str) -> Self {
        let base_options = ClaudeAgentOptions::builder()
            .system_prompt(system_prompt)
            .max_turns(3)
            .build();

        Self { base_options }
    }

    /// Ask Claude to optimize render parameters based on maze complexity
    ///
    /// # Example
    /// ```no_run
    /// use maze_gpu_renderer::claude_agent::ClaudeRenderAssistant;
    /// use maze_gpu_renderer::MazeData;
    ///
    /// #[tokio::main]
    /// async fn main() -> anyhow::Result<()> {
    ///     let assistant = ClaudeRenderAssistant::new();
    ///     let maze_data: MazeData = serde_json::from_str(r#"..."#)?;
    ///
    ///     let params = assistant.optimize_render_params(&maze_data).await?;
    ///     println!("Recommended: {}x{} @ {} samples",
    ///         params.width, params.height, params.samples);
    ///     Ok(())
    /// }
    /// ```
    pub async fn optimize_render_params(&self, maze_data: &MazeData) -> Result<RenderParams> {
        let cell_count = maze_data.cells.len();
        let has_solution = maze_data.solution.is_some();

        let prompt = format!(
            "Optimize render parameters for a hexagonal maze:\n\
             - Cell count: {}\n\
             - Has solution path: {}\n\n\
             Recommend optimal width, height (in pixels), and sample count for path tracing. \
             Consider: larger mazes need more resolution, solution paths need higher quality. \
             Respond ONLY with JSON in this format: \
             {{\"width\": 1024, \"height\": 1024, \"samples\": 128, \"reasoning\": \"...\"}}",
            cell_count,
            has_solution
        );

        info!("Querying Claude for render optimization...");

        let stream = query(&prompt, Some(self.base_options.clone())).await?;
        let mut stream = Box::pin(stream);

        let mut full_response = String::new();
        while let Some(message) = stream.next().await {
            match message {
                Ok(claude_agent_sdk::Message::Assistant { message, .. }) => {
                    // message.content is Vec<ContentBlock>, extract text
                    for block in &message.content {
                        if let claude_agent_sdk::ContentBlock::Text { text } = block {
                            full_response.push_str(text);
                        }
                    }
                }
                Ok(_) => {
                    // Other message types (System, User, etc.)
                }
                Err(e) => {
                    warn!("Error in Claude stream: {}", e);
                }
            }
        }

        // Parse JSON response
        let json_start = full_response.find('{').unwrap_or(0);
        let json_end = full_response.rfind('}').unwrap_or(full_response.len());
        let json_str = &full_response[json_start..=json_end];

        let params: RenderParams = serde_json::from_str(json_str)?;
        info!("Claude recommended: {}x{} @ {} samples - {}",
            params.width, params.height, params.samples, params.reasoning);

        Ok(params)
    }

    /// Diagnose render failures with AI assistance
    ///
    /// # Example
    /// ```no_run
    /// # use maze_gpu_renderer::claude_agent::ClaudeRenderAssistant;
    /// # #[tokio::main]
    /// # async fn main() -> anyhow::Result<()> {
    /// let assistant = ClaudeRenderAssistant::new();
    /// let error_log = "Buffer structure size 272 > min_binding_size 256";
    ///
    /// let diagnosis = assistant.diagnose_render_error(error_log).await?;
    /// println!("AI diagnosis: {}", diagnosis);
    /// # Ok(())
    /// # }
    /// ```
    pub async fn diagnose_render_error(&self, error_message: &str) -> Result<String> {
        let prompt = format!(
            "Diagnose this WebGPU/WGPU render error and suggest fixes:\n\n\
             Error: {}\n\n\
             Provide a concise explanation of the root cause and 2-3 specific \
             actionable fixes. Focus on shader bindings, buffer sizes, and pipeline configuration.",
            error_message
        );

        info!("Querying Claude for error diagnosis...");

        let stream = query(&prompt, Some(self.base_options.clone())).await?;
        let mut stream = Box::pin(stream);

        let mut diagnosis = String::new();
        while let Some(message) = stream.next().await {
            match message {
                Ok(claude_agent_sdk::Message::Assistant { message, .. }) => {
                    for block in &message.content {
                        if let claude_agent_sdk::ContentBlock::Text { text } = block {
                            diagnosis.push_str(text);
                        }
                    }
                }
                Ok(_) => {
                    // Other message types
                }
                Err(e) => {
                    warn!("Error in Claude stream: {}", e);
                }
            }
        }

        Ok(diagnosis)
    }

    /// Get natural language rendering recommendations
    pub async fn get_rendering_advice(&self, question: &str) -> Result<String> {
        info!("Asking Claude: {}", question);

        let stream = query(question, Some(self.base_options.clone())).await?;
        let mut stream = Box::pin(stream);

        let mut response = String::new();
        while let Some(message) = stream.next().await {
            match message {
                Ok(claude_agent_sdk::Message::Assistant { message, .. }) => {
                    for block in &message.content {
                        if let claude_agent_sdk::ContentBlock::Text { text } = block {
                            response.push_str(text);
                        }
                    }
                }
                Ok(_) => {
                    // Other message types
                }
                Err(e) => {
                    warn!("Error in Claude stream: {}", e);
                }
            }
        }

        Ok(response)
    }
}

impl Default for ClaudeRenderAssistant {
    fn default() -> Self {
        Self::new()
    }
}

/// Recommended render parameters from AI analysis
#[derive(Debug, Clone, serde::Serialize, serde::Deserialize)]
pub struct RenderParams {
    pub width: u32,
    pub height: u32,
    pub samples: u32,
    pub reasoning: String,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    #[ignore] // Requires Claude CLI to be installed
    async fn test_render_optimization() {
        let assistant = ClaudeRenderAssistant::new();

        // Create minimal test maze
        let maze_json = r#"{
            "hexagons": [{"id": "0,0,0", "q": 0, "r": 0, "s": 0,
                "center": {"x": 0.0, "y": 0.0, "z": 0.0}, "isWall": false,
                "vertices": []}],
            "graph": [[0]],
            "solution": ["0,0,0"],
            "dimensions": {"width": 2, "height": 2, "depth": 1, "rows": 1, "cols": 1}
        }"#;

        let maze_data: MazeData = serde_json::from_str(maze_json).unwrap();
        let params = assistant.optimize_render_params(&maze_data).await.unwrap();

        assert!(params.width > 0);
        assert!(params.height > 0);
        assert!(params.samples > 0);
    }
}
