import { Component, Input } from '@angular/core';
import { CommonModule } from '@angular/common';

export interface SocialLink {
  name: string;
  url: string;
  icon: string;
}

@Component({
  selector: 'app-social-links',
  template: `
    <div class="social-links" [class]="'size-' + size">
      <a
        *ngFor="let link of links"
        [href]="link.url"
        target="_blank"
        rel="noopener noreferrer"
        [attr.aria-label]="link.name"
        class="social-link"
        [title]="link.name"
      >
        <i [class]="'bi ' + link.icon"></i>
      </a>
    </div>
  `,
  styleUrls: ['./social-links.component.scss'],
  standalone: true,
  imports: [CommonModule]
})
export class SocialLinksComponent {
  @Input() links: SocialLink[] = [];
  @Input() size: 'small' | 'medium' | 'large' = 'medium';
}
