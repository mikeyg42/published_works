import { Component } from '@angular/core';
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
export class HomeComponent {
  // Profile assets
  profileImageUrl = 'https://storage.googleapis.com/resume_page/content/MichaelHeadshot2.jpg';
  resumeUrl = 'https://storage.googleapis.com/resume_page/content/MichaelResume.pdf';

  // Hero content
  heroTagline = 'Bridging neuroscience research and software engineering';

  // Social links
  socialLinks: SocialLink[] = [
    { name: 'GitHub', url: 'https://github.com/mikeyg42', icon: 'bi-github' },
    { name: 'LinkedIn', url: 'https://linkedin.com/in/mikeyg42', icon: 'bi-linkedin' },
    { name: 'PubMed', url: 'https://pubmed.ncbi.nlm.nih.gov/?term=Michael+D+Glendinning', icon: 'bi-journal-medical' }
  ];
}
