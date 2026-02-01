import {
  Component,
  ElementRef,
  ViewChild,
  AfterViewInit,
  OnDestroy,
  inject,
  PLATFORM_ID,
  Input
} from '@angular/core';
import { CommonModule, isPlatformBrowser } from '@angular/common';

// A point on the hex grid
interface GridPoint {
  q: number;  // Axial coordinate
  r: number;  // Axial coordinate
}

// An edge in the hex grid (defined by two vertices)
interface Edge {
  from: GridPoint;
  to: GridPoint;
}

// A walker that traverses the hex grid
interface HexWalker {
  // Grid settings
  scale: number;           // Size of hexagons in this walker's grid
  offsetX: number;         // Grid offset to create variety
  offsetY: number;

  // Current position and direction
  currentPos: GridPoint;
  currentDirection: number; // 0-5, representing 6 possible directions

  // Path history
  path: GridPoint[];       // All visited vertices
  visitedEdges: Set<string>; // Edge keys for crossing detection

  // Visual properties
  color: string;
  lineWidth: number;
  opacity: number;

  // Animation state
  progress: number;        // 0-1 progress along current edge
  speed: number;
  state: 'walking' | 'fading';
  maxLength: number;       // Max path length before fading
}

@Component({
  selector: 'app-hexagon-background',
  standalone: true,
  imports: [CommonModule],
  template: `
    <canvas
      #canvas
      class="hexagon-canvas"
      [style.opacity]="canvasOpacity"
    ></canvas>
  `,
  styles: [`
    :host {
      position: fixed;
      top: 0;
      left: 0;
      width: 100%;
      height: 100%;
      pointer-events: none;
      z-index: 0;
    }

    .hexagon-canvas {
      width: 100%;
      height: 100%;
      transition: opacity 0.5s ease;
    }
  `]
})
export class HexagonBackgroundComponent implements AfterViewInit, OnDestroy {
  @ViewChild('canvas') canvasRef!: ElementRef<HTMLCanvasElement>;
  @Input() maxWalkers = 4;
  @Input() canvasOpacity = 0.5;

  private platformId = inject(PLATFORM_ID);
  private ctx: CanvasRenderingContext2D | null = null;
  private animationId: number | null = null;
  private walkers: HexWalker[] = [];
  private lastSpawnTime = 0;
  private spawnInterval = 4000;
  private prefersReducedMotion = false;

  // Direction vectors for hex grid (pointy-top orientation)
  // Each direction is 60 degrees apart
  private directions = [
    { dq: 1, dr: 0 },   // 0: East
    { dq: 0, dr: 1 },   // 1: Southeast
    { dq: -1, dr: 1 },  // 2: Southwest
    { dq: -1, dr: 0 },  // 3: West
    { dq: 0, dr: -1 },  // 4: Northwest
    { dq: 1, dr: -1 },  // 5: Northeast
  ];

  // Colors matching your theme
  private colors = [
    { stroke: 'rgba(88, 166, 255, 0.35)', glow: 'rgba(88, 166, 255, 0.2)' },
    { stroke: 'rgba(88, 166, 255, 0.28)', glow: 'rgba(88, 166, 255, 0.15)' },
    { stroke: 'rgba(212, 165, 116, 0.32)', glow: 'rgba(212, 165, 116, 0.18)' },
    { stroke: 'rgba(212, 165, 116, 0.26)', glow: 'rgba(212, 165, 116, 0.14)' },
  ];

  ngAfterViewInit(): void {
    if (!isPlatformBrowser(this.platformId)) return;

    this.prefersReducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    if (this.prefersReducedMotion) return;

    const canvas = this.canvasRef.nativeElement;
    this.ctx = canvas.getContext('2d');

    this.resizeCanvas();
    window.addEventListener('resize', this.handleResize);
    this.animate(0);
  }

  ngOnDestroy(): void {
    if (this.animationId) {
      cancelAnimationFrame(this.animationId);
    }
    window.removeEventListener('resize', this.handleResize);
  }

  private handleResize = (): void => {
    this.resizeCanvas();
  };

  private resizeCanvas(): void {
    const canvas = this.canvasRef.nativeElement;
    const dpr = window.devicePixelRatio || 1;
    canvas.width = window.innerWidth * dpr;
    canvas.height = window.innerHeight * dpr;
    if (this.ctx) {
      this.ctx.scale(dpr, dpr);
    }
  }

