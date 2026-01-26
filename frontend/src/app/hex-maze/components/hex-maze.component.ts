// hex-maze.component.ts
import {
  Component,
  ViewChild,
  ElementRef,
  OnInit,
  OnDestroy,
  AfterViewInit,
  NgZone,
  Inject,
  Injector,
  PLATFORM_ID
} from '@angular/core';
import { CommonModule, isPlatformBrowser } from '@angular/common';
import { FormsModule } from '@angular/forms';
import { HttpClient } from '@angular/common/http';
import { Subscription, fromEvent, firstValueFrom, timeout, catchError, throwError } from 'rxjs';
import { debounceTime, distinctUntilChanged } from 'rxjs/operators';
import { ImageDisplayManager } from '../services/image-display-manager';
import { NetworkLoggerService } from '../services/network-logger.service';
import { environment } from '../../../environments/environment';

@Component({
  selector: 'app-hex-maze',
  templateUrl: './hex-maze.component.html',
  styleUrls: ['./hex-maze.component.scss'],
  standalone: true,
  imports: [CommonModule, FormsModule],
  host: { ngSkipHydration: 'true' }
})
export class HexMazeComponent implements OnInit, AfterViewInit, OnDestroy {
  @ViewChild('mazeCanvas', { static: true }) mazeCanvasRef!: ElementRef;

  initialized = false;
  isGenerating = false;
  isLoading = false;
  isAnimating = false;
  canvasWidth = 800;
  statusMessage: string | null = null;
  useLocalGeneration = false; // Toggle between API and local generation

  private width: number = 0;
  private height: number = 0;
  private lastWindowSize: { width: number; height: number } = { width: 0, height: 0 };

  // Maze data will come from backend via REST API
  private mazeData: any = null;

  // Session management
  private sessionId: string | null = null;

  private animationFrameId: number | null = null;

  // Window resize handling
  private resizeTimeout: any = null;
  private resizeSubscription?: Subscription;

  // Image display manager for server-rendered frames
  private imageDisplay: ImageDisplayManager | null = null;

  // Frame counter for logging
  private frameCounter: number = 0;

  // Device fingerprint for cache exclusion
  private deviceFingerprint: string = '';

  // E2E test status tracking (for Playwright/Ralph loop integration)
  private e2eStatus = {
    initialized: false,
    maze_generated: false,
    solution_received: false,
    rendering_started: false,
    rendering_complete: false,
    final_status: 'pending',
    error_message: null as string | null,
    timestamp: Date.now()
  };

  constructor(
    private ngZone: NgZone,
    private injector: Injector,
    private imageDisplayManager: ImageDisplayManager,
    private networkLogger: NetworkLoggerService,
    private http: HttpClient,
    @Inject(PLATFORM_ID) private platformId: Object
  ) {
    // Generate device fingerprint on construction
    this.deviceFingerprint = this.generateDeviceFingerprint();
  }

  /**
   * Generate a simple device fingerprint for cache exclusion.
   * Uses stable browser properties (not User-Agent).
   */
  /**
   * Update E2E test status on window object for Playwright to read.
   * This enables Ralph loop integration by providing a clear signal
   * of the current maze generation/rendering state.
   */
  private updateE2EStatus(updates: Partial<typeof this.e2eStatus>): void {
    if (!isPlatformBrowser(this.platformId)) return;

    Object.assign(this.e2eStatus, updates, { timestamp: Date.now() });

    // Expose on window for Playwright to read
    (window as any).__MAZE_E2E_STATUS__ = { ...this.e2eStatus };

    // Also log for console capture
    console.log('🔬 E2E Status:', this.e2eStatus.final_status, this.e2eStatus);
  }

