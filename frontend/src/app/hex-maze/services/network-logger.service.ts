// network-logger.service.ts
import { Injectable, inject, PLATFORM_ID } from '@angular/core';
import { isPlatformBrowser } from '@angular/common';
import { environment } from '../../../environments/environment';

interface NetworkLog {
  timestamp: string;
  direction: 'outgoing' | 'incoming';
  service: 'maze-solver' | 'gpu-renderer';
  type: 'websocket' | 'rest' | 'frame';
  sessionId: string | null;
  data: any;
  metadata?: {
    url?: string;
    size?: number;
    frameNumber?: number;
    messageType?: string;
  };
}

@Injectable({
  providedIn: 'root'
})
export class NetworkLoggerService {
  private platformId = inject(PLATFORM_ID);
  private logs: NetworkLog[] = [];
  private readonly MAX_LOGS = 100; // Keep last 100 logs in memory
  private readonly STORAGE_KEY = 'maze-network-logs';
  private enabled: boolean = false;

  constructor() {
    // Enable logging if environment flag is set
    this.enabled = (environment as any).enableNetworkLogging || false;

    if (this.enabled) {
      console.log('🔍 Network logging ENABLED');
      this.loadLogsFromStorage();
    }
  }

  /**
   * Log an outgoing request to maze solver
   */
  logMazeSolverRequest(sessionId: string, requestData: any, url: string, type: 'websocket' | 'rest' = 'websocket'): void {
    if (!this.enabled) return;

    const log: NetworkLog = {
      timestamp: new Date().toISOString(),
      direction: 'outgoing',
      service: 'maze-solver',
      type,
      sessionId,
      data: requestData,
      metadata: {
        url,
        size: JSON.stringify(requestData).length
      }
    };

    this.addLog(log);
    console.log(`📤 [MAZE-SOLVER REQUEST - ${type.toUpperCase()}]`, log);
  }

  /**
   * Log an incoming response from maze solver
   */
  logMazeSolverResponse(sessionId: string | null, responseData: any, messageType?: string, type: 'websocket' | 'rest' = 'websocket'): void {
    if (!this.enabled) return;

    const log: NetworkLog = {
      timestamp: new Date().toISOString(),
      direction: 'incoming',
      service: 'maze-solver',
      type,
      sessionId,
      data: responseData,
      metadata: {
        messageType: messageType || responseData.type,
        size: JSON.stringify(responseData).length
      }
    };

    this.addLog(log);
    console.log(`📥 [MAZE-SOLVER RESPONSE - ${type.toUpperCase()}]`, log);
  }

  /**
   * Log an outgoing request to GPU renderer
   */
  logGpuRendererRequest(sessionId: string, requestData: any, url: string): void {
    if (!this.enabled) return;

    const log: NetworkLog = {
      timestamp: new Date().toISOString(),
      direction: 'outgoing',
      service: 'gpu-renderer',
      type: 'websocket',
      sessionId,
      data: requestData,
      metadata: {
        url,
        size: JSON.stringify(requestData).length
      }
    };

    this.addLog(log);
    console.log('📤 [GPU-RENDERER REQUEST]', log);
  }

  /**
   * Log an incoming frame from GPU renderer
   */
  logGpuRendererFrame(sessionId: string | null, frameBlob: Blob, frameNumber: number): void {
    if (!this.enabled) return;

    const log: NetworkLog = {
      timestamp: new Date().toISOString(),
      direction: 'incoming',
      service: 'gpu-renderer',
      type: 'frame',
      sessionId,
      data: {
        type: 'binary_frame',
        blobSize: frameBlob.size,
        blobType: frameBlob.type,
        note: 'Binary frame data not serialized (too large)'
      },
      metadata: {
        size: frameBlob.size,
        frameNumber
      }
    };

    this.addLog(log);
    console.log('📥 [GPU-RENDERER FRAME]', log);
  }

  /**
   * Log GPU renderer text message (ping/pong/status)
   */
  logGpuRendererMessage(sessionId: string | null, messageData: any): void {
    if (!this.enabled) return;

    const log: NetworkLog = {
      timestamp: new Date().toISOString(),
      direction: 'incoming',
      service: 'gpu-renderer',
      type: 'websocket',
      sessionId,
      data: messageData,
      metadata: {
        messageType: messageData.type,
        size: JSON.stringify(messageData).length
      }
    };

    this.addLog(log);
    console.log('📥 [GPU-RENDERER MESSAGE]', log);
  }

