import { Component, ElementRef, ViewChild, AfterViewInit, OnDestroy, HostListener } from '@angular/core';
import { CommonModule } from '@angular/common';
import { RouterModule } from '@angular/router';
import { SocialLinksComponent, SocialLink } from '../../shared/components/social-links/social-links.component';
import { NavButtonComponent } from '../../shared/components/nav-button/nav-button.component';

@Component({
  selector: 'app-home',
  templateUrl: './home.component.html',
  styleUrls: ['./home.component.scss'],
  standalone: true,
  imports: [
    CommonModule,
    RouterModule,
    SocialLinksComponent,
    NavButtonComponent
  ]
})
export class HomeComponent implements AfterViewInit, OnDestroy {
  @ViewChild('heroPhoto') heroPhotoRef!: ElementRef<HTMLImageElement>;

  // Profile assets
  profileImageUrl = 'https://storage.googleapis.com/resume_page/content/MichaelHeadshot3.jpg';

  // Dynamic photo sizing based on natural image dimensions
  photoSize: number | null = null;
  resumeUrl = 'https://storage.googleapis.com/resume_page/content/MichaelResume.pdf';

  // Hero content
  heroTagline = 'I relish hard problems in complex topics. Through collaboration, exploration, and experimentation, I navigate complexity to find simplicity.';

  // Current year for footer
  currentYear = new Date().getFullYear();

  // Bio content (reused from about component)
  bioContent = `
    <p>
      I graduated from Columbia University in 2017 with a BA in Neuroscience and Behavior.
      In my final years at Columbia, I served as a research assistant in an
      <a href="https://woolleylab.com/" target="_blank" rel="noopener noreferrer">exceptional neuroscience lab</a>
      studying vocal learning in songbirds. There, I learned to code in MATLAB and began approaching
      problems with a computer engineering mindset. This experience introduced me to "big data,"
      machine learning, and signal processing.
    </p>
    <p>
      After graduation, I spent the subsequent 6+ years continuing to do life sciences research in
      prestigious academic labs, first at
      <a href="https://gradschool.weill.cornell.edu/faculty/heidi-stuhlmann" target="_blank" rel="noopener noreferrer">Weill Cornell Medical College</a>
      and later at
      <a href="https://www.neurology.columbia.edu/research/research-labs/agalliu-lab" target="_blank" rel="noopener noreferrer">Columbia University/NewYork-Presbyterian Hospital</a>.
      I collaborated closely with dozens of scientists and clinicians at the forefront of their
      disciplines, who trained me to become a discerning and meticulous researcher.
    </p>
    <p>
      <em>I have demonstrated the ability to advance our understanding of numerous different complex
      systems, spanning a wide gamut of methods.</em> These published works embody my commitment to
      continual learning and provide a glimpse into the nature and scope of the research that has
      occupied my career up until now.
    </p>
  `;

  // Highlighted skills for preview
  highlightedSkills = [
    'TypeScript',
    'Python',
    'Rust',
    'Angular',
    'WebGPU',
    'FastAPI',
    'Machine Learning',
    'Data Science'
  ];

  // Social links
  socialLinks: SocialLink[] = [
    { name: 'GitHub', url: 'https://github.com/mikeyg42', icon: 'bi-github' },
    { name: 'LinkedIn', url: 'https://linkedin.com/in/mikeyg42', icon: 'bi-linkedin' },
    { name: 'PubMed', url: 'https://pubmed.ncbi.nlm.nih.gov/?term=Michael+D+Glendinning', icon: 'bi-journal-medical' }
  ];

  ngAfterViewInit(): void {
    // If image is already cached/loaded, calculate size immediately
    if (this.heroPhotoRef?.nativeElement?.complete) {
      this.calculatePhotoSize();
    }
  }

  ngOnDestroy(): void {
    // Cleanup if needed
  }

  @HostListener('window:resize')
  onResize(): void {
    this.calculatePhotoSize();
  }

  onImageLoad(): void {
    this.calculatePhotoSize();
  }

  private calculatePhotoSize(): void {
    const img = this.heroPhotoRef?.nativeElement;
    if (img && img.naturalWidth && img.naturalHeight) {
      // Use min(width, height) so the circle captures as much of the face as possible
      // This ensures the "cookie cutter" circle diameter equals the shorter edge of the image
      const naturalMin = Math.min(img.naturalWidth, img.naturalHeight);

      // Scale down for layout purposes - max size based on viewport
      // Increased sizes to show more of the face
      const maxSize = window.innerWidth >= 1280 ? 320 :
                      window.innerWidth >= 1024 ? 280 :
                      window.innerWidth >= 768 ? 240 : 200;

      // Use the smaller of natural min dimension or layout max
      this.photoSize = Math.min(naturalMin, maxSize);
    }
  }
}
