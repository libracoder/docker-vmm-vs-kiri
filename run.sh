#!/bin/bash
# Kiri vs Docker Desktop (Apple Virtualization and Docker VMM) on one Mac.
#
#   ./run.sh            full run, about 30 minutes
#   ./run.sh --quick    short run, about 5 minutes, for trying it out
#
# What it does:
#   1. checks the Mac, Kiri and Docker Desktop (4.101 or newer)
#   2. reads how many CPUs and how much memory Kiri's VM has, and gives
#      Docker Desktop exactly the same
#   3. runs the suite on Kiri, on Docker Desktop with Apple Virtualization,
#      then on Docker Desktop with Docker VMM
#   4. puts Docker Desktop's settings back the way they were, even when a
#      step fails, and writes results/<time>/report.md
#
# Docker Desktop is changed through its own settings API, the same call its
# Settings page makes. Nothing else on the Mac is touched. The suite removes
# only the containers, images and volumes it created.
set -euo pipefail
cd "$(dirname "$0")"

QUICK=""
[ "${1:-}" = "--quick" ] && QUICK="--quick"
export REGISTRY="${REGISTRY:-mirror.gcr.io}"

say() { printf '\n== %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

# ---------------------------------------------------------------- checks
say "Checking this Mac"
[ "$(uname -s)" = Darwin ] || die "this script is for macOS"
[ "$(uname -m)" = arm64 ] || die "Docker VMM on Mac needs Apple silicon"
command -v docker >/dev/null || die "docker CLI not found"
command -v python3 >/dev/null || die "python3 not found"
command -v kiri >/dev/null || die "kiri not found: install it from https://runkiri.com"
command -v iperf3 >/dev/null || echo "note: iperf3 not installed (brew install iperf3); network throughput will be skipped"

APP=/Applications/Docker.app
[ -d "$APP" ] || die "Docker Desktop not found in /Applications"
DDV=$(defaults read "$APP/Contents/Info.plist" CFBundleShortVersionString)
python3 -c "import sys; v=[int(x) for x in sys.argv[1].split('.')[:2]]; sys.exit(0 if v>=[4,101] else 1)" "$DDV" \
  || die "Docker Desktop $DDV is too old: Docker VMM is GA from 4.101"
docker context inspect kiri >/dev/null 2>&1 || die "no 'kiri' Docker context: run 'kiri setup' once"

SOCK="$HOME/Library/Containers/com.docker.docker/Data/backend.sock"
api() { curl -sf --unix-socket "$SOCK" "$@"; }
get() { api http://localhost/app/settings | python3 -c "import json,sys; d=json.load(sys.stdin); print(eval(sys.argv[1]))" "$1"; }
post() { api -X POST -H 'Content-Type: application/json' -d "$1" http://localhost/app/settings >/dev/null; }

if ! api http://localhost/app/settings >/dev/null 2>&1; then
  say "Starting Docker Desktop"
  docker desktop start --timeout 300 >/dev/null
fi

KIRI_JSON=$(kiri engine status --json)
KCPU=$(python3 -c "import json,sys; print(json.loads(sys.argv[1])['cpus'])" "$KIRI_JSON")
KMEM=$(python3 -c "import json,sys; print(json.loads(sys.argv[1])['memory_bytes']//1048576)" "$KIRI_JSON")
KVER=$(python3 -c "import json,sys; print(json.loads(sys.argv[1])['version'])" "$KIRI_JSON")
echo "Kiri $KVER: $KCPU CPUs, $KMEM MiB"
echo "Docker Desktop $DDV"

OUT="results/$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p "$OUT"
ORIG_ENGINE=$(get 'd["desktop"]["engineTypeMac"]["value"]')
ORIG_CPU=$(get 'd["vm"]["resources"]["cpus"]["value"]')
ORIG_MEM=$(get 'd["vm"]["resources"]["memoryMiB"]["value"]')
printf '{"engineTypeMac": "%s", "cpus": %s, "memoryMiB": %s}\n' "$ORIG_ENGINE" "$ORIG_CPU" "$ORIG_MEM" > "$OUT/docker-desktop-settings-before.json"
echo "Docker Desktop now: $ORIG_ENGINE, $ORIG_CPU CPUs, $ORIG_MEM MiB (saved, put back at the end)"

restore() {
  say "Putting Docker Desktop back: $ORIG_ENGINE, $ORIG_CPU CPUs, $ORIG_MEM MiB"
  post "{\"desktop\":{\"engineTypeMac\":{\"value\":\"$ORIG_ENGINE\"}},\"vm\":{\"resources\":{\"cpus\":{\"value\":$ORIG_CPU},\"memoryMiB\":{\"value\":$ORIG_MEM}}}}" || true
  docker desktop restart --timeout 300 >/dev/null 2>&1 || echo "restart Docker Desktop by hand to finish putting it back"
}
trap restore EXIT

# ---------------------------------------------------------------- engines
use_docker() {   # $1 = apple-virtualization-framework | docker-vmm
  say "Docker Desktop: $1, $KCPU CPUs, $KMEM MiB"
  post "{\"desktop\":{\"engineTypeMac\":{\"value\":\"$1\"}},\"vm\":{\"resources\":{\"cpus\":{\"value\":$KCPU},\"memoryMiB\":{\"value\":$KMEM}}}}"
  docker desktop restart --timeout 300 >/dev/null
  [ "$(get 'd["desktop"]["engineTypeMac"]["value"]')" = "$1" ] || die "Docker Desktop did not switch to $1"
  local n
  n=$(docker --context desktop-linux info --format '{{.NCPU}}')
  [ "$n" = "$KCPU" ] || die "Docker Desktop has $n CPUs, Kiri has $KCPU"
}

prepull() {   # $1 = docker context
  for img in "$REGISTRY/library/alpine:3.21" "$REGISTRY/library/nginx:alpine" "$REGISTRY/networkstatic/iperf3"; do
    docker --context "$1" pull -q "$img" >/dev/null
  done
}

bench() {   # $1 = engine name in the suite, $2 = folder
  [ -n "$(docker --context "$( [ "$1" = kiri ] && echo kiri || echo desktop-linux )" ps -q)" ] \
    && echo "note: containers are running in $1; they will share the machine with the test"
  python3 bench.py matrix --engines "$1" --label "$2" --out "$OUT/$2" $QUICK | grep -E '^\[|: (fail|skip)|Results' || true
}

say "1/3 Kiri"
prepull kiri
bench kiri kiri

use_docker apple-virtualization-framework
say "2/3 Docker Desktop, Apple Virtualization"
prepull desktop-linux
bench docker-desktop apple-vf

use_docker docker-vmm
say "3/3 Docker Desktop, Docker VMM"
prepull desktop-linux
bench docker-desktop docker-vmm

say "Report"
python3 compare.py "$OUT"
echo "Saved: $OUT/report.md"