  /**
   * Add log to memory and storage
   */
  private addLog(log: NetworkLog): void {
    this.logs.push(log);

    // Trim logs if exceeding max
    if (this.logs.length > this.MAX_LOGS) {
      this.logs = this.logs.slice(-this.MAX_LOGS);
    }

    // Save to localStorage
    this.saveLogsToStorage();
  }

  /**
   * Save logs to localStorage (browser only)
   */
  private saveLogsToStorage(): void {
    if (!isPlatformBrowser(this.platformId)) return;

    try {
      localStorage.setItem(this.STORAGE_KEY, JSON.stringify(this.logs));
    } catch (error) {
      console.error('Failed to save logs to localStorage:', error);
    }
  }

  /**
   * Load logs from localStorage (browser only)
   */
  private loadLogsFromStorage(): void {
    if (!isPlatformBrowser(this.platformId)) return;

    try {
      const stored = localStorage.getItem(this.STORAGE_KEY);
      if (stored) {
        this.logs = JSON.parse(stored);
        console.log(`📋 Loaded ${this.logs.length} logs from storage`);
      }
    } catch (error) {
      console.error('Failed to load logs from localStorage:', error);
      this.logs = [];
    }
  }

  /**
   * Get all logs
   */
  getLogs(): NetworkLog[] {
    return [...this.logs];
  }

  /**
   * Get logs for specific session
   */
  getLogsForSession(sessionId: string): NetworkLog[] {
    return this.logs.filter(log => log.sessionId === sessionId);
  }

  /**
   * Get logs by service
   */
  getLogsByService(service: 'maze-solver' | 'gpu-renderer'): NetworkLog[] {
    return this.logs.filter(log => log.service === service);
  }

  /**
   * Clear all logs (browser only for localStorage)
   */
  clearLogs(): void {
    this.logs = [];
    if (isPlatformBrowser(this.platformId)) {
      localStorage.removeItem(this.STORAGE_KEY);
    }
    console.log('🗑️ All logs cleared');
  }

  /**
   * Export logs as JSON file (browser only)
   */
  exportLogs(): void {
    if (!isPlatformBrowser(this.platformId)) {
      console.warn('Cannot export logs in server environment');
      return;
    }

    if (this.logs.length === 0) {
      console.warn('No logs to export');
      return;
    }

    const dataStr = JSON.stringify(this.logs, null, 2);
    const dataBlob = new Blob([dataStr], { type: 'application/json' });
    const url = URL.createObjectURL(dataBlob);

    const link = document.createElement('a');
    link.href = url;
    link.download = `network-logs-${new Date().toISOString()}.json`;
    link.click();

    URL.revokeObjectURL(url);
    console.log('📁 Logs exported successfully');
  }

  /**
   * Get summary statistics
   */
  getStats(): any {
    const stats = {
      total: this.logs.length,
      bySevice: {
        mazeSolver: this.logs.filter(l => l.service === 'maze-solver').length,
        gpuRenderer: this.logs.filter(l => l.service === 'gpu-renderer').length
      },
      byDirection: {
        outgoing: this.logs.filter(l => l.direction === 'outgoing').length,
        incoming: this.logs.filter(l => l.direction === 'incoming').length
      },
      sessions: new Set(this.logs.map(l => l.sessionId).filter(Boolean)).size,
      frames: this.logs.filter(l => l.type === 'frame').length
    };

    return stats;
  }

  /**
   * Check if logging is enabled
   */
  isEnabled(): boolean {
    return this.enabled;
  }

  /**
   * Pretty print the last N logs to console
   */
  printRecentLogs(count: number = 10): void {
    const recent = this.logs.slice(-count);
    console.group(`📋 Last ${count} Network Logs`);
    recent.forEach(log => {
      const icon = log.direction === 'outgoing' ? '📤' : '📥';
      const service = log.service === 'maze-solver' ? 'MAZE' : 'GPU';
      console.log(`${icon} [${service}] ${log.timestamp}:`, log.data);
    });
    console.groupEnd();
  }
}
