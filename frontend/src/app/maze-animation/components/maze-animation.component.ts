// maze-animation.component.ts
import {
  Component,
  OnInit,
  OnDestroy,
  PLATFORM_ID,
  Inject,
  ViewChild,
  ElementRef
} from '@angular/core';
import { CommonModule, isPlatformBrowser } from '@angular/common';
import { HttpClient } from '@angular/common/http';
import { DomSanitizer, SafeUrl } from '@angular/platform-browser';
import { firstValueFrom } from 'rxjs';

interface TaskStatus {
  session_id: string;
  status: string;
  progress: number;
  error?: string;
}

interface MazeAnimationResponse {
  task_id: string;
  session_id: string;
  message: string;
}

// Backend maze response format
interface BackendMazeResponse {
  session_id: string;
  solution_paths: string[][];
  components: { [key: string]: string[] }[];
  rows: number;
  cols: number;
}

// GPU renderer maze data format
interface Point3 {
  x: number;
  y: number;
  z: number;
}

interface MazeCell {
  id: string;
  q: number;
  r: number;
  s: number;
  center: Point3;
  isWall: boolean;
  vertices: Point3[];
}

interface MazeDimensions {
  width: number;
  height: number;
  rows: number;
  cols: number;
}

interface GPUMazeData {
  cells: MazeCell[];
  connectivity: number[][];
  solution: string[] | null;
  dimensions: MazeDimensions;
}

@Component({
  selector: 'app-maze-animation',
  templateUrl: './maze-animation.component.html',
  styleUrls: ['./maze-animation.component.scss'],
  standalone: true,
  imports: [CommonModule]
})
export class MazeAnimationComponent implements OnInit, OnDestroy {
  @ViewChild('videoPlayer', { static: false }) videoPlayerRef!: ElementRef<HTMLVideoElement>;

  videoUrl: SafeUrl | null = null;
  loading = true;
  progress = 0;
  error: string | null = null;
  statusMessage: string = 'Initializing...';

  private gpuRendererUrl = '/gpu-api';
  private backendUrl = '/api/rest';
  private pollInterval: any = null;

  // E2E Testing Status - exposed via window.__MAZE_E2E_STATUS__
  private e2eStatus = {
    initialized: false,
    maze_generated: false,
    solution_received: false,
    rendering_started: false,
    rendering_complete: false,
    video_ready: false,
    final_status: 'pending',
    error_message: null as string | null,
    timestamp: Date.now()
  };

  constructor(
    private http: HttpClient,
    private sanitizer: DomSanitizer,
    @Inject(PLATFORM_ID) private platformId: Object
  ) {}

  /**
   * Update E2E status and expose to window for Playwright tests
   */
  private updateE2EStatus(updates: Partial<typeof this.e2eStatus>): void {
    if (!isPlatformBrowser(this.platformId)) return;
    Object.assign(this.e2eStatus, updates, { timestamp: Date.now() });
    (window as any).__MAZE_E2E_STATUS__ = { ...this.e2eStatus };
    console.log('🔬 E2E Status:', this.e2eStatus.final_status, this.e2eStatus);
  }

  async ngOnInit() {
    if (isPlatformBrowser(this.platformId)) {
      this.updateE2EStatus({ initialized: true, final_status: 'initialized' });
      await this.loadAnimation();
    }
  }

  ngOnDestroy() {
    if (this.pollInterval) {
      clearInterval(this.pollInterval);
    }
    // Revoke object URL to prevent memory leaks
    if (this.videoUrl && typeof this.videoUrl === 'string') {
      URL.revokeObjectURL(this.videoUrl as string);
    }
  }

