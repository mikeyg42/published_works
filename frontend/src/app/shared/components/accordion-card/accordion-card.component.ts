import { Component, Input, Output, EventEmitter } from '@angular/core';
import { CommonModule } from '@angular/common';
import { trigger, state, style, transition, animate } from '@angular/animations';

@Component({
  selector: 'app-accordion-card',
  template: `
    <div class="accordion-card" [class.expanded]="expanded">
      <button
        class="accordion-toggle"
        (click)="onToggle()"
        [attr.aria-expanded]="expanded"
        type="button"
      >
        <span class="toggle-label">{{ expanded ? collapseLabel : expandLabel }}</span>
        <i class="bi" [class.bi-chevron-down]="!expanded" [class.bi-chevron-up]="expanded"></i>
      </button>

      <div
        class="accordion-content"
        [@expandCollapse]="expanded ? 'expanded' : 'collapsed'"
        [attr.aria-hidden]="!expanded"
      >
        <div class="content-inner">
          <ng-content></ng-content>
        </div>
      </div>
    </div>
  `,
  styleUrls: ['./accordion-card.component.scss'],
  standalone: true,
  imports: [CommonModule],
  animations: [
    trigger('expandCollapse', [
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
export class AccordionCardComponent {
  @Input() expanded = false;
  @Input() expandLabel = 'Show more';
  @Input() collapseLabel = 'Show less';
  @Output() toggle = new EventEmitter<void>();

  onToggle(): void {
    this.toggle.emit();
  }
}
