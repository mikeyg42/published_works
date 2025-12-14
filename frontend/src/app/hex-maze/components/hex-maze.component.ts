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
import { Subscription, fromEvent, firstValueFrom } from 'rxjs';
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

      // Call REST API with device fingerprint header
      const headers = {
        'X-Device-Fingerprint': this.deviceFingerprint,
        'Accept-Language': navigator.language || 'en-US'
      };
      const response = await firstValueFrom(this.http.post<any>(environment.restUrl, requestData, { headers }));

      // LOG #2: Incoming REST response from maze solver
      this.networkLogger.logMazeSolverResponse(
        this.sessionId,
        response,
        'solution',
        'rest'
      );

      console.log('📥 Received maze solution (REST):', response);

      // NEW RESPONSE FORMAT: solution_paths, components, rows, cols
      this.statusMessage = `Found ${response.solution_paths?.length || 0} solution paths`;

      // Store maze components for rendering
      this.mazeData = {
        components: response.components,
        rows: response.rows,
        cols: response.cols
      };

      console.log('✅ Maze data received:', {
        components: response.components?.length || 0,
        rows: response.rows,
        cols: response.cols
      });
      console.log('✅ Solutions received:', response.solution_paths);

      if (response.raw_generator_output) {
        console.log('🔍 Raw generator output:', response.raw_generator_output);
      }

      // Send to GPU renderer
      if (environment.useGpuRenderer && response.components && response.solution_paths) {
        await this.sendToGpuRenderer(
          { components: response.components, rows: response.rows, cols: response.cols },
          response.solution_paths
        );
      }

    } catch (error) {
      console.error('❌ REST API error:', error);
      this.statusMessage = 'Failed to generate maze';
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

      // REST-only mode: Poll for completion instead of WebSocket streaming
      console.log('🎨 Render task started:', renderResponse.task_id);
      this.pollRenderStatus(renderResponse.task_id);
    } catch (error) {
      console.error('❌ Failed to send to GPU renderer:', error);
      this.statusMessage = 'GPU renderer request failed';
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

        if (statusResponse.status === 'complete') {
          this.statusMessage = 'Render complete! Fetching image...';

          // Get the final rendered image
          const imageUrl = `${gpuBaseUrl}/image/${taskId}`;
          console.log('✅ Fetching final image:', imageUrl);

          // Display the image
          await this.displayFinalImage(imageUrl);

        } else if (statusResponse.status === 'error') {
          this.statusMessage = 'Render failed';
          console.error('❌ Render error:', statusResponse);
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
   */
  private async displayFinalImage(imageUrl: string): Promise<void> {
    // TODO: Display the image in the UI
    console.log('🖼️ Final image ready:', imageUrl);
    this.statusMessage = 'Render complete!';
    this.isAnimating = false;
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
