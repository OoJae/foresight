# Foresight. Run from the repository root (its directory name may contain spaces: every path below is relative).
#
#   make demo-loop        one whole Foresight loop on the synthetic fixture with a relaxed gate (a harness check, not
#                         the Mini's configuration): its event hash chain and one explainVault diff. No key, no RPC.
#   make warmstart        july-train replayed in Foundry through FR-LAB, FR-BASE and FR-E (spec-v1.2 5.2, D10); writes
#                         reports/warmstart/{fr-lab,fr-base,fr-e}.initstate.json, hashes.json, summary.json, tape.json
#   make warmstart-check  runs it again into reports/tmp/warmstart-rerun/ and compares every file byte for byte
#   make reproduce        v1.2 runs 1 and 2 from the warm start (after F1 on KelpDAO; else the synthetic fixture)
#   make mini-state       after F1: KelpDAO ticks 0-249 from the warm start, FR-LAB's state at the end of tick 249
#   make mini, make demo  after F1: KelpDAO ticks 250-370 from that state (--ticks 249-370), the Mini's rehearsal
#                         (reports/mini/) and the zero-wallet demo (reports/demo/demo.json)
#   make mini-state-fixture, mini-fixture, demo-fixture   the same three on the synthetic fixture, under reports/tmp/
#   make twin-check       the TypeScript twin of the warm start against reports/warmstart (build plan P3)
#   make test             every Solidity suite (default profile), then the TypeScript suites
#   make phase1           build + every test suite (Solidity, TypeScript, research) + sizes, logs in reports/tmp/
#
# Nothing here deploys, signs or sends a transaction. Deployment is in docs/operations.md.

SHELL := /bin/bash
.SHELLFLAGS := -eu -o pipefail -c

RAW_KELPDAO      ?= tape/raw/kelpdao
REPRODUCE_DIR    ?= reports/tmp/reproduce-kelpdao
# full = the whole 24 h tape (KelpDAO, 2026-04-18/19); crunch = 3 h either side of the first lock;
# onset = the DEMO slice, 60 min before the first lock to 15 min after (19:00-20:15 UTC on KelpDAO).
REPRODUCE_WINDOW ?= full
# The full day needs far more than the default 2^32 test gas (the reactive-test-lib engine stores every log it routes).
REPRODUCE_GAS    ?= 1000000000000
# Which v1.2 run (build plan P4): 1 = slots {A, C2, B, D}, 2 = slot 1 is arm E, both = the two (default).
REPRODUCE_RUN    ?= both
REPRODUCE_MATCH  := $(if $(filter 1,$(REPRODUCE_RUN)),--match-contract '^ReproduceTest$$',$(if $(filter 2,$(REPRODUCE_RUN)),--match-contract '^ReproduceRun2Test$$',))
# PREREG F1 (build plan section 3 step 4) records the frozen PREREG's sha256 here. Every KelpDAO replay needs it first.
PREREG_SHA       ?= reports/prereg/v1.2.sha256
PYTHON           ?= research/.venv/bin/python

# The Mini windows (spec-v1.2 5.5; orchestrator decision 2026-12-03). mini-state plays KelpDAO ticks 0-249 and exports
# FR-LAB's state at the end of tick 249; mini and demo play ticks 250-370 from it: prepare_tape --ticks 249-370, whose
# row 249 is the opening snapshot, with --continues on mini-state's tape summary (the adjacency check: the window must
# open on mini-state's last row).
MINI_STATE_TICKS ?= 0-249
MINI_TICKS       ?= 249-370
MINI_STATE_TAPE  ?= reports/tmp/mini-state-kelpdao
MINI_TAPE        ?= reports/tmp/mini-kelpdao
MINI_STATE_OUT   ?= reports/mini-state/
MINI_OUT         ?= reports/mini/
DEMO_OUT         ?= reports/demo/demo.json
# 250 ticks of three-hop ticks on the lab stack: above the default 2^32 test gas (see REPRODUCE_GAS).
MINI_GAS         ?= 1000000000000
MINI_PATH        := test/integration/MiniRehearsal.t.sol
# The same pipeline on the synthetic fixture (tape/fixtures/synthetic, ticks 0-90): mini-state plays ticks 0-45, the
# window ticks 46-90 from that state (--ticks 45-90 --continues), every output under $(FIXTURE_OUT).
FIXTURE_RAW         ?= tape/fixtures/synthetic
FIXTURE_STATE_TICKS ?= 0-45
FIXTURE_TICKS       ?= 45-90
FIXTURE_OUT         ?= reports/tmp/fixture-window/

