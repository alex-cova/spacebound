# Spacebound website

The Vinext App Router site runs on Cloudflare Workers. All commands run from
`web/` with Node.js 24 or 26 and npm. No Swift toolchain or secrets are needed.

```sh
npm ci
npm run dev
```

## Verify locally

```sh
npm run check
npm run build
npx wrangler deploy --dry-run
npm run preview
```

## Publish

Run `npm run deploy` from an authenticated Wrangler session. For a connected
repository, set the Workers Builds root directory to `web`, build command to
`npm run build`, and deploy command to `npx wrangler deploy`. Use the Worker
name `spacebound-web` or change it in `wrangler.jsonc` to match your project.

The Vite build generates the Worker and its static assets together. Deploy
both via Wrangler. The client directory alone does not serve the homepage.

The hero uses the repository mission patch encoded as WebP. Click the star
field for a speed burst. Reduced motion starts paused and browsers without
WebGL 2 retain the static logo and dark background.
