import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';

export default defineConfig({
  plugins: [react()],
  server: {
    // В режиме разработки (npm run dev) запросы /api идут в локальный API
    proxy: { '/api': 'http://localhost:3000' },
  },
});
