import { Component } from '@angular/core';
import { CommonModule } from '@angular/common';
import { RouterModule } from '@angular/router';
import { HexMazeComponent } from '../../hex-maze/components/hex-maze.component';

@Component({
  selector: 'app-maze-showcase',
  templateUrl: './maze-showcase.component.html',
  styleUrls: ['./maze-showcase.component.scss'],
  standalone: true,
  imports: [CommonModule, RouterModule, HexMazeComponent]
})
export class MazeShowcaseComponent {
  showInfo = true;

  technologies = [
    'Angular 18',
    'TypeScript',
    'Python',
    'Rust',
    'WebGPU',
    'Three.js',
    'FastAPI',
    'OR-Tools',
    'Redis',
    'Docker'
  ];

  toggleInfo(): void {
    this.showInfo = !this.showInfo;
  }
}