# make warmstart (build plan P4): the raw july-train tape, where its prepared copy goes, and where the outputs go.
WARMSTART_RAW    ?= tape/raw/july-train
WARMSTART_TAPE   ?= reports/tmp/warmstart-july-train
WARMSTART_OUT    ?= reports/warmstart/
# Five days of three-hop ticks on three instances: far above the default 2^32 test gas (see REPRODUCE_GAS).
WARMSTART_GAS    ?= 100000000000000
WARMSTART_FILES  := fr-lab.initstate.json fr-base.initstate.json fr-e.initstate.json hashes.json summary.json tape.json

.PHONY: help build test test-sol test-e2e test-ts test-research warmstart warmstart-check twin-check reproduce \
        reproduce-fixture mini-state mini demo mini-state-fixture mini-fixture demo-fixture demo-loop sizes gas \
        verify-team-bytecode phase1 clean-reports

help:
	@sed -n '2,17p' Makefile

build:
	forge build

test: test-sol test-ts

test-sol: build
	forge test

# The e2e suites on reactive-test-lib (omni branch). Build first: --match-path compiles sparsely.
test-e2e: build
	forge test --match-path 'test/e2e/*'

test-ts:
	npx vitest run

test-research:
	@if [ -x "$(PYTHON)" ]; then cd research && .venv/bin/python -m unittest discover -s tests; \
	else echo "research venv missing: cd research && uv venv .venv --python 3.12 && uv pip install --python .venv/bin/python -r requirements.txt"; exit 1; fi

# The warm start (spec-v1.2 5.2, D10). july-train is checked against its manifest's sha256 and prepared (no depositor
# schedule) into $(WARMSTART_TAPE), then replayed in one Foundry test from the persistence init under kind 1;
# FR-LAB freezes its twin at the end and each instance's exportState() is written, then installed in the lab order
# setKind(3, true) -> initState -> lockConfig, whose ConfigLocked hashes go into hashes.json
# (test/integration/WarmStart.t.sol, WarmStartJulyTrain). A second test installs the written files on a fresh lab
# stack and checks every StateInitialized and ConfigLocked hash against hashes.json (WarmStartConfigLocked).
# Allowed before F1 (build plan P4): july-train is the tuning set, not the KelpDAO tape. With WARMSTART_GATE_OUT=<a path
# under reports/> in the environment the first test also writes its closed-gate trace (every downgrade to CLOSED, its
# windDown publish, ack and poke outcome); script/reproduce/closed_gate_pokes.ts compares two traces into
# reports/warmstart/closed-gate-pokes.json, which is not in WARMSTART_FILES (its old-code side is not rerun here).
warmstart: build
	npx tsx script/reproduce/prepare_tape.ts "$(WARMSTART_RAW)" --out "$(WARMSTART_TAPE)" --no-schedule \
		--summary "$(WARMSTART_OUT)tape.json" > /dev/null
	@echo "tape: $(WARMSTART_RAW) -> $(WARMSTART_TAPE)"
	WARMSTART_TAPE="$(WARMSTART_TAPE)" WARMSTART_OUT="$(WARMSTART_OUT)" forge test \
		--match-path test/integration/WarmStart.t.sol --match-contract '^WarmStartJulyTrain$$' \
		--gas-limit $(WARMSTART_GAS) -vv
	WARMSTART_DIR="$(WARMSTART_OUT)" forge test --match-path test/integration/WarmStart.t.sol \
		--match-contract '^WarmStartConfigLocked$$' -vv
	@echo "results: $(addprefix $(WARMSTART_OUT),$(WARMSTART_FILES))"