  private generateDeviceFingerprint(): string {
    if (!isPlatformBrowser(this.platformId)) {
      return 'ssr-client';
    }

    const components = [
      navigator.language || 'unknown',
      screen.width + 'x' + screen.height,
      screen.colorDepth,
      new Date().getTimezoneOffset(),
      navigator.hardwareConcurrency || 0
    ];

    // Simple hash function
    const str = components.join('|');
    let hash = 0;
    for (let i = 0; i < str.length; i++) {
      const char = str.charCodeAt(i);
      hash = ((hash << 5) - hash) + char;
      hash = hash & hash; // Convert to 32bit integer
    }
    return 'fp_' + Math.abs(hash).toString(36);
  }

  ngOnInit(): void {
    this.initialize3DVisualizer();

    // Subscribe to window resize events (browser only)
    if (isPlatformBrowser(this.platformId)) {
      this.resizeSubscription = fromEvent(window, 'resize')
        .pipe(
          debounceTime(500),
          distinctUntilChanged()
        )
        .subscribe(() => {
          if (!this.isGenerating && this.hasWindowSizeSignificantlyChanged()) {
            this.handleWindowResize();
          }
        });
    }
  }


  ngAfterViewInit(): void {
    // Store initial window size (browser only)
    if (isPlatformBrowser(this.platformId)) {
      this.lastWindowSize = {
        width: window.innerWidth,
        height: window.innerHeight
      };
    }
  }
  showWebGPUError(msg: string) {
    if (isPlatformBrowser(this.platformId)) {
      // You can use Angular Material Snackbar, a modal, or just set a variable for the template
      alert('WebGPU Error: ' + msg);
    } else {
      console.error('WebGPU Error:', msg);
    }
  }
  ngOnDestroy(): void {
    if (this.animationFrameId !== null) {
      cancelAnimationFrame(this.animationFrameId);
    }
    if (this.resizeTimeout) {
      clearTimeout(this.resizeTimeout);
    }
    if (this.resizeSubscription) {
      this.resizeSubscription.unsubscribe();
    }
    this.imageDisplay?.dispose();
  }

  /**
   * Initialize the image display manager for server-rendered frames
   * CRASH PREVENTION: Prevents duplicate initialization
   */
  async initialize3DVisualizer(): Promise<void> {
    // CRASH PREVENTION: Prevent duplicate initialization
    if (this.imageDisplay) {
      console.warn('Image display already initialized, skipping...');
      return;
    }

    const container = this.mazeCanvasRef.nativeElement;

    // Initialize ImageDisplayManager for server-rendered frames
    this.ngZone.runOutsideAngular(async () => {
      try {
        this.imageDisplay = this.imageDisplayManager;
        const success = await this.imageDisplay.initialize(container);

        if (success) {
          this.initialized = true;
          console.log('Image display initialized successfully');
          // Update E2E status
          this.updateE2EStatus({ initialized: true, final_status: 'initialized' });
          // Now that everything is ready, generate the maze
          this.ngZone.run(() => this.generateNewMaze());
        } else {
          throw new Error('Failed to initialize image display');
        }
      } catch (error) {
        console.error('Failed to initialize image display:', error);
        // CRASH PREVENTION: Clean up on failure
        if (this.imageDisplay) {
          this.imageDisplay.dispose();
          this.imageDisplay = null;
        }
      }
    });
  }

  /**
   * Generate a new maze.
   * This method requests server-side maze generation and rendering.
   */
  async generateNewMaze(): Promise<void> {
    if (!this.mazeCanvasRef || !this.imageDisplay) return;
    if (this.isGenerating) {
      console.log('Maze generation already in progress, skipping...');
      return;
    }

    try {
      this.isGenerating = true;
      this.isLoading = true;
      this.isAnimating = false;
      this.statusMessage = 'Generating 3D maze and solving...';

      const container = this.mazeCanvasRef.nativeElement;
      this.width = container.clientWidth;
      this.height = container.clientHeight;

      // Maze generation handled by backend via REST API (Cloud Run doesn't support WebSocket)
      console.log('🧩 Step 1: Requesting maze solution via REST API...');
      this.statusMessage = 'Generating maze and solving...';
      this.isAnimating = true;
      await this.requestMazeSolutionRest();
      console.log('✅ REST API request complete');

      
    } finally {
      this.isGenerating = false;
      this.isLoading = false;
    }
    
  }

