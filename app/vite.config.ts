// Vite builds three static pages (home, live, prereg) with relative asset paths, so the site works from any folder
// of any static host. `node scripts/build-data.ts` runs first and writes src/generated/site-data.json from the repo's
// committed reports (see scripts/build-data.ts).
import { resolve } from "node:path";
import { defineConfig } from "vitest/config";

export default defineConfig({
  base: "./",
  build: {
    outDir: "dist",
    emptyOutDir: true,
    target: "es2022",
    rollupOptions: {
      input: {
        home: resolve(import.meta.dirname, "index.html"),
        live: resolve(import.meta.dirname, "live/index.html"),
        prereg: resolve(import.meta.dirname, "prereg/index.html"),
      },
    },
  },
  test: {
    environment: "node",
    include: ["src/**/*.test.ts", "src/**/*.test.tsx", "scripts/**/*.test.ts"],
  },
});
