//! AI-powered error handler for shader and GPU errors
//!
//! Automatically diagnoses WebGPU errors using Claude SDK
//!
//! This module is feature-gated behind "ai-diagnosis" feature flag.
//! Only available in development builds.

use anyhow::Result;
use log::{error, info, warn};
use std::sync::Arc;
use std::time::{Duration, Instant};
use tokio::sync::Mutex;

use crate::claude_agent::ClaudeRenderAssistant;

/// Global AI assistant
static AI_ASSISTANT: once_cell::sync::Lazy<Arc<Mutex<Option<ClaudeRenderAssistant>>>> =
    once_cell::sync::Lazy::new(|| Arc::new(Mutex::new(None)));

/// Rate limiter for AI diagnosis (max 5 per minute)
static RATE_LIMITER: once_cell::sync::Lazy<Arc<Mutex<RateLimiter>>> =
    once_cell::sync::Lazy::new(|| Arc::new(Mutex::new(RateLimiter::new(5, Duration::from_secs(60)))));

/// Simple rate limiter
struct RateLimiter {
    max_requests: usize,
    window: Duration,
    requests: Vec<Instant>,
}

impl RateLimiter {
    fn new(max_requests: usize, window: Duration) -> Self {
        Self {
            max_requests,
            window,
            requests: Vec::new(),
        }
    }

    fn check_and_add(&mut self) -> bool {
        let now = Instant::now();
        // Remove old requests outside the window
        self.requests.retain(|&time| now.duration_since(time) < self.window);

        if self.requests.len() < self.max_requests {
            self.requests.push(now);
            true
        } else {
            false
        }
    }
}

/// Check if Claude CLI is available
fn is_claude_cli_available() -> bool {
    std::process::Command::new("claude")
        .arg("--version")
        .output()
        .map(|output| output.status.success())
        .unwrap_or(false)
}

/// Initialize AI error handler with proper checks
pub async fn initialize_ai_error_handler() {
    if !is_claude_cli_available() {
        warn!("Claude CLI not found - AI diagnosis disabled");
        warn!("Install with: npm install -g @anthropic-ai/claude-cli");
        return;
    }

    let mut assistant = AI_ASSISTANT.lock().await;
    if assistant.is_none() {
        *assistant = Some(ClaudeRenderAssistant::new());
        info!("🤖 AI error diagnosis enabled (development mode)");
    }
}

/// Extension trait for Result types
pub trait AiResultExt<T> {
    /// Add AI diagnosis to errors (logged)
    fn with_ai_diagnosis_logged(self, context: &str) -> Result<T>;
}

impl<T, E: std::fmt::Display> AiResultExt<T> for std::result::Result<T, E> {
    fn with_ai_diagnosis_logged(self, context: &str) -> Result<T> {
        self.map_err(|e| {
            let full_error = format!("{}: {}", context, e);
            error!("❌ {}", full_error);

            // Spawn AI diagnosis (non-blocking)
            let error_for_ai = full_error.clone();
            tokio::spawn(async move {
                if let Some(diagnosis) = get_ai_diagnosis(&error_for_ai).await {
                    error!("─────────────────────────────────────────");
                    error!("🤖 AI Diagnosis:\n{}", diagnosis);
                    error!("─────────────────────────────────────────");
                }
            });

            anyhow::anyhow!("{}", full_error)
        })
    }
}

/// Get AI diagnosis with rate limiting
async fn get_ai_diagnosis(error_msg: &str) -> Option<String> {
    // Check rate limit
    {
        let mut limiter = RATE_LIMITER.lock().await;
        if !limiter.check_and_add() {
            warn!("AI diagnosis rate limit exceeded (max 5/minute)");
            return None;
        }
    }

    let assistant_lock = AI_ASSISTANT.lock().await;
    if let Some(assistant) = assistant_lock.as_ref() {
        match assistant.diagnose_render_error(error_msg).await {
            Ok(diagnosis) => Some(diagnosis),
            Err(e) => {
                warn!("Failed to get AI diagnosis: {}", e);
                None
            }
        }
    } else {
        None
    }
}

/// Diagnose and print error
pub async fn diagnose_and_print(error: &anyhow::Error) {
    let error_msg = format!("{:#}", error);
    if let Some(diagnosis) = get_ai_diagnosis(&error_msg).await {
        error!("─────────────────────────────────────────");
        error!("🤖 AI Diagnosis:");
        for line in diagnosis.lines() {
            error!("  {}", line);
        }
        error!("─────────────────────────────────────────");
    }
}
