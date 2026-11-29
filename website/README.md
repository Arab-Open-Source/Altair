# Altair website

The Altair landing page and documentation are built with Astro and deployed to GitHub Pages.

## Requirements

- Node.js 22.23.4 or newer. CI uses Node.js 24.
- npm.

## Local development

```sh
npm ci
npm run dev
```

Astro serves the site under `http://localhost:4321/Altair` because the production site lives at the `/Altair` repository path and uses no trailing slash.

## Content

- Documentation lives in `src/content/docs/` as Markdown with typed frontmatter.
- Navigation order and grouping come from `group` and `order` in each file.
- Landing-page sections and shared chrome live in `src/components/`.
- Global tokens and documentation styles live in `src/styles/`.
- The client search index is generated at build time from the docs collection.

## Verification

```sh
npm run check
npm run test:smoke
```

The smoke test builds the site, starts a preview server and checks the homepage, quick-start tabs, theme switching, search, documentation, code copying, mobile navigation, internal links, no-script content and the 404 page.

## Production build

```sh
npm run build
```

Static output is written to `dist/`. The `Deploy website` workflow runs the type check and build, then uploads `website/dist` as the GitHub Pages artifact.
