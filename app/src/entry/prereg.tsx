import { StrictMode } from "react";
import { createRoot } from "react-dom/client";

import data from "../generated/site-data.json";
import type { SiteData } from "../lib/site-data.ts";
import { PreregPage } from "../pages/Prereg.tsx";
import "../styles.css";

createRoot(document.getElementById("root")!).render(
  <StrictMode>
    <PreregPage data={data as unknown as SiteData} />
  </StrictMode>,
);
