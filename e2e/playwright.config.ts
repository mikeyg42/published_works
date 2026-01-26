/**
 * Playwright Configuration for Ralph Loop E2E Tests
 *
 * CHANGE (v1.2 - 2026-01-25):
 *   - Removed --disable-gpu flag (was preventing WebGPU testing)
 *   - Removed --disable-web-security flag (masks real CORS issues)
 *   - Enabled video recording on failure for visual debugging
 *
 * CHANGE (v1.1 - 2026-01-25):
 *   - Removed webServer block - tests run against deployed production site
 *   - baseURL now points to production (michaelglendinning.com)
 *   - This eliminates the "ng: not found" error from trying to start local dev server
 */

import { defineConfig, devices } from '@playwright/test';

export default defineConfig({
  testDir: './',
  testMatch: '**/*.spec.ts',

  // Sequential execution for predictable console capture
  fullyParallel: false,
  workers: 1,
  retries: 0,

  // Timeouts
  timeout: 360000,
  expect: { timeout: 30000 },

  // Reporters
  reporter: [
    ['list'],
    ['json', { outputFile: '/tmp/e2e-results.json' }],
  ],

  // NOTE: webServer block removed - we test against the deployed production site,
  // not a local dev server. This avoids the "ng: not found" error that occurred
  // when Playwright tried to run "npm run start" in the frontend directory.
  //
  // If you need to test against localhost in the future, either:
  //   1. Start the frontend manually before running tests
  //   2. Uncomment and fix the webServer block below (use npx ng serve)
  //
  // webServer: {
  //   command: 'cd ../frontend && npx ng serve --ssl',  // Use npx to find ng
  //   url: 'https://localhost:4200',
  //   reuseExistingServer: true,
  //   ignoreHTTPSErrors: true,
  //   timeout: 120000,
  // },

  use: {
    // Test against production site
    baseURL: 'https://michaelglendinning.com',
    ignoreHTTPSErrors: true,
    trace: 'retain-on-failure',
    screenshot: 'only-on-failure',
    video: 'retain-on-failure',  // Essential for debugging visual rendering issues
    viewport: { width: 1280, height: 720 },
  },

  projects: [
    {
      name: 'chromium',
      use: {
        ...devices['Desktop Chrome'],
        launchOptions: {
          // 2026-01-25: Removed --disable-gpu (breaks WebGPU testing) and --disable-web-security
          args: ['--no-sandbox'],
        },
      },
    },
  ],
});
