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
}