# Determinism (build plan P4 acceptance): a second run into reports/tmp/warmstart-rerun/ writes the same bytes.
warmstart-check:
	$(MAKE) warmstart WARMSTART_OUT=reports/tmp/warmstart-rerun/
	@for f in $(WARMSTART_FILES); do cmp "$(WARMSTART_OUT)$$f" "reports/tmp/warmstart-rerun/$$f"; done
	@echo "warmstart-check: the rerun wrote identical files ($(WARMSTART_FILES))"

# The TypeScript twin of the warm start (build plan P3, spec-v1.2 10): july-train prepared as make warmstart prepares it,
# then every hash and summary.json field of reports/warmstart checked (twin/warmStart.ts --check).
twin-check:
	npx tsx script/reproduce/prepare_tape.ts tape/raw/july-train --out reports/tmp/p3-july-train --no-schedule > /dev/null
	npx tsx twin/warmStart.ts --check

# The Mini windows (spec-v1.2 5.5, D34, D35; build plan P4): test/integration/MiniRehearsal.t.sol (MiniStateTest,
# MiniRehearsalTest) and Demo.t.sol (DemoTest).
#   mini-state  the warm start under kind 3 (setKind(3, true) -> initState -> lockConfig), KelpDAO ticks 0-249, FR-LAB's
#               exportState() at the end of tick 249: $(MINI_STATE_OUT){initstate.json, summary.json}, and the window's
#               tape summary $(MINI_STATE_OUT)tape.json.
#   mini        that state under kind DEMO, ticks 250-370 (--ticks 249-370: row 249 is the opening snapshot;
#               --continues refuses a window that does not open on mini-state's last row), arms A and B, the RRs on
#               watchMarkets: [] (D34): $(MINI_OUT){mini.json, scan.json (J6), fr-lab-trace.jsonl}.
#   demo        the same window from the committed state: the event hash chain, every explainVault diff and the hero
#               series to stdout and $(DEMO_OUT). No key, no RPC, no tokens.
# mini and demo write the window's summary to $(MINI_OUT)tape.json (deploy/mini.json tapeIdFrom; every Mini.s.sol
# preflight reads it). After F1 only (PREREG; build plan P4, section 0): each refuses while $(PREREG_SHA) is absent,
# before anything is prepared, and the tests refuse the KelpDAO tape without it too. The *-fixture targets run the same
# pipeline on the synthetic fixture now.
mini-state: build
	@test -f "$(PREREG_SHA)" || { echo "make mini-state: KelpDAO runs only after F1 ($(PREREG_SHA) absent; build plan P4). make mini-state-fixture runs the synthetic fixture."; exit 1; }
	npx tsx script/reproduce/prepare_tape.ts "$(RAW_KELPDAO)" --out "$(MINI_STATE_TAPE)" --ticks $(MINI_STATE_TICKS) \
		--summary "$(MINI_STATE_OUT)tape.json" > /dev/null
	@echo "tape: $(RAW_KELPDAO) (ticks $(MINI_STATE_TICKS)) -> $(MINI_STATE_TAPE)"
	MINI_TAPE="$(MINI_STATE_TAPE)" MINI_OUT="$(MINI_STATE_OUT)" forge test --match-path $(MINI_PATH) \
		--match-contract '^MiniStateTest$$' --gas-limit $(MINI_GAS) -vv

mini: build
	@test -f "$(PREREG_SHA)" || { echo "make mini: KelpDAO runs only after F1 ($(PREREG_SHA) absent; build plan P4). make mini-fixture runs the synthetic fixture."; exit 1; }
	npx tsx script/reproduce/prepare_tape.ts "$(RAW_KELPDAO)" --out "$(MINI_TAPE)" --ticks $(MINI_TICKS) \
		--continues "$(MINI_STATE_OUT)tape.json" --summary "$(MINI_OUT)tape.json" > /dev/null
	@echo "tape: $(RAW_KELPDAO) (ticks $(MINI_TICKS), continues $(MINI_STATE_OUT)tape.json) -> $(MINI_TAPE)"
	MINI_TAPE="$(MINI_TAPE)" MINI_STATE="$(MINI_STATE_OUT)initstate.json" MINI_OUT="$(MINI_OUT)" forge test \
		--match-path $(MINI_PATH) --match-contract '^MiniRehearsalTest$$' --gas-limit $(MINI_GAS) -vv

