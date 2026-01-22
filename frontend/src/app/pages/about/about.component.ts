import { Component } from '@angular/core';
import { CommonModule } from '@angular/common';
import { RouterModule } from '@angular/router';

@Component({
  selector: 'app-about',
  templateUrl: './about.component.html',
  styleUrls: ['./about.component.scss'],
  standalone: true,
  imports: [CommonModule, RouterModule]
})
export class AboutComponent {
  profileImageUrl = 'https://storage.googleapis.com/resume_page/content/MichaelHeadshot2.jpg';
  resumeUrl = 'https://storage.googleapis.com/resume_page/content/MichaelResume.pdf';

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
      occupied my career up until now. I hope they convey the <em>passion and dedication</em> that
      drive my work.
    </p>
  `;

  skillsData: { [key: string]: string[] } = {
    'Programming Languages': ['Python', 'TypeScript', 'JavaScript', 'Rust', 'MATLAB', 'R'],
    'Web Technologies': ['Angular', 'React', 'FastAPI', 'Node.js', 'WebGPU', 'Three.js'],
    'Data Science': ['Machine Learning', 'Signal Processing', 'Statistical Analysis', 'Data Visualization'],
    'Research': ['Experimental Design', 'Microscopy', 'Molecular Biology', 'Scientific Writing']
  };

  get skills() {
    return Object.entries(this.skillsData).map(([key, value]) => ({
      key,
      value
    }));
  }
}
