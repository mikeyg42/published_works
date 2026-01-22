import { Component } from '@angular/core';
import { CommonModule } from '@angular/common';
import { RouterModule } from '@angular/router';
import { PortfolioProject } from '../../shared/models/publication.interface';

@Component({
  selector: 'app-portfolio',
  templateUrl: './portfolio.component.html',
  styleUrls: ['./portfolio.component.scss'],
  standalone: true,
  imports: [CommonModule, RouterModule]
})
export class PortfolioComponent {
  projects: PortfolioProject[] = [
    {
      id: 'maze-solver',
      title: 'Hexagonal Maze Solver',
      description: 'Full-stack application with FastAPI backend, Rust optimization, and Angular frontend featuring WebGPU path tracing visualization. Solves maze component pathfinding problems using OR-Tools constraint programming.',
      technologies: ['Angular', 'TypeScript', 'Python', 'Rust', 'WebGPU', 'Three.js', 'FastAPI', 'OR-Tools'],
      githubUrl: 'https://github.com/mikeyg42',
      featured: true
    },
    // Add more projects here as needed
  ];

  get featuredProjects() {
    return this.projects.filter(p => p.featured);
  }

  get otherProjects() {
    return this.projects.filter(p => !p.featured);
  }
}
