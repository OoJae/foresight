<!-- The plain sentences shown beside the gate's tier and reason on the live page (spec v1.2 D36). Two kinds of section:
- the gate's state, the same for every instance: <tier>-<reason> in lower case, with tier-<tier> the fallback for a
  pair without its own sentence, and unknown last;
- what that state means for the instance (J6-6), never shared, since FR-MAIN steers no vault and pokes nothing:
  <instance>-<tier>-<reason>, then <instance>-tier-<tier>, then <instance>, where the instance is main (FR-MAIN) or
  mini (the Mini's FR-LAB). {{ttlMinutes}} is filled from deploy/mini.json's `.fr.maxTtl`. -->

<!-- @section closed-no_evidence -->
**Closed: not enough evidence yet.** The gate needs a full window of scored outcomes and a market that moves at all.
NO_EVIDENCE is the expected state on calm markets.

<!-- @section closed-miscalibrated -->
**Closed: miscalibrated.** The recent coverage of the published forecast left its band, so the forecast may not act.

<!-- @section closed-integrity -->
**Closed after a data-integrity strike:** too many dropped labels, a mirror that drifted from the market, or a late
clock tick. The gate stays closed for a fixed hold after a strike.

<!-- @section tier-closed -->
**Closed.** The forecast may not act.

<!-- @section calibrated-ok -->
**Open (CALIBRATED).** The recent coverage of the published forecast sits in its band. This is a revocable license to
act, not evidence of skill: every forecaster with a conformal correction passes it.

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

<!-- @section main -->
FR-MAIN steers no vault and pokes nothing in any tier; its tier is a public record.

<!-- @section mini-tier-closed -->
A closed gate never pokes; once the last forecast's wind-down expires (at most {{ttlMinutes}} minutes, TRIM only until
then), the vault runs as the team designed it.

<!-- @section mini-tier-calibrated -->
While the gate is open, a material change of the forecast is published and, once stored, may poke the team's
scheduler if the gate is still open then and the scheduler is idle and past its minimum gap. A run may then hold back
liquidity (TRIM); after every run the vault is at least as liquid as the team's bot would have left it from the same
state.

<!-- @section mini-tier-earned -->
As when CALIBRATED, a material change may poke the team's scheduler; in this tier a run may also add capped
deallocations (PREPOSITION).