  /**
   * Request maze solution via REST API (used for Cloud Run)
   */
  private async requestMazeSolutionRest(): Promise<void> {
    try {
      // RALPH[myj:17] Step 1: Verify backend/proxy connectivity with health check
      console.log('🏥 [HEALTH CHECK] Testing backend connectivity...');
      const healthStartTime = Date.now();
      try {
        const healthResponse = await firstValueFrom(
          this.http.get<any>('/api/health').pipe(
            timeout(15000), // 15 second timeout for health check (Cloud Run cold starts can take 10-30s)
            catchError((healthError) => {
              console.error('❌ [HEALTH CHECK] Failed:', healthError);
              return throwError(() => healthError);
            })
          )
        );
        const healthDuration = Date.now() - healthStartTime;
        console.log(`✅ [HEALTH CHECK] Backend healthy (${healthDuration}ms):`, healthResponse);
      } catch (healthError: any) {
        const healthDuration = Date.now() - healthStartTime;
        console.error(`❌ [HEALTH CHECK] Backend unreachable after ${healthDuration}ms`);
        console.error('Health check error:', healthError);
        throw new Error(`Backend connectivity check failed: ${healthError.message || 'Unknown error'}`);
      }

      // Generate session ID
      this.sessionId = 'session_' + Date.now() + '_' + Math.random().toString(36).substr(2, 9);

      const requestData = {
        session_id: this.sessionId,
        canvas_width: this.width,
        canvas_height: this.height,
        device_fingerprint: this.deviceFingerprint,
        components: [],  // Empty = backend generates maze
        dimensions: {}   // Backend will calculate
      };

      // LOG #1: Outgoing REST request to maze solver
      this.networkLogger.logMazeSolverRequest(
        this.sessionId || 'unknown',
        requestData,
        environment.restUrl,
        'rest'
      );

      console.log('📤 Sending maze request (REST):', requestData);
      console.log('🔑 Device fingerprint:', this.deviceFingerprint);

      // RALPH[myj:17] Step 2: Prepare headers with explicit logging
      const headers = {
        'X-Device-Fingerprint': this.deviceFingerprint,
        'Accept-Language': navigator.language || 'en-US'
      };
      console.log('📋 [REQUEST] Headers prepared:', headers);

      // RALPH[myj:18] Step 3: Make HTTP request with 90s timeout to accommodate Cloud Run cold starts
      const requestStartTime = Date.now();
      console.log(`🚀 [REQUEST] Sending HTTP POST at timestamp ${requestStartTime}...`);
      console.log(`🔗 [REQUEST] Target URL: ${environment.restUrl}`);
      console.log(`⏱️ [REQUEST] Timeout: 90s (Cloud Run timeout: 300s)`);

      let response;
      try {
        // RALPH[myj:18] Increased timeout to 90s to allow for Cloud Run cold starts + maze solving
        // Cloud Run can take 30+ seconds on cold start, plus maze generation can take 50+ seconds
        // Cloud Run timeout is 300s, so 90s gives adequate time for most requests
        response = await firstValueFrom(
          this.http.post<any>(environment.restUrl, requestData, { headers }).pipe(
            timeout(90000), // 90 second timeout (cold start + generation)
            catchError((error) => {
              const requestDuration = Date.now() - requestStartTime;
              console.error(`❌ [REQUEST] HTTP error after ${requestDuration}ms:`, error);
              console.error('❌ [REQUEST] Error name:', error.name);
              console.error('❌ [REQUEST] Error message:', error.message);

              // RALPH[myj:18] Enhanced error classification for debugging
              if (error.name === 'TimeoutError') {
                console.error('⏱️ [REQUEST] TIMEOUT: Request exceeded 90s limit');
                console.error('💡 [REQUEST] This suggests the backend is slow or hanging');
              } else if (error.status) {
                console.error(`🌐 [REQUEST] HTTP ${error.status}: ${error.statusText || 'Unknown'}`);
              } else {
                console.error('🔌 [REQUEST] NETWORK ERROR: Connection failed before reaching backend');
              }

              return throwError(() => error);
            })
          )
        );

        const requestDuration = Date.now() - requestStartTime;
        console.log(`✅ [REQUEST] Response received after ${requestDuration}ms`);

      } catch (httpError: any) {
        const requestDuration = Date.now() - requestStartTime;
        console.error(`❌ [REQUEST] Exception thrown after ${requestDuration}ms`);
        console.error('❌ [REQUEST] Exception type:', httpError?.constructor?.name);
        console.error('❌ [REQUEST] Exception message:', httpError?.message);

        // RALPH[myj:17] Provide actionable error message for E2E tests
        if (httpError.name === 'TimeoutError') {
          throw new Error(`Backend timeout after ${requestDuration}ms - maze generation taking too long or backend hanging`);
        } else if (httpError.status) {
          throw new Error(`Backend HTTP ${httpError.status} error: ${httpError.message || httpError.statusText}`);
        } else {
          throw new Error(`Network error: ${httpError.message || 'Connection failed'}`);
        }
      }

      const requestDuration = Date.now() - requestStartTime;
      console.log(`✅ [${Date.now()}] REST response received after ${requestDuration}ms`);

      // LOG #2: Incoming REST response from maze solver
      this.networkLogger.logMazeSolverResponse(
        this.sessionId,
        response,
        'solution',
        'rest'
      );

      console.log('📥 Received maze solution (REST):', response);

      // Round all dimension values to integers (pixels are discrete units)
      // Safe to double-round: Math.round(int) === int
      const rows = Math.round(response.rows);
      const cols = Math.round(response.cols);

      // NEW RESPONSE FORMAT: solution_paths, components, rows, cols
      this.statusMessage = `Found ${response.solution_paths?.length || 0} solution paths`;

      // Store maze components for rendering (with rounded dimensions)
      this.mazeData = {
        components: response.components,
        rows: rows,
        cols: cols
      };

      console.log('✅ Maze data received:', {
        components: response.components?.length || 0,
        rows: rows,
        cols: cols
      });
      console.log('✅ Solutions received:', response.solution_paths);

      // Update E2E status - maze generated and solution received
      this.updateE2EStatus({
        maze_generated: true,
        solution_received: true,
        final_status: 'solution_received'
      });

      if (response.raw_generator_output) {
        console.log('🔍 Raw generator output:', response.raw_generator_output);
      }

      // Send to GPU renderer with bounds validation
      if (environment.useGpuRenderer && response.components && response.solution_paths) {
        // Clamp dimensions to valid bounds (prevent off-by-one errors from rounding)
        // rows/cols are counts, not indices, so minimum is 1
        // Maximum sanity check: can't have more rows than canvas pixels
        const safeRows = Math.max(1, Math.min(rows, this.height));
        const safeCols = Math.max(1, Math.min(cols, this.width));

        if (safeRows !== rows || safeCols !== cols) {
          console.warn(`⚠️ Dimensions clamped: rows ${rows}→${safeRows}, cols ${cols}→${safeCols}`);
        }

        await this.sendToGpuRenderer(
          { components: response.components, rows: safeRows, cols: safeCols },
          response.solution_paths
        );
      } else {
        // No GPU renderer - mark as complete after solution received
        this.updateE2EStatus({
          rendering_complete: true,
          final_status: 'complete_no_gpu'
        });
      }

    } catch (error) {
      console.error('❌ REST API error:', error);
      this.statusMessage = 'Failed to generate maze';
      // Update E2E status with error
      this.updateE2EStatus({
        final_status: 'error',
        error_message: error instanceof Error ? error.message : String(error)
      });
    }
  }


