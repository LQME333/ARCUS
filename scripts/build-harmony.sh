#!/bin/zsh
# Builds the HarmonyOS HAP with hvigor (signed when DevEco wrote harmonyOS/.sign) and,
# with --install, updates the connected phone with `hdc install -r`, which keeps app data.
set -euo pipefail
ROOT=${0:A:h:h}
DEVECO=${DEVECO_HOME:-/Applications/DevEco-Studio.app/Contents}
export DEVECO_SDK_HOME=$DEVECO/sdk PATH=$DEVECO/tools/node/bin:$PATH
cd "$ROOT/harmonyOS"
START=$(mktemp)
"$DEVECO/tools/hvigor/bin/hvigorw" --mode module -p module=entry@default -p product=default -p buildMode=debug \
  assembleHap --no-daemon 2>&1 | grep -E "ERROR|BUILD|ArkTS:ERROR" || true
HAP=$ROOT/harmonyOS/entry/build/default/outputs/default/entry-default-signed.hap
[[ -f "$HAP" && "$HAP" -nt "$START" ]] || { echo "No fresh signed HAP" >&2; exit 1; }
echo "$HAP"
if [[ "${1:-}" == "--install" ]]; then
  HDC=$DEVECO/sdk/default/openharmony/toolchains/hdc
  "$HDC" install -r "$HAP"
  "$HDC" shell aa start -b app.arcus.transfer -m entry -a EntryAbility >/dev/null
fi
