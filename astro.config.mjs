// @ts-check
import { defineConfig } from 'astro/config';

const site = process.env.ASTRO_SITE_URL ?? 'https://labofone.github.io';
const base = process.env.ASTRO_BASE_PATH ?? '/';

export default defineConfig({
  site,
  base,
  output: 'static',
});