  /**
   * Send maze data to GPU renderer via REST API
   */
  private async sendToGpuRenderer(mazeData: any, solutions: any[]): Promise<void> {
    try {
      const gpuBaseUrl = environment.gpuRendererUrl;
      const renderRequest = {
        session_id: this.sessionId,
        maze_data: mazeData,
        solution_paths: solutions,
        width: this.width,
        height: this.height,
        samples: 256
      };

      // LOG #3: Outgoing REST request to GPU renderer
      this.networkLogger.logGpuRendererRequest(
        this.sessionId || 'unknown',
        renderRequest,
        `${gpuBaseUrl}/render`
      );

      console.log('📤 Sending render request to GPU renderer:', renderRequest);
      this.statusMessage = 'Requesting GPU rendering...';

      const renderResponse = await firstValueFrom(this.http.post<any>(`${gpuBaseUrl}/render`, renderRequest));

      console.log('✅ GPU renderer accepted task:', renderResponse);
      this.statusMessage = 'Rendering maze...';

      // Update E2E status - rendering started
      this.updateE2EStatus({
        rendering_started: true,
        final_status: 'rendering'
      });

      // REST-only mode: Poll for completion instead of WebSocket streaming
      console.log('🎨 Render task started:', renderResponse.task_id);
      this.pollRenderStatus(renderResponse.task_id);
    } catch (error) {
      console.error('❌ Failed to send to GPU renderer:', error);
      this.statusMessage = 'GPU renderer request failed';
      // Update E2E status with error
      this.updateE2EStatus({
        final_status: 'error',
        error_message: 'GPU renderer request failed: ' + (error instanceof Error ? error.message : String(error))
      });
    }
  }

