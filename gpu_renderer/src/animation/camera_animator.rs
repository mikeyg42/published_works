// animation/camera_animator.rs - Safe, production-ready camera animation system

use std::cell::Cell;
use std::sync::Arc;
use std::time::Duration;
use tokio::sync::oneshot;
use super::{Vec3, Color, TweenGroup, Easing, AnimationError, Result};

/// Minimum angle from floor plane in radians (15 degrees)
/// Prevents camera from pointing straight down (90°) or horizontal (0°/180°)
pub const MIN_FLOOR_ANGLE: f32 = 15.0 * std::f32::consts::PI / 180.0;

/// Maximum angle from floor plane in radians (75 degrees)
/// Prevents camera from getting too close to looking straight down
pub const MAX_FLOOR_ANGLE: f32 = 75.0 * std::f32::consts::PI / 180.0;

/// Camera animation system with smooth transitions
pub struct CameraAnimator {
    // Animation engine
    tween_engine: TweenGroup,

    // Camera state using Cell for interior mutability (safe for single-threaded access)
    position: Cell<Vec3>,
    target: Cell<Vec3>,
    up: Cell<Vec3>,
    fov: Cell<f32>,

    // Path animation state
    current_path: Option<Arc<Vec<Vec3>>>,
    path_progress: Cell<f32>,
    path_completion: Option<oneshot::Receiver<()>>,

    // Animation parameters
    look_ahead_factor: f32,

    // Default positions
    overview_position: Vec3,
    overview_target: Vec3,

    // State
    is_animating: Cell<bool>,

    // Debug mode state
    debug_mode: bool,
}

impl CameraAnimator {
    pub fn new() -> Self {
        Self {
            tween_engine: TweenGroup::new(),
            position: Cell::new(Vec3::new(0.0, 10.0, 10.0)),
            target: Cell::new(Vec3::zero()),
            up: Cell::new(Vec3::new(0.0, 1.0, 0.0)),
            fov: Cell::new(45.0_f32.to_radians()),
            current_path: None,
            path_progress: Cell::new(0.0),
            path_completion: None,
            look_ahead_factor: 0.2,
            overview_position: Vec3::new(0.0, 15.0, 15.0),
            overview_target: Vec3::zero(),
            is_animating: Cell::new(false),
            debug_mode: false,
        }
    }

    /// Calculate the angle from floor plane for camera looking at target
    /// Returns angle in radians (0 = horizontal, PI/2 = straight down)
    fn calculate_floor_angle(position: Vec3, target: Vec3) -> f32 {
        let direction = target - position;
        let horizontal_dist = (direction.x * direction.x + direction.z * direction.z).sqrt();
        let vertical_dist = -direction.y; // Negative because we're looking down

        if horizontal_dist < 1e-6 {
            // Looking straight down or up
            if vertical_dist > 0.0 {
                std::f32::consts::FRAC_PI_2 // 90 degrees down
            } else {
                -std::f32::consts::FRAC_PI_2 // 90 degrees up
            }
        } else {
            vertical_dist.atan2(horizontal_dist)
        }
    }

    /// Clamp camera position to enforce angle constraints
    /// Returns adjusted position that maintains MIN_FLOOR_ANGLE <= angle <= MAX_FLOOR_ANGLE
    fn clamp_position_for_angle(&self, position: Vec3, target: Vec3) -> Vec3 {
        let current_angle = Self::calculate_floor_angle(position, target);

        // If angle is within bounds, return unchanged
        if current_angle >= MIN_FLOOR_ANGLE && current_angle <= MAX_FLOOR_ANGLE {
            return position;
        }

        // Calculate horizontal distance from target
        let dx = position.x - target.x;
        let dz = position.z - target.z;
        let horizontal_dist = (dx * dx + dz * dz).sqrt();

        // Clamp the angle
        let clamped_angle = current_angle.clamp(MIN_FLOOR_ANGLE, MAX_FLOOR_ANGLE);

        // Calculate new height based on clamped angle
        // tan(angle) = vertical_dist / horizontal_dist
        // vertical_dist = horizontal_dist * tan(angle)
        let new_height = target.y + horizontal_dist * clamped_angle.tan();

        Vec3::new(position.x, new_height, position.z)
    }

    /// Initialize with maze bounds
    pub fn initialize(&mut self, maze_center: Vec3, maze_radius: f32) {
        self.overview_position = Vec3::new(
            maze_center.x,
            maze_center.y + maze_radius * 1.5,
            maze_center.z + maze_radius * 1.5,
        );
        self.overview_target = maze_center;

        // Apply angle constraints to overview position
        self.overview_position = self.clamp_position_for_angle(self.overview_position, self.overview_target);

        self.position.set(self.overview_position);
        self.target.set(self.overview_target);
    }

