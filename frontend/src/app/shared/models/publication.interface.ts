export interface Publication {
  id: number;
  title: string;
  authors: string;
  journal?: string;
  meeting?: string;
  year: string;
  month?: number; // 1-12 for timeline positioning
  abstract: string;
  journalLink?: string;
  directDownload?: string;
  imageSrc?: string;
  imageSrc2?: string;
  videoSrc?: string;
  width1?: number;
  height1?: number;
  width2?: number;
  height2?: number;
  showAbstract: boolean;
  isActive: boolean;
  isExpanded: boolean;
  isHovered: boolean;
  images?: Array<{url: string, alt: string}>;
}

export interface PortfolioProject {
  id: string;
  title: string;
  description: string;
  longDescription?: string;
  technologies: string[];
  imageUrl?: string;
  demoUrl?: string;
  githubUrl?: string;
  featured: boolean;
}