  private animate = (timestamp: number): void => {
    if (!this.ctx) return;

    const width = window.innerWidth;
    const height = window.innerHeight;

    this.ctx.clearRect(0, 0, width, height);

    // Spawn new walker if needed
    if (
      timestamp - this.lastSpawnTime > this.spawnInterval &&
      this.walkers.length < this.maxWalkers
    ) {
      this.spawnWalker(width, height);
      this.lastSpawnTime = timestamp;
    }

    // Update and draw walkers
    this.walkers = this.walkers.filter(walker => {
      this.updateWalker(walker);
      this.drawWalker(walker, width, height);
      return walker.opacity > 0.01;
    });

    this.animationId = requestAnimationFrame(this.animate);
  };

  private spawnWalker(width: number, height: number): void {
    // Different scales for variety
    const scales = [60, 80, 100, 120];
    const scale = scales[Math.floor(Math.random() * scales.length)];

    // Random offset for grid variety
    const offsetX = Math.random() * scale;
    const offsetY = Math.random() * scale;

    // Start position - convert screen coords to grid coords
    const startX = Math.random() * width;
    const startY = Math.random() * height;
    const startPos = this.screenToGrid(startX, startY, scale, offsetX, offsetY);

    const colorSet = this.colors[Math.floor(Math.random() * this.colors.length)];

    this.walkers.push({
      scale,
      offsetX,
      offsetY,
      currentPos: startPos,
      currentDirection: Math.floor(Math.random() * 6),
      path: [startPos],
      visitedEdges: new Set(),
      color: colorSet.stroke,
      lineWidth: 1.5 + Math.random() * 1,
      opacity: 1,
      progress: 0,
      speed: 0.008 + Math.random() * 0.006,
      state: 'walking',
      maxLength: 40 + Math.floor(Math.random() * 60) // 40-100 segments
    });
  }

  private updateWalker(walker: HexWalker): void {
    if (walker.state === 'fading') {
      walker.opacity -= 0.004;
      return;
    }

    walker.progress += walker.speed;

    if (walker.progress >= 1) {
      walker.progress = 0;

      // Move to next vertex
      const dir = this.directions[walker.currentDirection];
      const nextPos: GridPoint = {
        q: walker.currentPos.q + dir.dq,
        r: walker.currentPos.r + dir.dr
      };

      // Record the edge we just traversed
      const edgeKey = this.getEdgeKey(walker.currentPos, nextPos);
      walker.visitedEdges.add(edgeKey);

      walker.currentPos = nextPos;
      walker.path.push(nextPos);

      // Check if we should start fading
      if (walker.path.length >= walker.maxLength) {
        walker.state = 'fading';
        return;
      }

      // Choose next direction using heuristics
      walker.currentDirection = this.chooseNextDirection(walker);
    }
  }

  private chooseNextDirection(walker: HexWalker): number {
    const currentDir = walker.currentDirection;

    // At each vertex, we can turn left or right (or go straight, but we'll focus on turns)
    // In hex grid: left = (dir + 1) % 6, right = (dir + 5) % 6, straight = dir
    const options = [
      (currentDir + 1) % 6,  // Turn left (60 degrees)
      (currentDir + 5) % 6,  // Turn right (60 degrees)
      currentDir,            // Go straight
    ];

    // Score each option
    const scores = options.map(dir => this.scoreDirection(walker, dir));

    // Weighted random selection based on scores
    const totalScore = scores.reduce((a, b) => a + b, 0);
    if (totalScore <= 0) {
      // All options are bad, just pick randomly
      return options[Math.floor(Math.random() * options.length)];
    }

    let random = Math.random() * totalScore;
    for (let i = 0; i < options.length; i++) {
      random -= scores[i];
      if (random <= 0) {
        return options[i];
      }
    }

    return options[0];
  }

  private scoreDirection(walker: HexWalker, direction: number): number {
    const dir = this.directions[direction];
    const nextPos: GridPoint = {
      q: walker.currentPos.q + dir.dq,
      r: walker.currentPos.r + dir.dr
    };

    let score = 10; // Base score

    // Penalty for crossing existing path
    const edgeKey = this.getEdgeKey(walker.currentPos, nextPos);
    if (walker.visitedEdges.has(edgeKey)) {
      score -= 15; // Heavy penalty for crossing
    }

    // Check if next vertex was visited (allow, but slight penalty)
    const visitedVertex = walker.path.some(p => p.q === nextPos.q && p.r === nextPos.r);
    if (visitedVertex) {
      score -= 3;
    }

    // Compactness heuristic: prefer staying close to path centroid
    if (walker.path.length > 5) {
      const centroid = this.getPathCentroid(walker);
      const distToCentroid = Math.sqrt(
        Math.pow(nextPos.q - centroid.q, 2) +
        Math.pow(nextPos.r - centroid.r, 2)
      );

      // Prefer directions that keep us within reasonable distance of centroid
      const maxDesiredDist = Math.sqrt(walker.path.length) * 1.5;
      if (distToCentroid > maxDesiredDist) {
        score -= (distToCentroid - maxDesiredDist) * 2;
      }
    }

    // Slight preference for continuing in similar direction (smoother paths)
    const dirDiff = Math.abs(direction - walker.currentDirection);
    if (dirDiff === 0) score += 2; // Straight
    else if (dirDiff === 1 || dirDiff === 5) score += 1; // Slight turn

    return Math.max(0, score);
  }

