#!/usr/bin/env bash
# "Unmodified", proven (spec section 6). Builds the team submodule standalone, with its own foundry.toml, into
# reports/tmp/team-out (nothing under lib/ is written), checks the pin, then compares runtime code (immutables masked):
#   script/verify_team_bytecode.sh                                   # local: our build of the team's sources vs standalone
#   RPC_URL=<rpc> DEPLOYMENT=reports/deployments/lab-base.json script/verify_team_bytecode.sh   # against eth_getCode
# Read-only. Exit status non-zero on any difference.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
SUB="lib/morpho-vault-v2-reallocation"
PIN="bf6f162f4f839d9b67341cab1589f781a7a4d93f"

head="$(git -C "$SUB" rev-parse HEAD)"
if [ "$head" != "$PIN" ]; then
  echo "submodule at $head, expected the pin $PIN" >&2
  exit 1
fi
if [ -n "$(git -C "$SUB" status --porcelain --untracked-files=no)" ]; then
  echo "submodule has local modifications" >&2
  exit 1
fi

forge build --root "$SUB" --out "$ROOT/reports/tmp/team-out" --cache-path "$ROOT/reports/tmp/team-cache" \
  --skip test --skip script > /dev/null
echo "standalone build of $SUB@${PIN:0:7}: reports/tmp/team-out"

if [ -z "${RPC_URL:-}" ]; then
  LOCAL=true forge script script/VerifyTeamBytecode.s.sol
else
  : "${DEPLOYMENT:?set DEPLOYMENT=reports/deployments/<profile>-<side>.json}"
  DEPLOYMENT="$DEPLOYMENT" forge script script/VerifyTeamBytecode.s.sol --rpc-url "$RPC_URL"
fi
