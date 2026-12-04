// Client motion, started once per page: smooth scroll (Lenis, lerp 0.1, never trapping the user), the hero's line
// reveal, and reveal-once for [data-reveal] blocks near the viewport. With prefers-reduced-motion everything is
// shown at once and nothing scrolls smoothly.

import Lenis from "lenis";

export function reducedMotion(): boolean {
  return typeof window !== "undefined" && window.matchMedia?.("(prefers-reduced-motion: reduce)").matches === true;
}

export function startMotion(): () => void {
  const root = document.documentElement;
  if (reducedMotion()) {
    root.classList.add("no-motion");
    return () => root.classList.remove("no-motion");
  }
  const lenis = new Lenis({ lerp: 0.1, anchors: true });
  let raf = 0;
  const loop = (t: number) => {
    lenis.raf(t);
    raf = requestAnimationFrame(loop);
  };
  raf = requestAnimationFrame(loop);

  const io = new IntersectionObserver(
    (entries) => {
      for (const e of entries) {
        if (e.isIntersecting) {
          e.target.classList.add("is-in");
          io.unobserve(e.target);
        }
      }
    },
    { rootMargin: "0px 0px -15% 0px" },
  );
  document.querySelectorAll("[data-reveal]").forEach((el) => io.observe(el));
  requestAnimationFrame(() => root.classList.add("is-loaded"));

  return () => {
    cancelAnimationFrame(raf);
    lenis.destroy();
    io.disconnect();
  };
}
