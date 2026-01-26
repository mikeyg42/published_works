// cube-animation.component.ts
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

interface CubeTestResponse {
  task_id: string;
  session_id: string;
  message: string;
}

@Component({
  selector: 'app-cube-animation',
  templateUrl: './cube-animation.component.html',
  styleUrls: ['./cube-animation.component.scss'],
  standalone: true,
  imports: [CommonModule]
})
export class CubeAnimationComponent implements OnInit, OnDestroy {
  @ViewChild('videoPlayer', { static: false }) videoPlayerRef!: ElementRef<HTMLVideoElement>;

  videoUrl: SafeUrl | null = null;
  loading = true;
  progress = 0;
  error: string | null = null;
  statusMessage: string = 'Initializing...';

  private gpuRendererUrl = '/gpu-api';
  private pollInterval: any = null;

  constructor(
    private http: HttpClient,
    private sanitizer: DomSanitizer,
    @Inject(PLATFORM_ID) private platformId: Object
  ) {}

  async ngOnInit() {
    if (isPlatformBrowser(this.platformId)) {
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
      this.statusMessage = 'Starting render job...';
      console.log('📤 Requesting cube-test render...');

      // Start render job
      const response = await firstValueFrom(
        this.http.get<CubeTestResponse>(`${this.gpuRendererUrl}/cube-test`)
      );

      console.log('✅ Render job started:', response);
      this.statusMessage = `Rendering cube animation... (Task: ${response.task_id})`;

      // Poll for completion
      await this.pollStatus(response.task_id);

      // Set video URL directly (no blob needed with proxy)
      this.statusMessage = 'Loading video...';
      const videoUrl = `${this.gpuRendererUrl}/image/${response.task_id}`;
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
  }

  retryLoad() {
    this.error = null;
    this.loading = true;
    this.progress = 0;
    this.videoUrl = null;
    this.loadAnimation();
  }
}