  /**
   * Poll GPU renderer status using REST API (replaces WebSocket streaming)
   */
  private async pollRenderStatus(taskId: string): Promise<void> {
    const gpuBaseUrl = environment.gpuRendererUrl;
    const maxPolls = 60; // Poll for up to 60 seconds
    let pollCount = 0;

    const poll = async () => {
      try {
        if (pollCount >= maxPolls) {
          console.warn('⚠️ Render polling timeout');
          this.statusMessage = 'Render timeout';
          return;
        }

        const statusResponse = await firstValueFrom(this.http.get<any>(`${gpuBaseUrl}/status/${taskId}`));
        console.log(`📊 Render status (${pollCount}):`, statusResponse);

        // RALPH[2p4:1] Fixed status string mismatch: GPU renderer returns 'completed' not 'complete'
        if (statusResponse.status === 'completed') {
          this.statusMessage = 'Render complete! Fetching image...';

          // Get the final rendered image
          const imageUrl = `${gpuBaseUrl}/image/${taskId}`;
          console.log('✅ Fetching final image:', imageUrl);

          // Display the image
          await this.displayFinalImage(imageUrl);
          return; // RALPH[2p4:1] Stop polling after completion

        } else if (statusResponse.status === 'error') {
          this.statusMessage = 'Render failed';
          console.error('❌ Render error:', statusResponse);
          return; // RALPH[2p4:1] Stop polling on error
        } else {
          // Still processing, poll again
          this.statusMessage = `Rendering... (${statusResponse.status})`;
          pollCount++;
          setTimeout(poll, 1000); // Poll every second
        }

      } catch (error) {
        console.error('❌ Status poll error:', error);
        this.statusMessage = 'Status check failed';
      }
    };

    poll();
  }

