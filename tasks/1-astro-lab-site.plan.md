# Plan: Astro lab website and GitHub Pages

Issue: https://github.com/labofone/home/issues/1

## Scope

- Create an Astro static site at the repository root.
- Use typed Astro content collections for lab information and research entries.
- Rebuild the supplied editorial landing page direction with confirmed Lab of One content only.
- Configure GitHub Pages for the `labofone/home` repository path and the `master` branch.
- Document local setup, content authoring, build, and the static hosting boundary.

## Slices

1. Establish the Astro app and content schemas; verify the static production build.
2. Add the designed home page and content-driven research list; verify routes and assets under `/home/`.
3. Add the GitHub Pages workflow and project documentation; verify workflow structure and final build.

## Constraints

- Do not add Vercel or Netlify-specific configuration.
- Do not invent research, biographies, portrait assets, or contact details.
- Do not edit the existing shared checkout; work only in the issue worktree.

## Risks

- The remote repository was initialized on `master` after the issue branch was created. Their histories were unrelated, so the issue branch now includes a merge commit connecting them.
- GitHub currently lists `issue/1-astro-lab-site` as the default branch even though the pull request targets `master`; the default-branch setting was not changed.

## Task List

- [x] Establish the Astro static app and typed content collections.
- [x] Build the Lab of One landing page and content-driven research detail route.
- [x] Add GitHub Pages deployment and content-authoring documentation.
- [x] Verify the built base path and generated research route.
- [x] Push the issue branch and open [pull request #2](https://github.com/labofone/home/pull/2) against `master`, linked to issue #1.

## Verification

- `npm run build`
- Confirm generated HTML and assets use the `/home/` base path.
- Check the built page at desktop and mobile widths in a browser.
- `npm test` after switching the Pages workflow to `master`.
- Parse `.github/workflows/deploy-pages.yml` and run `git diff --check`.
