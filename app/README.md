# Foresight's site

A static site with three pages (spec v1.2 D36):

- **Overview** (`index.html`): what Foresight is, the pre-registered verdict of the KelpDAO day replayed in Foundry
  (labelled Foundry), the hero chart, where each result comes from (with its label), and the README's result table.
  The hero chart draws `reports/demo/demo.json`, which `make demo` wrote at step 5 (`0318e8b`); without that file it
  shows a pending panel and draws nothing.
- **Live** (`live/`): FR-MAIN (Live, mainnet shadow), the Mini (On-chain replay) and S0.2 (On-chain test, with its
  verdict from `reports/s02-loops.json`), read in the browser from public RPC endpoints. A contract that is not
  deployed says so and lists what will appear. The Mini ran on 2026-12-03 and is over: its panel gives the recorded
  run from `reports/mini-onchain.json` (`npx tsx ops/mini_loops.ts`), misses first, with three of its loops, the
  gate's opening, the pokes the team's minimum gap held back and vault B's runs; every transaction links to its
  explorer and is looked up on its own chain in the browser (`eth_getTransactionReceipt`: mined, successful, in the
  recorded block). FR-LAB's own panel below it reads the state the run left and never calls it live. O2 (On-chain
  test), run and stopped, is a static record: its probe (`reports/deployments/spike-o2.json`) and its two
  transactions, with no read.
- **Pre-registration** (`prereg/`): the PREREG status, the DECLARE hashes and the warm-start hashes.

All prose is in `src/content/*.md`, so the claims lint (`ops/claims_lint.ts`) reads every sentence a visitor reads.
Addresses and records are copied in at build time by `scripts/build-data.ts` from the repository's `reports/`,
`research/v12/`, `deploy/` and `README.md`; nothing is fetched at build time, and the browser only reads (`eth_call`,
`eth_getLogs`, `eth_getTransactionReceipt`), never signs or sends.

## Build, test, preview

```bash
npm ci
npm --prefix app ci
npm --prefix app run build
npm --prefix app test
npm --prefix app run preview
```

The build writes `app/dist/`, which any static host can serve from any folder (all links are relative). Set
`FORESIGHT_REPO_URL` to a repository URL ending in `/blob/<branch>` to turn repository paths in the prose into links.
The app's tests import the repository's own `ops/` code, so run the root `npm ci` first; CI runs these steps in the
`app` workflow (`.github/workflows/app.yml`), and the `pages` workflow publishes the build (below).

## Publish on GitHub Pages

`.github/workflows/pages.yml` builds the site and deploys `app/dist` to GitHub Pages with GitHub's official actions
(`configure-pages`, `upload-pages-artifact`, `deploy-pages`) on every push to `main`, and by hand from the Actions tab.
Its build sets `FORESIGHT_REPO_URL` to the repository at the pushed commit, so repository paths in the prose become
links. It does nothing until both of these hold; nothing is published before then:

1. The repository is public (Settings → General → Danger Zone → Change repository visibility).
2. Pages deploys from GitHub Actions (Settings → Pages → Build and deployment → Source: **GitHub Actions**).

Then push to `main`, or run the `pages` workflow from the Actions tab (Run workflow). The site's address is shown on
the workflow run and under Settings → Pages, usually `https://OWNER.github.io/REPOSITORY/` for the repository's owner and name; put it in the README's
first lines once it is live.

**Known `npm audit` finding.** `npm audit` reports `ws` (a WebSocket library that `viem` depends on) under
GHSA-37g9-w4hg-h9qr. The site never opens a WebSocket: every read in the browser goes through viem's `http`
transport (`src/lib/rpc.ts`), and nothing runs a server, so the vulnerable code is not reached. It is left as it is
rather than forcing a `viem` version the site was not tested with.

## The hero chart's input

`make demo` writes `reports/demo/demo.json`; the chart reads its `hero` object (the type `HeroSeries` in
`src/lib/site-data.ts`): `label`, `venue` ("Foundry" or "On-chain replay"), `market`, and per tick `t` (unix
seconds), `uPeak` and `q90` (fractions, the published `min(lane, 1)`), `netBp` and `ensMinusRuleBp` (signed basis
points or null); plus `gate` intervals, `runs` (`by`: "team" or "foresight", optional `tx`), `withdrawals` (ETH)
and `markers`. A file that does not match is reported, not drawn. The same drawing as a standalone figure:

```bash
npm --prefix app run hero-svg
```

It writes `reports/figures/hero.svg` (the README's figure) when `reports/demo/demo.json` exists, and nothing
otherwise. The figure draws its own legend, wrapped to a second row when it does not fit, and puts the named moments'
labels at the foot of the plot, each on its own row where they would overlap. Each strip under the plot labels its own
scale in the left margin, +d at its top edge, 0 and −d at its bottom edge, each on a faint line, so the edge's label
is never read as the threshold line just inside it, which carries its own label at the right.