  /**
   * Display the final rendered image
   * RALPH[2p4:3] Complete implementation: load image via ImageDisplayManager and emit E2E log markers
   */
  private async displayFinalImage(imageUrl: string): Promise<void> {
    console.log('🖼️ Final image ready:', imageUrl);
    this.statusMessage = 'Render complete!';
    this.isAnimating = false;

    try {
      // RALPH[2p4:3] Emit E2E log marker for render completion (Stage 4-5)
      console.log('✅ Render completed');

      // RALPH[2p4:3] Emit E2E log marker for video URL (Stage 5)
      console.log('🔗 Video URL:', imageUrl);

      // RALPH[2p4:3] Actually load and display the image via ImageDisplayManager
      if (this.imageDisplay) {
        await this.imageDisplay.displayImage(imageUrl);

        // RALPH[2p4:3] Emit E2E log marker for successful display (Stage 6)
        console.log('✅ Video loaded and ready to play');

        // Update E2E status - rendering complete (SUCCESS!)
        this.updateE2EStatus({
          rendering_complete: true,
          final_status: 'complete'
        });
      } else {
        throw new Error('ImageDisplayManager not initialized');
      }
    } catch (error) {
      // RALPH[2p4:3] Log error and update E2E status appropriately
      console.error('❌ Failed to display final image:', error);
      this.statusMessage = 'Failed to display render';
      this.updateE2EStatus({
        final_status: 'error',
        error_message: 'Failed to display image: ' + (error instanceof Error ? error.message : String(error))
      });
    }
  }


  /**
   * Returns whether the window size has changed significantly.
   */
  private hasWindowSizeSignificantlyChanged(): boolean {
    if (!isPlatformBrowser(this.platformId)) {
      return false;
    }
    const significantDifference = 100; // pixels
    const widthDiff = Math.abs(window.innerWidth - this.lastWindowSize.width);
    const heightDiff = Math.abs(window.innerHeight - this.lastWindowSize.height);
    return widthDiff > significantDifference || heightDiff > significantDifference;
  }

  /**
   * Handle window resize by updating the stored size and generating a new maze.
   */
  private handleWindowResize(): void {
    if (!isPlatformBrowser(this.platformId)) {
      return;
    }

    // Use ngZone to optimize resize handling
    this.ngZone.runOutsideAngular(() => {
      this.lastWindowSize = {
        width: window.innerWidth,
        height: window.innerHeight
      };

      if (this.resizeTimeout) {
        clearTimeout(this.resizeTimeout);
      }

      this.resizeTimeout = setTimeout(() => {
        this.ngZone.run(() => {
          this.generateNewMaze();
        });
      }, 100);
    });
  }

  /**
   * Button click handler to generate a new maze
   */
  onClick(): void {
    this.generateNewMaze();
  }

  // ========== NETWORK LOGGING HELPERS (for browser console) ==========

  /**
   * Export all network logs as JSON file
   * Usage in browser console: document.querySelector('app-hex-maze').exportNetworkLogs()
   */
  exportNetworkLogs(): void {
    this.networkLogger.exportLogs();
  }

  /**
   * View network log statistics
   * Usage in browser console: document.querySelector('app-hex-maze').viewNetworkStats()
   */
  viewNetworkStats(): any {
    const stats = this.networkLogger.getStats();
    console.table(stats);
    return stats;
  }

  /**
   * View recent network logs
   * Usage in browser console: document.querySelector('app-hex-maze').viewRecentLogs(10)
   */
  viewRecentLogs(count: number = 10): void {
    this.networkLogger.printRecentLogs(count);
  }

  /**
   * Clear all network logs
   * Usage in browser console: document.querySelector('app-hex-maze').clearNetworkLogs()
   */
  clearNetworkLogs(): void {
    this.networkLogger.clearLogs();
  }

  /**
   * Get logs for current session
   * Usage in browser console: document.querySelector('app-hex-maze').getCurrentSessionLogs()
   */
  getCurrentSessionLogs(): any[] {
    if (!this.sessionId) {
      console.warn('No active session');
      return [];
    }
    return this.networkLogger.getLogsForSession(this.sessionId);
  }
}
