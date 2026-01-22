import { Component } from '@angular/core';
import { RouterOutlet } from '@angular/router';
import { NavigationComponent } from './shared/components/navigation/navigation.component';
import { FooterComponent } from './shared/components/footer/footer.component';
import { HexagonBackgroundComponent } from './shared/components/hexagon-background/hexagon-background.component';

@Component({
  selector: 'app-root',
  templateUrl: './app.component.html',
  styleUrls: ['./app.component.scss'],
  standalone: true,
  imports: [RouterOutlet, NavigationComponent, FooterComponent, HexagonBackgroundComponent]
})
export class AppComponent {
  title = 'Michael Glendinning - Portfolio';
}
