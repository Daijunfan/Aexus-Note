import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';
import { fileURLToPath, URL } from 'node:url';
import { readFileSync, realpathSync } from 'node:fs';

const projectRoot = fileURLToPath(new URL('.', import.meta.url));
const dependencyRoot = realpathSync(new URL('./node_modules', import.meta.url));
const appVersion = JSON.parse(readFileSync(new URL('./package.json', import.meta.url), 'utf8')).version as string;

export default defineConfig({
  plugins: [react()],
  define: { __AEXUS_APP_VERSION__: JSON.stringify(appVersion) },
  resolve: { alias: { '@': fileURLToPath(new URL('./src', import.meta.url)) } },
  clearScreen: false,
  cacheDir: '.vite-cache',
  server: {
    port: 1420, strictPort: true, host: '127.0.0.1',
    fs: { allow: [projectRoot, dependencyRoot] },
    proxy: {
      '/__aexus_rpc': 'http://127.0.0.1:14731',
      '/__aexus_drawio': 'http://127.0.0.1:14731',
    },
  },
  envPrefix: ['VITE_', 'TAURI_'],
  build: {
    outDir: 'dist/app',
    target: 'es2022',
    sourcemap: process.env.AEXUS_BUILD_SOURCEMAPS === '1',
    rollupOptions: {
      output: {
        onlyExplicitManualChunks: true,
        manualChunks(id) {
          if (id.startsWith('\0') || id.includes('?') || !/\.[cm]?[jt]sx?$/.test(id)) return undefined;
          if (!id.includes('/node_modules/')) {
            const source = id.split('/src/').at(-1) ?? '';
            if (/^(api|store|styles|components\/common)\//.test(source)) return 'app-foundation';
            // Shared by shell, Notes and Pages. Keep these models independent of either editor.
            if (/^components\/workspace\/(domain|blockTreeModel|studioPageCatalog)\.ts$/.test(source)) return 'page-model';
            if (source === 'utils/studioRender.ts') return 'studio-render';
            if (source.startsWith('components/ai/')) return 'ai';
            if (source.startsWith('components/editor/')) return 'note-editor';
            if (source.startsWith('components/workspace/')) return 'pages';
            if (source.startsWith('components/pad/')) return 'pad';
            if (source.startsWith('components/map/')) return 'map';
            return undefined;
          }
          const dependency = id.split('/node_modules/').at(-1) ?? '';
          if (/^(react|react-dom|scheduler)\//.test(dependency)) return 'react';
          if (/^(@tiptap\/|prosemirror-|linkifyjs\/)/.test(dependency)) return 'editor';
          if (dependency.startsWith('katex/')) return 'math';
          if (dependency.startsWith('@floating-ui/')) return 'floating';
          if (dependency.startsWith('@tauri-apps/')) return 'native';
          if (dependency.startsWith('lucide-react/')) return 'icons';
          return undefined;
        },
      },
    },
  },
});
