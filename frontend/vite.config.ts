import tailwindcss from '@tailwindcss/vite';
import react from '@vitejs/plugin-react';
import { defineConfig } from 'vitest/config';

// https://vite.dev/config/
export default defineConfig({
  plugins: [react(), tailwindcss()],
  server: { port: 5173, strictPort: true },
  test: {
    environment: 'jsdom',
    setupFiles: ['./src/test/setup.ts'],
    include: ['src/**/*.test.{ts,tsx}'],
    coverage: {
      include: ['src/**/*.{ts,tsx}'],
      exclude: ['src/**/*.test.{ts,tsx}', 'src/test/**', 'src/gql/**', 'src/main.tsx'],
      // Fail `vitest run --coverage` (and so `npm run check`) below 95% on any
      // metric. Playwright doesn't count here: only Vitest runs are measured.
      thresholds: { lines: 95, statements: 95, functions: 95, branches: 95 },
    },
  },
});
