// The Gate in 3D (client only, loaded after first paint). Five metal blades, one per learner, around a pupil that
// shows the real KelpDAO window: utilization (bone, dashed) rising into the published q90 forecast fan (sodium).
// The opening follows the page: `setTarget(openness)` is eased toward with an expressive out curve; the pointer
// tilts the instrument a little. Only the canvas is animated; the render loop sleeps when the tab is hidden.

import * as THREE from "three";
import { RoomEnvironment } from "three/examples/jsm/environments/RoomEnvironment.js";

import { bladePolygon, blades, TIER_OPENNESS } from "./iris.ts";
import type { HeroSeries } from "./site-data.ts";

const NIGHT = "#0A0C10";
const BONE = "#EDE8DE";
const SODIUM = "#F2A93B";

export interface IrisScene {
  setTarget(openness: number): void;
  destroy(): void;
}

/** The pupil's picture: the forecast fan over the replayed window, drawn once into a canvas texture. */
function pupilTexture(hero: HeroSeries | null): THREE.CanvasTexture {
  const S = 1024;
  const cv = document.createElement("canvas");
  cv.width = cv.height = S;
  const g = cv.getContext("2d")!;
  const bg = g.createRadialGradient(S / 2, S / 2, 0, S / 2, S / 2, S / 2);
  bg.addColorStop(0, "#1a1408");
  bg.addColorStop(1, NIGHT);
  g.fillStyle = bg;
  g.fillRect(0, 0, S, S);
  if (hero && hero.t.length > 1) {
    const n = hero.t.length;
    const lo = Math.min(...hero.uPeak, ...hero.q90) - 0.01;
    const hi = Math.max(...hero.uPeak, ...hero.q90, 1) + 0.005;
    const x = (i: number) => S * 0.3 + (S * 0.4 * i) / (n - 1);
    const y = (v: number) => S * 0.64 - ((v - lo) / (hi - lo)) * S * 0.28;
    // the fan: between utilization and the published q90
    g.beginPath();
    for (let i = 0; i < n; i++) g.lineTo(x(i), y(hero.q90[i]));
    for (let i = n - 1; i >= 0; i--) g.lineTo(x(i), y(Math.min(hero.uPeak[i], hero.q90[i])));
    g.closePath();
    g.fillStyle = "rgba(242,169,59,0.28)";
    g.fill();
    g.lineWidth = 5;
    g.strokeStyle = SODIUM;
    g.beginPath();
    for (let i = 0; i < n; i++) g.lineTo(x(i), y(hero.q90[i]));
    g.stroke();
    g.setLineDash([10, 8]);
    g.lineWidth = 3;
    g.strokeStyle = BONE;
    g.beginPath();
    for (let i = 0; i < n; i++) g.lineTo(x(i), y(hero.uPeak[i]));
    g.stroke();
    g.setLineDash([]);
    // 99%: the line the crunch crossed
    g.strokeStyle = "rgba(237,232,222,0.35)";
    g.lineWidth = 2;
    g.beginPath();
    g.moveTo(S * 0.28, y(0.99));
    g.lineTo(S * 0.72, y(0.99));
    g.stroke();
  }
  const tex = new THREE.CanvasTexture(cv);
  tex.colorSpace = THREE.SRGBColorSpace;
  return tex;
}

const expoOut = (t: number) => (t >= 1 ? 1 : 1 - Math.pow(2, -10 * t));

