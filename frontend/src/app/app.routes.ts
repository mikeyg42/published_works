import { Routes } from '@angular/router';

export const routes: Routes = [
  {
    path: '',
    loadComponent: () => import('./pages/home/home.component').then(m => m.HomeComponent),
    title: 'Michael Glendinning - Neuroscience Researcher & Software Engineer'
  },
  {
    path: 'publications',
    loadComponent: () => import('./pages/publications/publications.component').then(m => m.PublicationsComponent),
    title: 'Publications - Michael Glendinning'
  },
  {
    path: 'projects',
    loadComponent: () => import('./pages/projects/projects.component').then(m => m.ProjectsComponent),
    title: 'Projects - Michael Glendinning'
  },
  {
    path: 'training',
    loadComponent: () => import('./pages/training/training.component').then(m => m.TrainingComponent),
    title: 'Training & Experience - Michael Glendinning'
  },
  {
    path: 'maze',
    loadComponent: () => import('./pages/maze-showcase/maze-showcase.component').then(m => m.MazeShowcaseComponent),
    title: 'Hexagonal Maze Solver - Michael Glendinning'
  },
  // Legacy routes - redirect to new paths
  {
    path: 'portfolio',
    redirectTo: 'projects',
    pathMatch: 'full'
  },
  {
    path: 'about',
    redirectTo: '',
    pathMatch: 'full'
  },
  // Development/test routes
  {
    path: 'cube-test',
    loadComponent: () => import('./cube-animation/components/cube-animation.component').then(m => m.CubeAnimationComponent),
    title: 'Cube Animation Test - GPU Renderer'
  },
  // Catch-all redirect
  {
    path: '**',
    redirectTo: ''
  }
];
