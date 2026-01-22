import { Component, Input } from '@angular/core';
import { CommonModule } from '@angular/common';
import { trigger, state, style, transition, animate } from '@angular/animations';
import { Publication } from '../../models/publication.interface';

@Component({
  selector: 'app-publication-card',
  templateUrl: './publication-card.component.html',
  styleUrls: ['./publication-card.component.scss'],
  standalone: true,
  imports: [CommonModule],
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
export class PublicationCardComponent {
  @Input() publication!: Publication;
  @Input() showImages = true;

  expanded = false;

  toggleExpand(): void {
    this.expanded = !this.expanded;
  }

  getFormattedAuthors(): string {
    // Bold "Michael" variations in the authors string
    return this.publication.authors
      .replace(/Michael D\.? Glendinning/gi, '<strong>Michael D. Glendinning</strong>')
      .replace(/Michael Glendinning/gi, '<strong>Michael Glendinning</strong>');
  }

  getJournalUrl(): string {
    const link = this.publication.journalLink || '';
    if (link.startsWith('http')) {
      return link;
    }
    if (link.startsWith('10.')) {
      return `https://doi.org/${link}`;
    }
    return link;
  }
}
