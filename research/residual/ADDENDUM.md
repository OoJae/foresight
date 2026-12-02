# S0.1b addendum: information-only extensions (written after the july-train choice, before any other tape was run)

**Date:** 2026-12-02. The choice in `train_choice.json` is final, and the verdict rule in `VARIANTS.md` applies to
it alone. The items below were added after looking at the july-train grid only. They are reported as
**information only**: none of them can change the verdict or the champion.

1. **R1/R2 below the grid's lower edge.** The july-train optimum for R1 and R2 sits at the smallest pre-declared eta
   (0.0003125). A train-only check showed R1's in-sample ratio to CP\* at 0.995 (eta 1e-5) and 0.991 (eta 5e-5),
   against 1.047 at 0.0003125. The extension runs R1 and R2 at eta in {1e-5, 2.5e-5, 5e-5, 1e-4}, with the features
   and ACI setting of each family champion. The best on july-train is reported out of sample, labelled post hoc.
2. **A floor at persistence.** The label is y_T = max uHist over T+1..T+H, and uHist at T+1 includes u at T's
   close, so y_T >= u_T always. Any forecast below u_T is therefore beaten by u_T itself. The floor q <- max(q, u_T)
   costs one comparison on-chain. It is applied to CP\* and to the overall champion alike, and both floored
   versions are reported next to each other.
