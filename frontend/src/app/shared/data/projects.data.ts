import { PortfolioProject } from '../models/publication.interface';

/**
 * Featured projects for portfolio display
 */
export const PROJECTS: PortfolioProject[] = [
  {
    id: 'maze-solver',
    title: 'Hexagonal Maze Solver & GPU Renderer',
    description: 'Full-stack constraint programming system with WebGPU path tracing visualization, Rust optimization, and distributed Redis caching.',
    longDescription: 'A maze pathfinding system using Google OR-Tools CP-SAT solver with a PyO3-based Rust extension for performance-critical operations. The Angular frontend features Three.js scene management with a custom WebGPU path tracing renderer written in Rust using wgpu. Backend uses FastAPI with Redis/RediSearch for O(log n) distributed work pool queries. Includes optional Claude Agent SDK integration for AI-powered shader error diagnosis.',
    technologies: ['Angular', 'TypeScript', 'Python', 'Rust', 'WebGPU', 'WGSL', 'Three.js', 'FastAPI', 'OR-Tools', 'Redis', 'Docker', 'GCP'],
    demoUrl: '/maze',
    githubUrl: 'https://github.com/mikeyg42',
    featured: true
  },
  {
    id: 'webcam-security',
    title: 'WebRTC Security Camera System',
    description: 'Go-based security camera with OpenCV motion detection, WebRTC streaming via Pion, and Tailscale mesh networking.',
    longDescription: 'A dual-language security camera system featuring a Go backend for camera capture, OpenCV-based motion detection, and video recording with configurable cooldown periods. Uses Pion WebRTC for real-time streaming through ion-sfu, with a Node.js WebSocket proxy managing multi-room sessions. Includes JWT authentication, Tailscale integration for secure remote access, and email notifications via MailSlurp API.',
    technologies: ['Go', 'OpenCV', 'WebRTC', 'Pion', 'Node.js', 'WebSockets', 'Docker', 'Tailscale', 'JWT'],
    githubUrl: 'https://github.com/mikeyg42/webcam',
    featured: true
  },
  {
    id: 'ralph-loop',
    title: 'Ralph: Multi-Agent E2E Debugger',
    description: 'AI-powered iterative debugging loop for Angular applications using Claude agents and Playwright.',
    longDescription: 'A multi-agent system that automates E2E test debugging for Angular applications. Orchestrates specialized Claude agents (analyst, implementer, reviewer, security, gestalt) in iterative loops to diagnose failures, propose minimal fixes, and evaluate changes. Features sandboxed execution, preflight validation, and automatic KEEP/REVERT decisions based on test outcomes.',
    technologies: ['TypeScript', 'Node.js', 'Playwright', 'Claude AI', 'Shell', 'Angular'],
    githubUrl: 'https://github.com/anthropics/ralph-loop',
    featured: true
  },
  {
    id: 'histology-tools',
    title: 'Whole Slide Image Processing Toolkit',
    description: 'MATLAB library for semi-automated segmentation, registration, and analysis of chromogenic immunohistochemistry images.',
    longDescription: 'A comprehensive MATLAB toolkit for processing whole slide images (WSI) of brightfield histology. Includes 8 segmentation algorithms and 6 refinement strategies for foreground/background separation of gigabyte-scale TIFF files. Features multi-stage image registration combining affine transforms, local spatial transforms, and Thirion\'s demons algorithm. Also provides randomized ROI subsampling tools for rigorous statistical analysis.',
    technologies: ['MATLAB', 'Image Processing', 'Computer Vision', 'Statistical Analysis'],
    githubUrl: 'https://github.com/mikeyg42/Tools_histology_images',
    featured: true
  },
  {
    id: 'adhd-clock',
    title: 'ADHD Focus Clock',
    description: 'Python desktop app converting a secondary monitor into a bold digital clock with periodic attention alerts.',
    longDescription: 'A lightweight Python application designed for individuals with ADHD, transforming a small secondary monitor into a high-visibility digital clock. Features configurable timed alerts that flash red every 15 minutes as time-awareness reminders, customizable appearance settings, and minimal resource usage. Distributed with pre-compiled macOS ARM64 binaries.',
    technologies: ['Python', 'Tkinter', 'Desktop App'],
    githubUrl: 'https://github.com/mikeyg42/adhd_clock',
    featured: false
  }
];
