# Implementation Plan: serve harness releases from the public site — #75

Companion to `ayat-aboalnaga/harness` PR #106. The harness repository is
private, so an anonymous GitHub Release download returns 404. This repository
is public and deploys `public/` to GitHub Pages at
`https://labofone.github.io/home`, so it can serve the installer and archives
instead.

The harness side adds `scripts/publish-release.sh`, which writes this layout
from a built release, and a `publish-pages` job in its release workflow. This
change bootstraps the layout with the existing `v0.1.0` artifacts and adds the
site-side test.

## Layout

```text
public/releases/install.sh
public/releases/latest.txt
public/releases/<tag>/harness-<tag>.tar.gz
public/releases/<tag>/harness-<tag>.zip
public/releases/<tag>/install.sh
public/releases/<tag>/SHA256SUMS
```

## Task List

- [x] Publish `public/releases/install.sh` and `latest.txt` for `v0.1.0`.
- [x] Publish the `v0.1.0` archive, zip, installer, and `SHA256SUMS`.
- [x] Add `public/releases/index.html` with the one-step command.
- [x] Add `tests/releases.test.mjs` for the layout, checksums, and installer base.
- [x] Replace the copied harness CI steps with this site's `npm test`.
- [x] Document the release path in `README.md`.

## Verification

- `npm ci && npm test` builds the site and runs the output tests.
- `sha256sum -c public/releases/v0.1.0/SHA256SUMS` verifies the published files.
- The Pages deploy runs on merge to `master`; the live URL is verified after
  that deploy.

## Limits

- The `v0.1.0` archive predates the one-step installer, so its internal
  `install.sh` is old. The top-level `public/releases/install.sh` is the new
  installer; the archive is only the payload. Future releases are published by
  the harness release workflow and have matching installers.
- The site's `release.yml` is a leftover copy of the harness release workflow;
  it does not run for this change and is not part of the release path.
