import { Component, Input, Output, EventEmitter } from '@angular/core';
import { CommonModule } from '@angular/common';
import { RouterModule } from '@angular/router';
import { trigger, state, style, transition, animate } from '@angular/animations';
import { PortfolioProject } from '../../models/publication.interface';

@Component({
  selector: 'app-project-card',
  templateUrl: './project-card.component.html',
  styleUrls: ['./project-card.component.scss'],
  standalone: true,
  imports: [CommonModule, RouterModule],
  animations: [
    trigger('expandContent', [
      state('collapsed', style({
        height: '0',
        opacity: 0,
        overflow: 'hidden'
      })),
      state('expanded', style({
        height: '*',
        opacity: 1
      })),
      transition('collapsed <=> expanded', [
        animate('300ms cubic-bezier(0.4, 0, 0.2, 1)')
      ])
    ])
  ]
})
export class ProjectCardComponent {
  @Input() project!: PortfolioProject;
  @Input() isMazeProject = false;
  @Output() viewDemo = new EventEmitter<void>();

  expanded = false;

  toggleExpand(): void {
    this.expanded = !this.expanded;
  }

  onViewDemo(event: Event): void {
    event.stopPropagation();
    this.viewDemo.emit();
  }
}
