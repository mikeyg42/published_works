import { Injectable, PLATFORM_ID, inject } from '@angular/core';
import { isPlatformBrowser } from '@angular/common';

/**
 * Service to manage body scroll locking with ref-counting.
 * Prevents multiple components (modal, navigation) from conflicting
 * when they need to disable/enable body scrolling.
 */
@Injectable({
  providedIn: 'root'
})
export class ScrollLockService {
  private platformId = inject(PLATFORM_ID);
  private lockCount = 0;

  /**
   * Disable body scrolling. Can be called multiple times.
   * Each call to lock() should be paired with a call to unlock().
   */
  lock(): void {
    if (!isPlatformBrowser(this.platformId)) {
      return;
    }

    this.lockCount++;

    if (this.lockCount === 1) {
      document.body.style.overflow = 'hidden';
    }
  }

  /**
   * Re-enable body scrolling. Should be called once for each lock() call.
   * Scrolling is only re-enabled when all locks are released.
   */
  unlock(): void {
    if (!isPlatformBrowser(this.platformId)) {
      return;
    }

    this.lockCount = Math.max(0, this.lockCount - 1);

    if (this.lockCount === 0) {
      document.body.style.overflow = 'auto';
    }
  }

  /**
   * Force unlock all locks and restore scrolling.
   * Use with caution - only for cleanup scenarios.
   */
  forceUnlock(): void {
    if (!isPlatformBrowser(this.platformId)) {
      return;
    }

    this.lockCount = 0;
    document.body.style.overflow = 'auto';
  }

  /**
   * Get current lock count (useful for debugging)
   */
  getLockCount(): number {
    return this.lockCount;
  }
}
