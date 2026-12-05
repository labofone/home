# Lab of One

The public website for Lab of One, a small-scale independent AI research lab for advanced AI developers interested in grounding their work in research.

## Quick start

```sh
npm ci
npm run dev
```

## Commands

| Command | Description |
| --- | --- |
| `npm run dev` | Start the local Astro development server |
| `npm run build` | Generate the static site in `dist/` |
| `npm run preview` | Preview the production build locally |
| `npm test` | Build the site and verify its generated content and GitHub Pages paths |

## Content

Astro content collections live in `src/content/`.

- Edit the lab profile in `src/content/lab/lab.md`. Keep its frontmatter fields `name`, `focus`, and `audience`.
- Add a Markdown file to `src/content/research/` for a paper, note, or project. Set `title`, `description`, and `kind`; `date` and an external `url` are optional. Set `published: false` to keep a draft out of the site.
- Use the `src/content/research/template.md` file as a starting point. Replace its example metadata and text before publishing.

Published research entries appear in the research list. Entries without an external `url` also receive a static detail page at `/research/<entry-id>/` locally and `/home/research/<entry-id>/` on GitHub Pages. The collection schemas are in `src/content.config.ts`.

## GitHub Pages

This repository is `labofone/home`. The deployment workflow builds with `ASTRO_SITE_URL=https://labofone.github.io` and `ASTRO_BASE_PATH=/home`, producing `https://labofone.github.io/home/` URLs. It runs on pushes to `master`. In the repository settings, set Pages' build and deployment source to **GitHub Actions**.

Astro uses its normal static output in `dist/`. Locally, the default base is `/`; the GitHub workflow supplies `/home`. No provider adapter is configured, so a future Vercel or Netlify deployment can use `npm run build` and `dist/` without changing the app. Set `ASTRO_SITE_URL` to the canonical deployment URL if one is needed.

## Releases

`public/releases/` serves the Agent Harness installer and release archives at
`https://labofone.github.io/home/releases/`. The harness repository is private, so its GitHub Release assets cannot be downloaded anonymously; the harness release workflow publishes the same files here with `scripts/publish-release.sh` in that repository.

The one-step install is:

```sh
curl -fsSL https://labofone.github.io/home/releases/install.sh | bash
```

`latest.txt` names the current tag; each `releases/<tag>/` directory carries the archive, the zip, the installer, and `SHA256SUMS`. `npm test` checks that the layout is present, the checksums match, and the installer points at this site.
