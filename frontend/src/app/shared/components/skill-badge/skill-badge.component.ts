import { Component, Input, HostBinding } from '@angular/core';
import { CommonModule } from '@angular/common';

@Component({
  selector: 'app-skill-badge',
  template: `
    <span class="skill-inner">
      <span class="skill-dot"></span>
      <span class="skill-text">{{ skill }}</span>
    </span>
  `,
  styles: [`
    :host {
      display: inline-flex;
      position: relative;
    }

    .skill-inner {
      display: inline-flex;
      align-items: center;
      gap: 0.625rem;
      padding: 0.75rem 1.25rem;
      background: rgba(88, 166, 255, 0.06);
      border: 1px solid rgba(88, 166, 255, 0.15);
      border-radius: 8px;
      color: var(--text-color, #E6EDF3);
      font-size: 1.1rem;
      font-family: 'JetBrains Mono', monospace;
      font-weight: 500;
      transition: all 0.3s cubic-bezier(0.23, 1, 0.32, 1);
      cursor: default;
      position: relative;
      overflow: hidden;

      &:hover {
        background: rgba(88, 166, 255, 0.12);
        border-color: rgba(88, 166, 255, 0.35);
        transform: translateY(-2px);
        box-shadow: 0 4px 16px rgba(88, 166, 255, 0.15);

        .skill-dot {
          transform: scale(1.4);
          box-shadow: 0 0 10px var(--accent-primary, #58A6FF);
        }
      }
    }

    .skill-dot {
      width: 8px;
      height: 8px;
      border-radius: 50%;
      background: var(--accent-primary, #58A6FF);
      transition: all 0.3s cubic-bezier(0.23, 1, 0.32, 1);
      flex-shrink: 0;
    }

    .skill-text {
      position: relative;
      z-index: 1;
    }

    :host(.highlighted) {
      .skill-inner {
        background: rgba(120, 200, 255, 0.12);
        border-color: rgba(120, 200, 255, 0.35);
        color: var(--text-color, #E6EDF3);

        &:hover {
          background: rgba(120, 200, 255, 0.18);
          border-color: rgba(120, 200, 255, 0.5);
          box-shadow: 0 4px 16px rgba(120, 200, 255, 0.2);
        }
      }

      .skill-dot {
        background: rgba(140, 210, 255, 1);
        box-shadow: 0 0 6px rgba(140, 210, 255, 0.6);
      }
    }

    :host(.primary) {
      .skill-inner {
        background: rgba(88, 166, 255, 0.1);
        border-color: rgba(88, 166, 255, 0.25);
        font-weight: 600;
      }

      .skill-dot {
        width: 10px;
        height: 10px;
      }
    }
  `],
  standalone: true,
  imports: [CommonModule]
})
export class SkillBadgeComponent {
  @Input() skill!: string;
  @Input() highlighted = false;
  @Input() primary = false;

  @HostBinding('class.highlighted')
  get isHighlighted() { return this.highlighted; }

  @HostBinding('class.primary')
  get isPrimary() { return this.primary; }
}
