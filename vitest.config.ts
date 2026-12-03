// The repository's own TypeScript suites (tape/, test/ts/, twin/, gen/). Submodules under lib/ carry third-party
// JavaScript test suites (Truffle, Hardhat) that are not ours and do not run under vitest.
import { configDefaults, defineConfig } from "vitest/config";

export default defineConfig({
  test: {
    exclude: [...configDefaults.exclude, "lib/**", "research/**", "out/**", "cache/**", "reports/**", "app/**"],
  },
});
