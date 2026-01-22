import { Component, inject } from '@angular/core';
import { CommonModule } from '@angular/common';
import { BoldNamePipe } from '../../bold-name.pipe';
import { ModalComponent } from '../../modal/modal.component';
import { Publication } from '../../shared/models/publication.interface';
import { ScrollLockService } from '../../shared/services/scroll-lock.service';
import { ARTICLES } from '../../shared/data/publications.articles';
import { ABSTRACTS } from '../../shared/data/publications.abstracts';

@Component({
  selector: 'app-publications',
  templateUrl: './publications.component.html',
  styleUrls: ['./publications.component.scss'],
  standalone: true,
  imports: [CommonModule, BoldNamePipe, ModalComponent]
})
export class PublicationsComponent {
  private scrollLockService = inject(ScrollLockService);
  expandedPublicationId: number | null = null;

  // Modal state
  isModalOpen = false;
  modalSrc = '';
  isVideoModal = false;
  modalImageWidth?: number;
  modalImageHeight?: number;

  toggleAbstract(publicationId: number) {
    this.expandedPublicationId =
      this.expandedPublicationId === publicationId ? null : publicationId;
  }

  openModal(src: string, isVideo: boolean, width?: number, height?: number) {
    this.isModalOpen = true;
    this.modalSrc = src;
    this.isVideoModal = isVideo;
    this.modalImageWidth = width;
    this.modalImageHeight = height;
    this.scrollLockService.lock();
  }

  closeModal() {
    this.isModalOpen = false;
    this.modalSrc = '';
    this.scrollLockService.unlock();
  }

  // Computed metrics
  get totalPublications(): number {
    return this.articles.length + this.abstracts.length;
  }

  get totalArticles(): number {
    return this.articles.length;
  }

  get totalAbstracts(): number {
    return this.abstracts.length;
  }

  get yearsActive(): { start: string; end: string; span: number } {
    const allPubs = [...this.articles, ...this.abstracts];
    const years = allPubs.map(p => parseInt(p.year)).sort();
    const start = Math.min(...years);
    const end = Math.max(...years);
    return {
      start: start.toString(),
      end: end.toString(),
      span: end - start + 1
    };
  }

  get timelineMarkers(): { publication: Publication; position: number; date: Date }[] {
    const allPubs = [...this.articles, ...this.abstracts];

    // Calculate min and max dates for normalization
    const dates = allPubs.map(p => new Date(parseInt(p.year), (p.month || 6) - 1));
    const minDate = new Date(Math.min(...dates.map(d => d.getTime())));
    const maxDate = new Date(Math.max(...dates.map(d => d.getTime())));
    const dateRange = maxDate.getTime() - minDate.getTime();

    // Create markers with positions (0-100%)
    return allPubs.map(pub => {
      const pubDate = new Date(parseInt(pub.year), (pub.month || 6) - 1);
      const position = ((pubDate.getTime() - minDate.getTime()) / dateRange) * 100;

      return {
        publication: pub,
        position,
        date: pubDate
      };
    }).sort((a, b) => a.date.getTime() - b.date.getTime());
  }

  get timelineYearMarkers(): { year: string; position: number }[] {
    const years = new Set([...this.articles, ...this.abstracts].map(p => p.year));
    const sortedYears = Array.from(years).sort();

    const firstYear = parseInt(sortedYears[0]);
    const lastYear = parseInt(sortedYears[sortedYears.length - 1]);
    const yearRange = lastYear - firstYear;

    return sortedYears.map(year => ({
      year,
      position: ((parseInt(year) - firstYear) / yearRange) * 100
    }));
  }

  articles: Publication[] = ARTICLES;
  abstracts: Publication[] = ABSTRACTS;
}
