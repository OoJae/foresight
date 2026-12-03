<!-- The plain sentence shown beside the gate's tier and reason on the live page (spec v1.2 D36). Sections are named
<tier>-<reason> in lower case; tier-<tier> is the fallback for a pair without its own sentence. -->

<!-- @section closed-no_evidence -->
**Closed: not enough evidence yet.** The gate needs a full window of scored outcomes and a market that moves at all.
NO_EVIDENCE is the expected state on calm markets. A closed gate never pokes the team's scheduler.

<!-- @section closed-miscalibrated -->
**Closed: miscalibrated.** The recent coverage of the published forecast left its band, so the forecast may not act.
A closed gate never pokes the team's scheduler; the vault runs as the team designed it.

<!-- @section closed-integrity -->
**Closed after a data-integrity strike:** too many dropped labels, a mirror that drifted from the market, or a late
clock tick. The gate stays closed for a fixed hold after a strike, and a closed gate never pokes.

<!-- @section tier-closed -->
**Closed.** A closed gate never pokes the team's scheduler; the vault runs as the team designed it.

<!-- @section calibrated-ok -->
**Open (CALIBRATED).** The recent coverage of the published forecast sits in its band, so a material change may be
published and, once stored, may poke the team's scheduler if the gate is still open then and the scheduler is idle
and past its minimum gap. This is a revocable license to act, not evidence of skill: every forecaster with a conformal
correction passes it.

<!-- @section calibrated-evidence_lost -->
**Open (CALIBRATED), after leaving the second tier.** The e-process against the tuned rule fell below its closing
threshold; coverage still sits in its band. This is a revocable license to act, not evidence of skill.

<!-- @section tier-calibrated -->
**Open (CALIBRATED).** A revocable license to act, not evidence of skill.

<!-- @section earned-evidence -->
**Second tier (EARNED).** Coverage holds, and an anytime-valid e-process of the published forecast against the tuned
rule has crossed its threshold. Measured against the tuned rule, it means only "conditionally better at some
times"; it is not evidence of skill.

<!-- @section tier-earned -->
**Second tier (EARNED).** Measured against the tuned rule, it means only "conditionally better at some times"; it is
not evidence of skill.

<!-- @section unknown -->
The contract reported a tier or reason this page does not know. The raw codes are shown beside it.