    /// Initialize for debug mode - skip intro, center maze immediately
    pub fn initialize_debug_mode(&mut self, maze_center: Vec3, maze_radius: f32) {
        self.debug_mode = true;

        // Position camera at a good overview angle (~45 degrees)
        // Using distance = 1.5 * radius at 45 degrees gives height = horizontal_dist
        let horizontal_offset = maze_radius * 1.2;
        let height = maze_center.y + horizontal_offset; // ~45 degree angle

        self.overview_position = Vec3::new(
            maze_center.x + horizontal_offset * 0.7, // Slight offset for interest
            height,
            maze_center.z + horizontal_offset * 0.7,
        );
        self.overview_target = maze_center;

        // Apply angle constraints
        self.overview_position = self.clamp_position_for_angle(self.overview_position, self.overview_target);

        // Set position immediately (no animation)
        self.position.set(self.overview_position);
        self.target.set(self.overview_target);

        // Mark as not animating - we're in static debug view
        self.is_animating.set(false);
        self.current_path = None;

        log::info!("Camera initialized in debug mode at position {:?} looking at {:?}",
            self.overview_position, self.overview_target);
    }

    /// Check if in debug mode
    pub fn is_debug_mode(&self) -> bool {
        self.debug_mode
    }

    /// Update camera animation
    pub fn update(&mut self, dt: Duration) -> Result<()> {
        // In debug mode, skip animation updates but still apply angle constraints
        if self.debug_mode {
            let pos = self.position.get();
            let target = self.target.get();
            let clamped_pos = self.clamp_position_for_angle(pos, target);
            if pos != clamped_pos {
                self.position.set(clamped_pos);
            }
            return Ok(());
        }

        // Update tween engine
        self.tween_engine.update(dt);

        // Update path progress from tween
        if let Some(progress) = self.tween_engine.get_f32("path_progress") {
            self.path_progress.set(progress);
        }

        // Update path-based position if animating
        if let Some(path) = &self.current_path {
            self.update_path_animation(path.clone())?;
        }

        // Apply angle constraints to current position
        let pos = self.position.get();
        let target = self.target.get();
        let clamped_pos = self.clamp_position_for_angle(pos, target);
        if pos != clamped_pos {
            self.position.set(clamped_pos);
        }

        // Update is_animating flag
        self.is_animating.set(self.tween_engine.active_count() > 0);

        Ok(())
    }

    /// Generate spiral approach path
    pub fn generate_spiral_path(
        &self,
        center: Vec3,
        start_radius: f32,
        end_radius: f32,
        start_height: f32,
        end_height: f32,
        revolutions: f32,
    ) -> Vec<Vec3> {
        const NUM_POINTS: usize = 60;
        let mut points = Vec::with_capacity(NUM_POINTS + 1);

        for i in 0..=NUM_POINTS {
            let t = i as f32 / NUM_POINTS as f32;
            let angle = t * revolutions * std::f32::consts::TAU;
            let radius = start_radius + (end_radius - start_radius) * t;
            let height = start_height + (end_height - start_height) * t;

            let (sin, cos) = angle.sin_cos(); // Optimize trig calls
            let mut point = Vec3::new(
                center.x + cos * radius,
                center.y + height,
                center.z + sin * radius,
            );

            // Apply angle constraints to each path point
            point = self.clamp_position_for_angle(point, center);
            points.push(point);
        }

        points
    }

    /// Start spiral camera animation
    pub fn animate_spiral_approach(
        &mut self,
        center: Vec3,
        start_radius: f32,
        end_radius: f32,
        start_height: f32,
        end_height: f32,
        duration: Duration,
    ) -> Result<oneshot::Receiver<()>> {
        // Skip animation in debug mode
        if self.debug_mode {
            let (tx, rx) = oneshot::channel();
            let _ = tx.send(()); // Immediately complete
            return Ok(rx);
        }

        let path = self.generate_spiral_path(
            center,
            start_radius,
            end_radius,
            start_height,
            end_height,
            1.5, // 1.5 revolutions
        );

        self.current_path = Some(Arc::new(path));
        self.path_progress.set(0.0);
        self.is_animating.set(true);

        // Create completion channel
        let (tx, rx) = oneshot::channel();

        // Add tween for path progress with completion callback
        self.tween_engine.add_f32("path_progress", 0.0, 1.0, duration)?
            .with_easing(Easing::CubicOut);

        self.tween_engine.on_complete("path_progress", move || {
            let _ = tx.send(());
        });

        Ok(rx)
    }

