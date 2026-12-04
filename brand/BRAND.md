# Foresight brand

One idea: **the Gate**. Foresight earns a gate (CLOSED → CALIBRATED → EARNED) by staying calibrated, so the mark is
an iris aperture with five blades, one per learner (CP1, CP2, CP3, ESN, LIN). How far it opens is the tier. On the
site it never opens fully, because the result it stands for is not a win.

Everything here is generated from one geometry, `app/src/lib/iris.ts`. Rebuild the kit from the repo root with
`node brand/build.ts`. It writes `brand/` and copies to `app/public/brand/`.

## The mark

| File | Use |
|---|---|
| `foresight-mark.svg` | the default mark (calibrated) |
| `foresight-mark-closed.svg`, `-calibrated.svg`, `-earned.svg` | the three gate states, for diagrams and status |
| `foresight-mark-mono.svg` | one colour on dark, for print or engraving |
| `favicon.svg`, `favicon-32.png`, `apple-touch-icon.png` | browser and home-screen icons |
| `foresight-lockup.png` | mark and wordmark side by side |
| `foresight-states.png` | the three states with their names |
| `og-image.png` | the social card, 1200 × 630 |

Openness per state (a fraction of the aperture radius): closed 0.03, calibrated 0.46, earned 0.80. The pupil is a
regular pentagon. Each blade is bounded by one pupil edge, that edge's extension to the rim, and the rim arc. The five
blades tile the aperture exactly, so no gaps or overlaps need hiding.

## Colour

Near-monochrome night with one accent. Light only ever comes through the iris.

| Token | Hex | Role |
|---|---|---|
| `--night` | `#0A0C10` | the background |
| `--bone` | `#EDE8DE` | text and blades: warm paper white |
| `--ash` | `#8C919A` | secondary text (about 6.4:1 on night) |
| `--hairline` | `#1E2229` | rules, panel borders |
| `--sodium` | `#F2A93B` | the one accent: the q90 forecast, the iris rim and pupil, focus, the primary button |

A 4% grain covers the page. Sodium is never used for decoration that does not mean "forecast", "gate" or "act here".

## Type

| Role | Face | Use |
|---|---|---|
| Display | Bodoni Moda (variable, optical size) | the hero, act titles, page titles. Italic for the one word that carries the line |
| Body | Geist | prose, tables, panels |
| Utility | Geist Mono | labels, hashes, addresses, tier names, the nav. Uppercase with +0.1em tracking for labels |

Scale: hero `clamp(3rem, 7vw, 9rem)` at line-height 0.92; act and page titles `clamp(2.6rem, 6.5vw, 7rem)`; body about
1.05rem at 1.6. All faces are self-hosted via `@fontsource-variable`.

## Motion

- **Load:** the iris eases open from closed to calibrated (expo-out, 1.2 s) while the headline rises line by line.
- **Scroll:** each section sets the iris's openness (`data-iris`); blocks reveal once as they arrive. Lenis smooth
  scroll, lerp 0.1, never scroll-jacked.
- **Press:** buttons blink like a shutter (a sodium flash, 0.25 s).
- **Navigate:** pages change through an iris wipe (cross-document View Transitions). Browsers without it change pages
  instantly.
- **Reduced motion:** a static poster of the iris, no smooth scroll, nothing moves.

## Do

- Put hard data (hashes, tiers, numbers) in Geist Mono under Bodoni headlines: the contrast is the identity.
- Show the gate's real state. On a page about a closed instance, show the iris closed.
- Keep misses first and labelled, in the same type as the wins.

## Don't

- Don't open the iris fully as decoration: EARNED is a state the contract has to reach.
- Don't add a second accent colour, gradients on text, or neon glows.
- Don't set body text in Bodoni, or headlines in Geist.
- Don't redraw the mark by hand. Change `iris.ts` and rebuild.
