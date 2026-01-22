import { Component, inject, PLATFORM_ID, OnInit, OnDestroy, ElementRef } from '@angular/core';
import { CommonModule, isPlatformBrowser } from '@angular/common';
import { RouterModule, Router, NavigationEnd } from '@angular/router';
import { ScrollLockService } from '../../services/scroll-lock.service';
import { filter } from 'rxjs/operators';
import { Subscription } from 'rxjs';

interface NavLink {
  path: string;
  label: string;
  icon: string;
}

@Component({
  selector: 'app-navigation',
  templateUrl: './navigation.component.html',
  styleUrls: ['./navigation.component.scss'],
  standalone: true,
  imports: [CommonModule, RouterModule]
})
export class NavigationComponent implements OnInit, OnDestroy {
  private scrollLockService = inject(ScrollLockService);
  private router = inject(Router);
  private platformId = inject(PLATFORM_ID);
  private elementRef = inject(ElementRef);
  private routerSubscription?: Subscription;

  isMenuOpen = false;
  currentRoute = '/';

  // Updated navigation - route-based instead of fragment-based
  navLinks: NavLink[] = [
    { path: '/', label: 'Home', icon: 'bi-house' },
    { path: '/publications', label: 'Publications', icon: 'bi-journal-text' },
    { path: '/projects', label: 'Projects', icon: 'bi-code-square' },
    { path: '/maze', label: 'Maze Demo', icon: 'bi-hexagon' }
  ];

  private scrollHandler = this.onScroll.bind(this);

  ngOnInit(): void {
    if (isPlatformBrowser(this.platformId)) {
      window.addEventListener('scroll', this.scrollHandler, { passive: true });
      this.onScroll();

      // Track current route for active state
      this.currentRoute = this.router.url;
      this.routerSubscription = this.router.events
        .pipe(filter(event => event instanceof NavigationEnd))
        .subscribe((event: NavigationEnd) => {
          this.currentRoute = event.urlAfterRedirects;
        });
    }
  }

  ngOnDestroy(): void {
    if (isPlatformBrowser(this.platformId)) {
      window.removeEventListener('scroll', this.scrollHandler);
    }
    this.routerSubscription?.unsubscribe();
  }

  private onScroll(): void {
    // Update scroll progress indicator
    const scrollTop = window.scrollY;
    const docHeight = document.documentElement.scrollHeight - window.innerHeight;
    const scrollPercent = docHeight > 0 ? (scrollTop / docHeight) * 100 : 0;

    const navContainer = this.elementRef.nativeElement.querySelector('.nav-container');
    if (navContainer) {
      navContainer.style.setProperty('--scroll-progress', `${scrollPercent}%`);
    }
  }

  toggleMenu(): void {
    this.isMenuOpen = !this.isMenuOpen;
    if (this.isMenuOpen) {
      this.scrollLockService.lock();
    } else {
      this.scrollLockService.unlock();
    }
  }

  closeMenu(): void {
    if (this.isMenuOpen) {
      this.isMenuOpen = false;
      this.scrollLockService.unlock();
    }
  }

  navigateTo(link: NavLink): void {
    this.closeMenu();
    this.router.navigate([link.path]);
  }

  isActive(link: NavLink): boolean {
    // Exact match for home, startsWith for other routes
    if (link.path === '/') {
      return this.currentRoute === '/';
    }
    return this.currentRoute.startsWith(link.path);
  }
}
