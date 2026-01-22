import { Component, Input, Output, EventEmitter } from '@angular/core';
import { CommonModule } from '@angular/common';
import { RouterModule } from '@angular/router';

@Component({
  selector: 'app-nav-button',
  template: `
    <a
      *ngIf="!disabled"
      [routerLink]="routerLink"
      class="nav-button"
      [class.animating]="isAnimating"
      (click)="handleClick($event)"
      (mouseenter)="isHovered = true"
      (mouseleave)="isHovered = false"
    >
      <div class="button-content">
        <i *ngIf="icon" [class]="'bi ' + icon" class="button-icon"></i>
        <span class="button-label">{{ label }}</span>
      </div>
      <div class="button-glow"></div>
      <div class="button-ring"></div>
    </a>

    <div
      *ngIf="disabled"
      class="nav-button disabled"
    >
      <div class="button-content">
        <i *ngIf="icon" [class]="'bi ' + icon" class="button-icon"></i>
        <span class="button-label">{{ label }}</span>
        <span *ngIf="subtitle" class="button-subtitle">{{ subtitle }}</span>
      </div>
      <div class="button-ring"></div>
    </div>
  `,
  styleUrls: ['./nav-button.component.scss'],
  standalone: true,
  imports: [CommonModule, RouterModule]
})
export class NavButtonComponent {
  @Input() label = '';
  @Input() routerLink: string | string[] = '/';
  @Input() icon?: string;
  @Input() subtitle?: string;
  @Input() disabled = false;
  @Output() buttonClick = new EventEmitter<void>();

  isHovered = false;
  isAnimating = false;

  handleClick(event: Event): void {
    if (this.disabled) {
      event.preventDefault();
      return;
    }

    // Trigger click animation
    this.isAnimating = true;
    this.buttonClick.emit();

    // Reset animation state after animation completes
    setTimeout(() => {
      this.isAnimating = false;
    }, 200);
  }
}
