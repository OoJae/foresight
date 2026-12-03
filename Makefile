# Foresight. Run from the repository root (its directory name may contain spaces: every path below is relative).
#
#   make warmstart        july-train replayed in Foundry through FR-LAB, FR-BASE and FR-E (spec-v1.2 5.2, D10); writes
#                         reports/warmstart/{fr-lab,fr-base,fr-e}.initstate.json, hashes.json, summary.json, tape.json
#   make warmstart-check  runs it again into reports/tmp/warmstart-rerun/ and compares every file byte for byte
#   make reproduce        v1.2 runs 1 and 2 from the warm start (after F1 on KelpDAO; else the synthetic fixture)
#   make mini-state       after F1: KelpDAO ticks 0-249, state at the end of tick 249 (not runnable yet)
#   make mini, make demo  after F1: KelpDAO ticks 250-370 from that state, --ticks 249-370 (not runnable yet)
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

# make warmstart (build plan P4): the raw july-train tape, where its prepared copy goes, and where the outputs go.
WARMSTART_RAW    ?= tape/raw/july-train
WARMSTART_TAPE   ?= reports/tmp/warmstart-july-train
WARMSTART_OUT    ?= reports/warmstart/
# Five days of three-hop ticks on three instances: far above the default 2^32 test gas (see REPRODUCE_GAS).
WARMSTART_GAS    ?= 100000000000000
WARMSTART_FILES  := fr-lab.initstate.json fr-base.initstate.json fr-e.initstate.json hashes.json summary.json tape.json

.PHONY: help build test test-sol test-e2e test-ts test-research warmstart warmstart-check reproduce reproduce-fixture \
        mini-state mini demo sizes gas verify-team-bytecode phase1 clean-reports

help:
	@sed -n '2,13p' Makefile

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
# Allowed before F1 (build plan P4): july-train is the tuning set, not the KelpDAO tape.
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

# After F1 (PREREG; build plan P4, section 0): no v1.2 run touches the KelpDAO tape before the PREREG is frozen. The
# three targets are not written yet (test/integration/MiniRehearsal.t.sol and Demo.t.sol); each names its window.
mini-state:
	@echo "make mini-state: after F1 (it replays the KelpDAO tape, which waits for the PREREG freeze; build plan P4)."
	@echo "  window: KelpDAO ticks $(MINI_STATE_TICKS) from the warm start under kind 3; exports FR-LAB's state at the end of tick 249"
	@echo "  tape:   npx tsx script/reproduce/prepare_tape.ts $(RAW_KELPDAO) --out $(MINI_STATE_TAPE) --ticks $(MINI_STATE_TICKS) --summary $(MINI_STATE_OUT)tape.json"
	@echo "  writes: $(MINI_STATE_OUT)initstate.json (state at the end of tick 249), $(MINI_STATE_OUT)tape.json"
	@exit 1

mini demo:
	@echo "make $@: after F1 (it replays the KelpDAO tape, which waits for the PREREG freeze; build plan P4)."
	@echo "  window: KelpDAO ticks 250-370 from $(MINI_STATE_OUT)initstate.json (state at the end of tick 249) under kind DEMO"
	@echo "  tape:   npx tsx script/reproduce/prepare_tape.ts $(RAW_KELPDAO) --out $(MINI_TAPE) --ticks $(MINI_TICKS) --continues $(MINI_STATE_OUT)tape.json"
	@echo "          (row 249 is the opening snapshot; the adjacency check refuses a window that does not open on mini-state's last row)"
	@exit 1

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
	@echo "results: reports/reproduce.json (run 1), reports/reproduce-run2.json (run 2)"
endif

# The synthetic fixture only (never the KelpDAO tape). Results in reports/tmp/, so reports/reproduce.json is never
# overwritten by a fixture run.
reproduce-fixture: build
	forge test --match-path test/integration/Reproduce.t.sol $(REPRODUCE_MATCH) -vv
	@echo "results: reports/tmp/reproduce-fixture.json (run 1), reports/tmp/reproduce-fixture-run2.json (run 2)"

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
