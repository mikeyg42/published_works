import { Component, inject } from '@angular/core';
import { CommonModule } from '@angular/common';
import { RouterModule, Router } from '@angular/router';
import { trigger, state, style, transition, animate } from '@angular/animations';
import { PROJECTS } from '../../shared/data/projects.data';
import { PortfolioProject } from '../../shared/models/publication.interface';

@Component({
  selector: 'app-projects',
  templateUrl: './projects.component.html',
  styleUrls: ['./projects.component.scss'],
  standalone: true,
  imports: [CommonModule, RouterModule],
  animations: [
    trigger('expandAnimation', [
      transition(':enter', [
        style({ height: 0, opacity: 0, overflow: 'hidden' }),
        animate('300ms ease-out', style({ height: '*', opacity: 1 }))
      ]),
      transition(':leave', [
        style({ height: '*', opacity: 1, overflow: 'hidden' }),
        animate('200ms ease-in', style({ height: 0, opacity: 0 }))
      ])
    ])
  ]
})
export class ProjectsComponent {
  private router = inject(Router);

  // All projects from shared data
  allProjects = PROJECTS;
  expandedProject: string | null = null;

  // Hero project - "This Website" showcased prominently
  get heroProject(): PortfolioProject | undefined {
    return this.allProjects.find(p => p.id === 'this-website');
  }

  // Featured projects (excluding hero)
  get featuredProjects(): PortfolioProject[] {
    return this.allProjects.filter(p => p.featured && p.id !== 'this-website');
  }

  // Other/unfeatured projects
  get otherProjects(): PortfolioProject[] {
    return this.allProjects.filter(p => !p.featured);
  }

  toggleProject(projectId: string): void {
    this.expandedProject = this.expandedProject === projectId ? null : projectId;
  }

  navigateToProject(project: PortfolioProject): void {
    if (project.id === 'maze-solver') {
      this.router.navigate(['/maze']);
    } else if (project.demoUrl && project.demoUrl.startsWith('/')) {
      this.router.navigate([project.demoUrl]);
    }
  }

  navigateToMaze(): void {
    this.router.navigate(['/maze']);
  }
}
