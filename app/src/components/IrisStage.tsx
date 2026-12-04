// The fixed stage behind the page: the Gate. On the server, in tests, with prefers-reduced-motion or without WebGL it is
// the static poster (the iris at the calibrated tier). In a browser it loads the 3D scene after first paint and opens
// the iris to each section's `data-iris` value (a tier name or a number) as that section crosses the viewport's
// middle. The page never opens it fully.

import { useEffect, useRef } from "react";

import { irisSvg, TIER_OPENNESS } from "../lib/iris.ts";
import { reducedMotion } from "../lib/motion.ts";
import type { HeroSeries } from "../lib/site-data.ts";

const POSTER = irisSvg(TIER_OPENNESS.calibrated, { size: 640, glow: true });

function opennessOf(v: string | undefined): number | null {
  if (!v) return null;
  if (v in TIER_OPENNESS) return TIER_OPENNESS[v as keyof typeof TIER_OPENNESS];
  const n = Number(v);
  return Number.isFinite(n) ? n : null;
}

function webglOk(): boolean {
  try {
    const c = document.createElement("canvas");
    return !!(c.getContext("webgl2") || c.getContext("webgl"));
  } catch {
    return false;
  }
}

export function IrisStage({ hero }: { hero: HeroSeries | null }) {
  const host = useRef<HTMLDivElement>(null);
  useEffect(() => {
    const el = host.current;
    if (!el) return;
    // past the hero the stage steps back (CSS dims it on phones, where it sits behind the text)
    const top = document.getElementById("top");
    const past = top
      ? new IntersectionObserver(([e]) => {
          el.dataset.past = e.isIntersecting ? "0" : "1";
        })
      : null;
    if (top && past) past.observe(top);
    if (reducedMotion() || !webglOk()) return () => past?.disconnect();
    let dead = false;
    let cleanup = () => {};
    const start = () =>
      import("../lib/irisScene.ts").then(({ mountIris }) => {
        if (dead) return;
        const scene = mountIris(el, hero);
        el.dataset.ready = "1";
        const sections = Array.from(document.querySelectorAll<HTMLElement>("[data-iris]"));
        const io = new IntersectionObserver(
          (entries) => {
            for (const e of entries) {
              if (!e.isIntersecting) continue;
              const o = opennessOf((e.target as HTMLElement).dataset.iris);
              if (o !== null) scene.setTarget(o);
            }
          },
          { rootMargin: "-45% 0px -45% 0px" },
        );
        sections.forEach((s) => io.observe(s));
        cleanup = () => {
          io.disconnect();
          scene.destroy();
        };
      });
    const idle = (window as Window & { requestIdleCallback?: (cb: () => void) => number }).requestIdleCallback;
    if (idle) idle(() => void start());
    else setTimeout(() => void start(), 200);
    return () => {
      dead = true;
      past?.disconnect();
      cleanup();
    };
  }, [hero]);
  return (
    <div className="iris-stage" ref={host} aria-hidden="true">
      <div className="iris-poster" dangerouslySetInnerHTML={{ __html: POSTER }} />
    </div>
  );
}