demo: build
	@test -f "$(PREREG_SHA)" || { echo "make demo: KelpDAO runs only after F1 ($(PREREG_SHA) absent; build plan P4). make demo-fixture runs the synthetic fixture."; exit 1; }
	npx tsx script/reproduce/prepare_tape.ts "$(RAW_KELPDAO)" --out "$(MINI_TAPE)" --ticks $(MINI_TICKS) \
		--continues "$(MINI_STATE_OUT)tape.json" --summary "$(MINI_OUT)tape.json" > /dev/null
	@echo "tape: $(RAW_KELPDAO) (ticks $(MINI_TICKS), continues $(MINI_STATE_OUT)tape.json) -> $(MINI_TAPE)"
	MINI_TAPE="$(MINI_TAPE)" MINI_STATE="$(MINI_STATE_OUT)initstate.json" DEMO_OUT="$(DEMO_OUT)" forge test \
		--match-path test/integration/Demo.t.sol --match-contract '^DemoTest$$' --gas-limit $(MINI_GAS) -vv

# The Mini's on-chain run (O4, 2026-12-03; DEMO, no claims; REPLAY of mainnet KelpDAO ticks 250-370, not live) replayed
# in Foundry on the chain's own clock (phase J, P4). The window's tape is prepared as `make mini` prepares it (its
# summary goes to $(MINI_REPLAY_OUT)tape.json, not reports/mini/); script/reproduce/mini_onchain_clock.ts reads,
# read-only, every reaction of FR-LAB, RR-A and RR-B after FR-LAB's lock (Lasna blocks 9,870,745 to $(MINI_REPLAY_TO))
# with its LogRecord, block and timestamp, the RRs' state at the lock and FR-LAB's on-chain trace:
# $(MINI_REPLAY_OUT){clock.json, clock.hex, onchain-trace.jsonl}. test/integration/MiniOnchainReplay.t.sol (MINI_ONCHAIN=1)
# replays it from the committed mini-state four ways (inputs, clock, clock-origin, clock-origin-order):
# $(MINI_REPLAY_OUT)<replay>/{fr-lab-trace.jsonl, replay.json}; mini_replay_compare.ts compares each trace, and the
# committed rehearsal's, with the chain's (compare.json, rehearsal-compare.json); mini_replay_summary.ts writes
# $(MINI_REPLAY_OUT)summary.json. After F1 only, as make mini.
MINI_REPLAY_OUT ?= reports/mini-replay/
MINI_REPLAY_TO  ?= 9885784
MINI_REPLAYS    := inputs clock clock-origin clock-origin-order

.PHONY: mini-replay
mini-replay: build
	@test -f "$(PREREG_SHA)" || { echo "make mini-replay: KelpDAO runs only after F1 ($(PREREG_SHA) absent; build plan P4)."; exit 1; }
	npx tsx script/reproduce/prepare_tape.ts "$(RAW_KELPDAO)" --out "$(MINI_TAPE)" --ticks $(MINI_TICKS) \
		--continues "$(MINI_STATE_OUT)tape.json" --summary "$(MINI_REPLAY_OUT)tape.json" > /dev/null
	npx tsx script/reproduce/mini_onchain_clock.ts --out "$(MINI_REPLAY_OUT)" --to $(MINI_REPLAY_TO) --tape "$(MINI_TAPE)" > /dev/null
	MINI_ONCHAIN=1 MINI_TAPE="$(MINI_TAPE)" MINI_STATE="$(MINI_STATE_OUT)initstate.json" MINI_REPLAY_OUT="$(MINI_REPLAY_OUT)" \
		forge test --match-path test/integration/MiniOnchainReplay.t.sol --gas-limit $(MINI_GAS) -vv
	for r in $(MINI_REPLAYS); do npx tsx script/reproduce/mini_replay_compare.ts "$(MINI_REPLAY_OUT)onchain-trace.jsonl" \
		"$(MINI_REPLAY_OUT)$$r/fr-lab-trace.jsonl" --json "$(MINI_REPLAY_OUT)$$r/compare.json" > /dev/null; done
	npx tsx script/reproduce/mini_replay_compare.ts "$(MINI_REPLAY_OUT)onchain-trace.jsonl" "$(MINI_OUT)fr-lab-trace.jsonl" \
		--json "$(MINI_REPLAY_OUT)rehearsal-compare.json" > /dev/null
	npx tsx script/reproduce/mini_replay_summary.ts "$(MINI_REPLAY_OUT)"

