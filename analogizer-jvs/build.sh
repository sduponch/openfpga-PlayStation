#!/usr/bin/env bash
# Builds the PlayStation core with JVS (Analogizer SNAC) and packs it for the Pocket.
#   [SEED=n] analogizer-jvs/build.sh [output folder]   (default: analogizer-jvs/out)
# Needs quartus_sh (Quartus Prime Lite 25.1) in the PATH. The project is compiled in a
# copy of project/ so that the tree stays clean.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
OUT=$(realpath -m "${1:-$HERE/out}")
WORK="$OUT/work"

rm -rf "$WORK"
mkdir -p "$WORK"
cp -a "$HERE/project" "$HERE/repo" "$WORK/"
ln -s "$HERE/jvs" "$WORK/jvs"
# SEED=n: another fitter seed than the project's (a seed sweep: one output folder a seed)
if [ -n "${SEED:-}" ]; then
    sed -i "s/^set_global_assignment -name SEED .*/set_global_assignment -name SEED $SEED/" "$WORK/project/apf_top.qsf"
fi

(cd "$WORK/project" && quartus_sh --flow compile apf_top)

# Every analysis must meet timing
if grep -h '^Slack' "$WORK"/project/output_files/*.sta.summary | awk '$3 < 0 { bad = 1 } END { exit !bad }'; then
    echo "Timing not met:" >&2
    awk '/^Type/ { t = $0 } /^Slack/ && $3 < 0 { print $3, t }' "$WORK"/project/output_files/*.sta.summary >&2
    exit 1
fi

# Package: the release files of dist/ plus the bit-reversed bitstream
PKG="$OUT/package"
rm -rf "$PKG"
cp -a "$HERE/dist" "$PKG"
python3 -I - "$WORK/project/output_files/apf_top.rbf" "$PKG/Cores/GuardianSoul.PlayStation/bitstream.rbf_r" <<'EOF'
import sys
data = open(sys.argv[1], 'rb').read()
rev = bytes(int(f'{b:08b}'[::-1], 2) for b in range(256))
open(sys.argv[2], 'wb').write(data.translate(rev))
EOF
rm -f "$OUT/PlayStation_JVS.zip"
(cd "$PKG" && zip -qr "$OUT/PlayStation_JVS.zip" .)
grep -A3 'Logic utilization' "$WORK/project/output_files/apf_top.fit.summary" || true
echo "$OUT/PlayStation_JVS.zip"
