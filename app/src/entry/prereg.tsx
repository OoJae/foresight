import { StrictMode } from "react";
import { createRoot } from "react-dom/client";

import data from "../generated/site-data.json";
import type { SiteData } from "../lib/site-data.ts";
import { PreregPage } from "../pages/Prereg.tsx";
import "@fontsource-variable/bodoni-moda/opsz.css";
import "@fontsource-variable/bodoni-moda/opsz-italic.css";
import "@fontsource-variable/geist";
import "@fontsource-variable/geist-mono";
import "../styles.css";
import "../styles/brand.css";

createRoot(document.getElementById("root")!).render(
  <StrictMode>
    <PreregPage data={data as unknown as SiteData} />
  </StrictMode>,
);
