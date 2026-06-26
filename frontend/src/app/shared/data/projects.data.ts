import { PortfolioProject } from '../models/publication.interface';

/**
 * Featured projects for portfolio display
 */
export const PROJECTS: PortfolioProject[] = [
  {
    id: 'this-website',
    title: 'This Website',
    description: 'Full-stack personal portfolio built with Angular 19, featuring serverless Cloud Run deployment and GCS integration.',
    longDescription: 'A modern personal website showcasing my projects and publications. Built with Angular 19 using standalone components, featuring a responsive design with custom SCSS styling, Bootstrap Icons, and smooth animations. Deployed on Google Cloud Run with automatic HTTPS, custom domain configuration, and Google Cloud Storage for static assets. Demonstrates full-stack web development from frontend architecture to cloud deployment.',
    technologies: ['Angular', 'TypeScript', 'SCSS', 'Google Cloud Run', 'GCS', 'Docker', 'Responsive Design'],
    demoUrl: 'https://michaelglendinning.com',
    githubUrl: 'https://github.com/mikeyg42/website',
    featured: true
  },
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
    id: 'webcam-security',
    title: 'WebRTC Security Camera System',
    description: 'Go-based security camera with OpenCV motion detection, WebRTC streaming via Pion, and Tailscale mesh networking.',
    longDescription: 'A dual-language security camera system featuring a Go backend for camera capture, OpenCV-based motion detection, and video recording with configurable cooldown periods. Uses Pion WebRTC for real-time streaming through ion-sfu, with a Node.js WebSocket proxy managing multi-room sessions. Includes JWT authentication, Tailscale integration for secure remote access, and email notifications via MailSlurp API.',
    technologies: ['Go', 'OpenCV', 'WebRTC', 'Pion', 'Node.js', 'WebSockets', 'Docker', 'Tailscale', 'JWT'],
    githubUrl: 'https://github.com/mikeyg42/webcam',
    featured: true
  },
  {
    id: 'adhd-clock',
    title: 'ADHD Focus Clock',
    description: 'PyQt5 desktop app that turns a tiny second monitor into an oversized clock with configurable time-awareness cues.',
    longDescription: 'A personal ADHD-friendly time-awareness tool built for a small secondary display. The app parks itself on an extended monitor when available, auto-scales a high-visibility custom font, supports 12-hour and 24-hour modes, and provides configurable visual flash reminders with optional hourly audio and animated text cues. Appearance, flash cadence, audio file, and volume are adjustable through a PyQt settings dialog, and the app can be packaged as a macOS bundle with PyInstaller.',
    technologies: ['Python', 'PyQt5', 'Qt Multimedia', 'PyInstaller', 'Desktop App'],
    imageUrl: '/assets/projects/adhd-clock-main.png',
    githubUrl: 'https://github.com/mikeyg42/adhd_clock',
    featured: true
  },
  {
    id: 'wine-app',
    title: 'Wine Data Analysis Platform',
    description: 'Data Incubator capstone project combining computer vision, web scraping, and big data analytics for wine recommendations.',
    longDescription: 'A data science project developed for The Data Incubator fellowship, featuring computer vision for wine label recognition, web scraping pipelines for aggregating reviews and pricing data, and machine learning models for personalized wine recommendations. Demonstrates end-to-end data engineering from collection to analysis.',
    technologies: ['Python', 'Computer Vision', 'Web Scraping', 'Machine Learning', 'Data Analytics', 'Pandas'],
    githubUrl: 'https://github.com/mikeyg42',
    featured: false
  }
];