  async loadAnimation() {
    try {
      // Step 1: Generate maze from backend
      this.statusMessage = 'Generating maze...';
      console.log('📤 Step 1: Requesting maze from backend...');

      const mazeResponse = await firstValueFrom(
        this.http.post<BackendMazeResponse>(`${this.backendUrl}/maze-solver`, {
          components: [],  // Empty - let backend generate
          dimensions: { rows: 20, cols: 20 },
          canvas_width: 800,
          canvas_height: 600
        })
      );

      console.log('✅ Maze generated:', mazeResponse);
      this.updateE2EStatus({
        maze_generated: true,
        solution_received: !!mazeResponse.solution_paths,
        final_status: 'maze_generated'
      });

      // Step 2: Transform maze data to GPU format
      this.statusMessage = 'Preparing GPU render...';
      console.log('🔄 Step 2: Preparing data for GPU render...');

      // Step 3: Send to GPU renderer
      this.statusMessage = 'Starting GPU render...';
      console.log('📤 Step 3: Sending to GPU renderer...');

      const renderResponse = await firstValueFrom(
        this.http.post<MazeAnimationResponse>(`${this.gpuRendererUrl}/maze`, {
          maze_data: mazeResponse,  // Send the backend response directly
          width: 800,
          height: 600,
          session_id: mazeResponse.session_id
        })
      );

      console.log('✅ Render job started:', renderResponse);
      this.statusMessage = `Rendering maze animation... (Task: ${renderResponse.task_id})`;
      this.updateE2EStatus({ rendering_started: true, final_status: 'rendering' });

      // Poll for completion
      await this.pollStatus(renderResponse.task_id);
      this.updateE2EStatus({ rendering_complete: true, final_status: 'render_complete' });

      // Set video URL directly (no blob needed with proxy)
      this.statusMessage = 'Loading video...';
      const videoUrl = `${this.gpuRendererUrl}/image/${renderResponse.task_id}`;
      console.log('🔗 Video URL:', videoUrl);

      this.videoUrl = this.sanitizer.bypassSecurityTrustResourceUrl(videoUrl);

      this.loading = false;
      this.statusMessage = 'Animation ready!';
      console.log('🎬 Video ready for playback');

    } catch (e: any) {
      console.error('❌ Failed to load animation:', e);
      this.error = e.message || 'Failed to load animation';
      this.statusMessage = 'Error loading animation';
      this.loading = false;
      this.updateE2EStatus({
        final_status: 'error',
        error_message: e.message || 'Unknown error'
      });
    }
  }

  async pollStatus(taskId: string): Promise<void> {
    const maxAttempts = 120; // 2 minutes max (120 seconds at 1 second intervals)
    let attempts = 0;

    return new Promise((resolve, reject) => {
      const poll = async () => {
        try {
          attempts++;

          if (attempts > maxAttempts) {
            reject(new Error('Render timeout - exceeded 2 minutes'));
            return;
          }

          const status = await firstValueFrom(
            this.http.get<TaskStatus>(`${this.gpuRendererUrl}/status/${taskId}`)
          );

          console.log(`📊 Status poll ${attempts}: ${status.status} (${Math.round(status.progress * 100)}%)`);
          this.progress = Math.round(status.progress * 100);
          this.statusMessage = `Rendering... ${this.progress}%`;

          if (status.status === 'completed') {
            console.log('✅ Render completed!');
            resolve();
            return;
          }

          if (status.status === 'error') {
            reject(new Error(status.error || 'Render failed'));
            return;
          }

          // Continue polling
          setTimeout(poll, 1000);

        } catch (error: any) {
          console.error('❌ Status poll error:', error);
          reject(error);
        }
      };

      poll();
    });
  }

  onVideoLoaded() {
    console.log('✅ Video loaded and ready to play');
    this.statusMessage = 'Playing animation';
    this.updateE2EStatus({ video_ready: true, final_status: 'complete' });
  }

  onVideoError(event: Event) {
    const video = event.target as HTMLVideoElement;
    const errorDetails = {
      error: video.error,
      networkState: video.networkState,
      readyState: video.readyState,
      src: video.src,
      currentSrc: video.currentSrc
    };
    console.error('❌ Video playback error:', errorDetails);

    let errorMessage = 'Video playback failed';
    if (video.error) {
      switch (video.error.code) {
        case MediaError.MEDIA_ERR_ABORTED:
          errorMessage = 'Video loading aborted';
          break;
        case MediaError.MEDIA_ERR_NETWORK:
          errorMessage = 'Network error loading video';
          break;
        case MediaError.MEDIA_ERR_DECODE:
          errorMessage = 'Video decode error - codec not supported';
          break;
        case MediaError.MEDIA_ERR_SRC_NOT_SUPPORTED:
          errorMessage = 'Video format not supported';
          break;
      }
      console.error('Media error code:', video.error.code, 'message:', video.error.message);
    }

    this.error = errorMessage;
    this.statusMessage = 'Playback error';
    this.updateE2EStatus({ final_status: 'error', error_message: errorMessage });
  }

  retryLoad() {
    this.error = null;
    this.loading = true;
    this.progress = 0;
    this.videoUrl = null;
    this.loadAnimation();
  }
}