# The synthetic fixture through the same pipeline (no F1 needed: never the KelpDAO tape). demo-fixture also draws the
# hero chart from its demo.json with the app's own validator and drawing (npm --prefix app run hero-svg; the app's
# dependencies must be installed: npm --prefix app ci).
mini-state-fixture: build
	npx tsx script/reproduce/prepare_tape.ts "$(FIXTURE_RAW)" --out "$(FIXTURE_OUT)mini-state-tape" \
		--ticks $(FIXTURE_STATE_TICKS) --summary "$(FIXTURE_OUT)mini-state/tape.json" > /dev/null
	MINI_TAPE="$(FIXTURE_OUT)mini-state-tape" MINI_OUT="$(FIXTURE_OUT)mini-state/" forge test --match-path $(MINI_PATH) \
		--match-contract '^MiniStateTest$$' --gas-limit $(MINI_GAS) -vv

mini-fixture: mini-state-fixture
	npx tsx script/reproduce/prepare_tape.ts "$(FIXTURE_RAW)" --out "$(FIXTURE_OUT)mini-tape" --ticks $(FIXTURE_TICKS) \
		--continues "$(FIXTURE_OUT)mini-state/tape.json" --summary "$(FIXTURE_OUT)mini/tape.json" > /dev/null
	MINI_TAPE="$(FIXTURE_OUT)mini-tape" MINI_STATE="$(FIXTURE_OUT)mini-state/initstate.json" MINI_OUT="$(FIXTURE_OUT)mini/" \
		forge test --match-path $(MINI_PATH) --match-contract '^MiniRehearsalTest$$' --gas-limit $(MINI_GAS) -vv

demo-fixture: mini-state-fixture
	npx tsx script/reproduce/prepare_tape.ts "$(FIXTURE_RAW)" --out "$(FIXTURE_OUT)mini-tape" --ticks $(FIXTURE_TICKS) \
		--continues "$(FIXTURE_OUT)mini-state/tape.json" --summary "$(FIXTURE_OUT)mini/tape.json" > /dev/null
	MINI_TAPE="$(FIXTURE_OUT)mini-tape" MINI_STATE="$(FIXTURE_OUT)mini-state/initstate.json" \
		DEMO_OUT="$(FIXTURE_OUT)demo/demo.json" forge test --match-path test/integration/Demo.t.sol \
		--match-contract '^DemoTest$$' --gas-limit $(MINI_GAS) -vv
	npm --prefix app run hero-svg -- --demo "$(CURDIR)/$(FIXTURE_OUT)demo/demo.json" \
		--out "$(CURDIR)/$(FIXTURE_OUT)demo/hero.svg"

# One loop before F1 (red-team J6-2; the README's first command): test/integration/Demo.t.sol, DemoOpenGateFixtureTest.
# The whole synthetic fixture (tape/fixtures/synthetic, ticks 1-90; never the KelpDAO tape) from the warm start's FR-LAB
# file under kind DEMO, on the Mini's topology (deploy/mini.json: arms A and B), with the tier gate relaxed (LabStack's
# test-only permissiveLabTiers) so that publishes reach the poke. It prints, under the line "synthetic fixture, relaxed
# gate: a harness check, not the Mini's configuration", one whole loop TierChanged -> setForecast (the system contract's
# callback request) -> ForecastAck -> RRPoked -> RebalanceProcessed, each log by keccak256(abi.encode(emitter, topics,
# data)), the chain hash, and one explainVault diff; it writes reports/tmp/fixture/demo-open-gate/demo.json (each link's
# preimage, for cast keccak). MINI_TAPE is cleared: with it set, the test would skip. The build skips forge's lint pass
# and runs with --quiet, so the compiler's warnings (about 330 lines on a first build) do not bury the loop; a compile
# error still prints and stops make (checked on a cold copy in phase G). A first build takes about 6 minutes (349 s on a
# cold copy) and is silent unless it fails; later runs take about 10 s.
demo-loop:
	@echo "make demo-loop: forge build, quiet (a first build takes about 6 minutes; a compile error prints and stops here)"
	forge build --no-lint --quiet
	MINI_TAPE= forge test --match-path test/integration/Demo.t.sol --match-contract '^DemoOpenGateFixtureTest$$' -vv

