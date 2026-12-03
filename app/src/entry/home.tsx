import { StrictMode } from "react";
import { createRoot } from "react-dom/client";

import data from "../generated/site-data.json";
import type { SiteData } from "../lib/site-data.ts";
import { HomePage } from "../pages/Home.tsx";
import "../styles.css";

createRoot(document.getElementById("root")!).render(
  <StrictMode>
    <HomePage data={data as unknown as SiteData} />
  </StrictMode>,
);