    /// Update position along path
    fn update_path_animation(&self, path: Arc<Vec<Vec3>>) -> Result<()> {
        if path.is_empty() {
            return Ok(());
        }

        let progress = self.path_progress.get();
        let total_segments = path.len() - 1;
        let float_index = progress * total_segments as f32;
        let current_index = float_index.floor() as usize;
        let local_t = float_index.fract();

        if current_index < total_segments {
            // Interpolate position
            let current_pos = path[current_index];
            let next_pos = path[current_index + 1];
            let interpolated = current_pos.lerp(next_pos, local_t);

            // Calculate look-ahead target
            let look_ahead_distance = usize::min(3, total_segments - current_index);
            let target_index = current_index + look_ahead_distance;

            let target_pos = if target_index < path.len() {
                let current = path[current_index];
                let target = path[target_index];
                current.lerp(target, self.look_ahead_factor)
            } else {
                path[path.len() - 1]
            };

            // Apply angle constraints before setting
            let clamped_pos = self.clamp_position_for_angle(interpolated, target_pos);
            self.position.set(clamped_pos);
            self.target.set(target_pos);
        }

        Ok(())
    }

    /// Transition to overview position
    pub async fn transition_to_overview(&mut self, duration: Duration) -> Result<()> {
        // Skip animation in debug mode
        if self.debug_mode {
            self.position.set(self.overview_position);
            self.target.set(self.overview_target);
            return Ok(());
        }

        let start_pos = self.position.get();
        let start_target = self.target.get();

        // Add position tween
        self.tween_engine.add_vec3("overview_pos", start_pos, self.overview_position, duration)?
            .with_easing(Easing::CubicInOut);

        // Add target tween
        self.tween_engine.add_vec3("overview_target", start_target, self.overview_target, duration)?
            .with_easing(Easing::CubicInOut);

        // Create completion future
        let (tx, mut rx) = oneshot::channel();
        let completion_sent = Arc::new(std::sync::Mutex::new(false));
        let completion_sent_clone = completion_sent.clone();

        self.tween_engine.on_complete("overview_pos", move || {
            let mut sent = completion_sent_clone.lock().unwrap();
            if !*sent {
                let _ = tx.send(());
                *sent = true;
            }
        });

        // Drive animation until complete
        let mut last_update = std::time::Instant::now();
        loop {
            // Check if complete
            if rx.try_recv().is_ok() {
                break;
            }

            // Update animation
            let now = std::time::Instant::now();
            let dt = now - last_update;
            last_update = now;

            self.update(dt)?;

            // Apply tween values with angle constraints
            if let Some(pos) = self.tween_engine.get_vec3("overview_pos") {
                let target = self.tween_engine.get_vec3("overview_target").unwrap_or(self.overview_target);
                let clamped_pos = self.clamp_position_for_angle(pos, target);
                self.position.set(clamped_pos);
            }
            if let Some(target) = self.tween_engine.get_vec3("overview_target") {
                self.target.set(target);
            }

            // Small yield to prevent busy-wait
            tokio::time::sleep(Duration::from_millis(1)).await;
        }

        Ok(())
    }

    /// Start intro sequence
    pub fn start_intro_sequence(&mut self, maze_center: Vec3, maze_radius: f32) -> Result<()> {
        // Skip intro in debug mode
        if self.debug_mode {
            log::info!("Skipping intro sequence in debug mode");
            return Ok(());
        }

        let intro_height = maze_radius * 3.0;
        let intro_position = Vec3::new(
            maze_center.x + maze_radius * 0.5,
            maze_center.y + intro_height,
            maze_center.z + maze_radius * 0.5,
        );

        // Apply angle constraints to intro position
        let clamped_intro = self.clamp_position_for_angle(intro_position, maze_center);

        self.position.set(clamped_intro);
        self.target.set(maze_center);

        // Start spiral animation
        self.animate_spiral_approach(
            maze_center,
            maze_radius * 2.0,
            maze_radius * 1.2,
            intro_height,
            maze_radius * 0.8,
            Duration::from_millis(5000),
        )?;

        Ok(())
    }

    /// Get current camera matrices
    pub fn get_view_components(&self) -> (Vec3, Vec3, Vec3) {
        (self.position.get(), self.target.get(), self.up.get())
    }

    /// Set field of view
    pub fn set_fov(&mut self, fov: f32, animate: bool, duration: Duration) -> Result<()> {
        if animate && !self.debug_mode {
            let current = self.fov.get();
            self.tween_engine.add_f32("fov", current, fov, duration)?
                .with_easing(Easing::CubicOut);
        } else {
            self.fov.set(fov);
        }
        Ok(())
    }

    pub fn is_animating(&self) -> bool {
        self.is_animating.get()
    }
}

impl Default for CameraAnimator {
    fn default() -> Self {
        Self::new()
    }
}
