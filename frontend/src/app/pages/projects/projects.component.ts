import { Component, inject } from '@angular/core';
import { CommonModule } from '@angular/common';
import { RouterModule, Router } from '@angular/router';
import { ProjectCardComponent } from '../../shared/components/project-card/project-card.component';
import { PROJECTS } from '../../shared/data/projects.data';

@Component({
  selector: 'app-projects',
  templateUrl: './projects.component.html',
  styleUrls: ['./projects.component.scss'],
  standalone: true,
  imports: [CommonModule, RouterModule, ProjectCardComponent]
})
export class ProjectsComponent {
  private router = inject(Router);

  // All projects from shared data
  allProjects = PROJECTS;

  get featuredProjects() {
    return this.allProjects.filter(p => p.featured);
  }

  get otherProjects() {
    return this.allProjects.filter(p => !p.featured);
  }

  navigateToMaze(): void {
    this.router.navigate(['/maze']);
  }
}