# The experiment, v1.2 (build plan P4): runs 1 and 2 (REPRODUCE_RUN), every FR from the warm start (reports/warmstart/)
# under kind 3, locked. With the real KelpDAO tape present it is prepared (window, depositor schedule, encoder, chunks)
# into $(REPRODUCE_DIR) and replayed, only after F1 ($(PREREG_SHA) present); without the tape, the lab's synthetic
# fixture is replayed instead.
# The branch is chosen when the Makefile is read (not in a shell line with $(MAKE)), so `make -n reproduce` only prints.
ifeq ($(wildcard $(RAW_KELPDAO)/manifest.json),)
reproduce: build
	@echo "$(RAW_KELPDAO) absent: replaying the synthetic lab fixture (tape/fixtures/synthetic)"
	$(MAKE) reproduce-fixture
else
reproduce: build
	@test -f "$(PREREG_SHA)" || { echo "make reproduce: the KelpDAO day runs only after F1 ($(PREREG_SHA) absent; build plan P4). make reproduce-fixture replays the synthetic fixture."; exit 1; }
	npx tsx script/reproduce/prepare_tape.ts "$(RAW_KELPDAO)" --out "$(REPRODUCE_DIR)" --window $(REPRODUCE_WINDOW) > /dev/null
	@echo "tape: $(RAW_KELPDAO) (window $(REPRODUCE_WINDOW)) -> $(REPRODUCE_DIR)"
	REPRODUCE_TAPE="$(REPRODUCE_DIR)" forge test --match-path test/integration/Reproduce.t.sol $(REPRODUCE_MATCH) \
		--gas-limit $(REPRODUCE_GAS) -vv
	@echo "results: reports/reproduce.json (run 1), reports/reproduce-run2.json (run 2); FR events: reports/reproduce/events.jsonl, events-run2.jsonl"
endif

# The synthetic fixture only (never the KelpDAO tape). Results in reports/tmp/, so reports/reproduce.json is never
# overwritten by a fixture run.
reproduce-fixture: build
	forge test --match-path test/integration/Reproduce.t.sol $(REPRODUCE_MATCH) -vv
	@echo "results: reports/tmp/reproduce-fixture.json (run 1), reports/tmp/reproduce-fixture-run2.json (run 2); FR events: reports/tmp/reproduce-fixture-events.jsonl, reproduce-fixture-events-run2.jsonl"

sizes:
	forge build --sizes

gas: build
	forge test --match-test 'test_gas' -vv

# Builds the team submodule standalone (its own foundry.toml) and diffs runtime code, immutables masked, against
# eth_getCode at the addresses in deploy/<network>.json. Read-only RPC calls only.
verify-team-bytecode:
	script/verify_team_bytecode.sh

phase1: build
	@mkdir -p reports/tmp
	forge test 2>&1 | tee reports/tmp/forge-test.log | tail -n 5
	npx vitest run 2>&1 | tee reports/tmp/vitest.log | tail -n 8
	@if [ -x "$(PYTHON)" ]; then (cd research && .venv/bin/python -m unittest discover -s tests 2>&1 | tee ../reports/tmp/research.log | tail -n 4); fi
	forge build --sizes 2>&1 > reports/tmp/sizes.log || true
	@echo "logs in reports/tmp/; summary in reports/phase1.md"

clean-reports:
	rm -rf reports/tmp