  private getPathCentroid(walker: HexWalker): GridPoint {
    const sum = walker.path.reduce(
      (acc, p) => ({ q: acc.q + p.q, r: acc.r + p.r }),
      { q: 0, r: 0 }
    );
    return {
      q: sum.q / walker.path.length,
      r: sum.r / walker.path.length
    };
  }

  private getEdgeKey(from: GridPoint, to: GridPoint): string {
    // Create a consistent key regardless of direction
    if (from.q < to.q || (from.q === to.q && from.r < to.r)) {
      return `${from.q},${from.r}-${to.q},${to.r}`;
    }
    return `${to.q},${to.r}-${from.q},${from.r}`;
  }

  private screenToGrid(x: number, y: number, scale: number, offsetX: number, offsetY: number): GridPoint {
    // Convert screen coordinates to axial hex coordinates
    const adjustedX = x - offsetX;
    const adjustedY = y - offsetY;

    const q = (Math.sqrt(3) / 3 * adjustedX - 1 / 3 * adjustedY) / scale;
    const r = (2 / 3 * adjustedY) / scale;

    return { q: Math.round(q), r: Math.round(r) };
  }

  private gridToScreen(point: GridPoint, scale: number, offsetX: number, offsetY: number): { x: number; y: number } {
    // Convert axial hex coordinates to screen coordinates
    const x = scale * (Math.sqrt(3) * point.q + Math.sqrt(3) / 2 * point.r) + offsetX;
    const y = scale * (3 / 2 * point.r) + offsetY;
    return { x, y };
  }

  private drawWalker(walker: HexWalker, width: number, height: number): void {
    if (!this.ctx || walker.path.length < 2) return;

    const ctx = this.ctx;
    const { scale, offsetX, offsetY, path, progress, opacity, color, lineWidth, currentDirection } = walker;

    ctx.save();

    // Set up line style
    ctx.strokeStyle = color.replace(/[\d.]+\)$/, `${opacity * parseFloat(color.match(/[\d.]+\)$/)?.[0] || '0.25')})`);
    ctx.lineWidth = lineWidth;
    ctx.lineCap = 'round';
    ctx.lineJoin = 'round';

    // Draw the complete path
    ctx.beginPath();

    const startScreen = this.gridToScreen(path[0], scale, offsetX, offsetY);
    ctx.moveTo(startScreen.x, startScreen.y);

    // Draw all completed segments
    for (let i = 1; i < path.length; i++) {
      const pointScreen = this.gridToScreen(path[i], scale, offsetX, offsetY);
      ctx.lineTo(pointScreen.x, pointScreen.y);
    }

    // Draw partial current segment if walking
    if (walker.state === 'walking' && progress > 0) {
      const lastPos = path[path.length - 1];
      const dir = this.directions[currentDirection];
      const nextPos: GridPoint = {
        q: lastPos.q + dir.dq,
        r: lastPos.r + dir.dr
      };

      const lastScreen = this.gridToScreen(lastPos, scale, offsetX, offsetY);
      const nextScreen = this.gridToScreen(nextPos, scale, offsetX, offsetY);

      const currentX = lastScreen.x + (nextScreen.x - lastScreen.x) * progress;
      const currentY = lastScreen.y + (nextScreen.y - lastScreen.y) * progress;

      ctx.lineTo(currentX, currentY);

      // Draw cursor dot
      ctx.stroke();

      ctx.beginPath();
      ctx.arc(currentX, currentY, 3.5, 0, Math.PI * 2);
      ctx.fillStyle = color.replace(/[\d.]+\)$/, `${opacity * 0.9})`);
      ctx.shadowColor = color.replace(/[\d.]+\)$/, '0.5)');
      ctx.shadowBlur = 10;
      ctx.fill();
    } else {
      ctx.stroke();
    }

    ctx.restore();
  }
}