export function mountIris(host: HTMLElement, hero: HeroSeries | null): IrisScene {
  const renderer = new THREE.WebGLRenderer({ antialias: true, alpha: true, powerPreference: "high-performance" });
  renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 1.5));
  renderer.outputColorSpace = THREE.SRGBColorSpace;
  renderer.toneMapping = THREE.ACESFilmicToneMapping;
  renderer.toneMappingExposure = 0.92;
  host.appendChild(renderer.domElement);

  const scene = new THREE.Scene();
  const pmrem = new THREE.PMREMGenerator(renderer);
  scene.environment = pmrem.fromScene(new RoomEnvironment(), 0.04).texture;

  const camera = new THREE.PerspectiveCamera(32, 1, 0.1, 50);
  camera.position.set(0, 0, 6.2);

  const rig = new THREE.Group();
  scene.add(rig);

  // the pupil's picture, just behind the blades
  const pupil = new THREE.Mesh(new THREE.CircleGeometry(1.0, 96), new THREE.MeshBasicMaterial({ map: pupilTexture(hero), toneMapped: false }));
  pupil.position.z = -0.12;
  rig.add(pupil);

  // the housing: a brass-sodium ring and a bezel of 60 ticks (an instrument, not an ornament)
  const ringMat = new THREE.MeshPhysicalMaterial({ color: SODIUM, metalness: 1, roughness: 0.28, clearcoat: 0.4 });
  const ring = new THREE.Mesh(new THREE.TorusGeometry(1.03, 0.045, 32, 160), ringMat);
  rig.add(ring);
  const bezel = new THREE.Mesh(
    new THREE.RingGeometry(1.08, 1.42, 128, 1),
    new THREE.MeshPhysicalMaterial({ color: "#0d1014", metalness: 0.5, roughness: 0.7, side: THREE.DoubleSide }),
  );
  bezel.position.z = -0.02;
  rig.add(bezel);
  const tick = new THREE.BoxGeometry(0.008, 0.06, 0.01);
  const tickMat = new THREE.MeshBasicMaterial({ color: BONE, transparent: true, opacity: 0.32 });
  const ticks = new THREE.InstancedMesh(tick, tickMat, 60);
  const m = new THREE.Matrix4();
  for (let i = 0; i < 60; i++) {
    const a = (i / 60) * Math.PI * 2;
    const r = i % 5 === 0 ? 1.33 : 1.35;
    m.makeRotationZ(a - Math.PI / 2);
    m.setPosition(Math.cos(a) * r, Math.sin(a) * r, 0.01);
    if (i % 5 === 0) m.scale(new THREE.Vector3(1.6, 2, 1));
    ticks.setMatrixAt(i, m);
  }
  rig.add(ticks);

  // the five blades, rebuilt only when the opening moves
  const bladeMat = new THREE.MeshPhysicalMaterial({ color: "#b8b0a2", metalness: 0.85, roughness: 0.4, clearcoat: 0.5, clearcoatRoughness: 0.3 });
  const bladeMeshes = Array.from({ length: 5 }, (_, k) => {
    const mesh = new THREE.Mesh(new THREE.BufferGeometry(), bladeMat);
    mesh.position.z = k * 0.012;
    mesh.rotation.x = (k % 2 ? 1 : -1) * 0.025;
    rig.add(mesh);
    return mesh;
  });
  let builtFor = -1;
  const build = (o: number) => {
    if (Math.abs(o - builtFor) < 0.0015) return;
    builtFor = o;
    for (const b of blades(o, 1.02, 24)) {
      const shape = new THREE.Shape(bladePolygon(b).map((p) => new THREE.Vector2(p.x, p.y)));
      const geo = new THREE.ExtrudeGeometry(shape, { depth: 0.03, bevelEnabled: true, bevelThickness: 0.006, bevelSize: 0.006, bevelSegments: 2 });
      bladeMeshes[b.index].geometry.dispose();
      bladeMeshes[b.index].geometry = geo;
    }
  };

  const key = new THREE.DirectionalLight("#fff2dc", 1.3);
  key.position.set(-3, 4, 5);
  scene.add(key);
  const rim = new THREE.PointLight(SODIUM, 18, 6, 2);
  rim.position.set(0, 0, -0.6);
  scene.add(rim);

  // state
  let target: number = TIER_OPENNESS.calibrated;
  let from: number = TIER_OPENNESS.closed;
  let to: number = target;
  let t0 = performance.now();
  const DUR = 1200;
  let pointerX = 0;
  let pointerY = 0;
  const onPointer = (e: PointerEvent) => {
    pointerX = (e.clientX / window.innerWidth) * 2 - 1;
    pointerY = (e.clientY / window.innerHeight) * 2 - 1;
  };
  window.addEventListener("pointermove", onPointer, { passive: true });

  const resize = () => {
    const w = host.clientWidth || window.innerWidth;
    const h = host.clientHeight || window.innerHeight;
    renderer.setSize(w, h, false);
    camera.aspect = w / h;
    // wide: the instrument sits in the right half, beside the text; tall (phones): the upper half, above it
    const wide = w / h > 1.1;
    camera.position.z = wide ? 6.2 : 8.4;
    rig.position.set(wide ? Math.min(1.45, 0.62 * (w / h)) : 0, wide ? 0 : 1.15, 0);
    rig.scale.setScalar(wide ? 0.8 : 0.9);
    camera.updateProjectionMatrix();
  };
  resize();
  window.addEventListener("resize", resize);

  let current: number = from;
  let raf = 0;
  const frame = (now: number) => {
    raf = requestAnimationFrame(frame);
    if (document.hidden) return;
    const k = expoOut(Math.min((now - t0) / DUR, 1));
    current = from + (to - from) * k;
    const breathe = Math.sin(now / 1800) * 0.008;
    build(current + breathe);
    rig.rotation.y += (pointerX * 0.18 - rig.rotation.y) * 0.05;
    rig.rotation.x += (pointerY * 0.12 - rig.rotation.x) * 0.05;
    rig.rotation.z = -current * 0.6;
    rim.intensity = 8 + current * 30;
    renderer.render(scene, camera);
  };
  raf = requestAnimationFrame(frame);

  return {
    setTarget(o: number) {
      if (Math.abs(o - target) < 1e-4) return;
      target = o;
      from = current;
      to = o;
      t0 = performance.now();
    },
    destroy() {
      cancelAnimationFrame(raf);
      window.removeEventListener("pointermove", onPointer);
      window.removeEventListener("resize", resize);
      renderer.dispose();
      pmrem.dispose();
      renderer.domElement.remove();
    },
  };
}
