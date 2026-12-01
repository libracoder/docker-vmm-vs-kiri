#!/bin/bash
# Kiri vs Docker Desktop (Apple Virtualization and Docker VMM) on one Mac.
#
#   ./run.sh            full run, about 30 minutes
#   ./run.sh --quick    short run, about 5 minutes, for trying it out
#
# What it does:
#   1. checks the Mac, Kiri and Docker Desktop (4.101 or newer)
#   2. reads how many CPUs and how much memory Kiri's VM has, and gives
#      Docker Desktop exactly the same, checked with `docker info`
#   3. runs the suite on Kiri, on Docker Desktop with Apple Virtualization,
#      then on Docker Desktop with Docker VMM
#   4. puts Docker Desktop's settings back the way they were (also after a
#      failure or Ctrl-C) and writes results/<time>/report.md
#
# Docker Desktop is changed through its own settings API, the same call its
# Settings page makes. The suite removes the containers, volumes and images it
# created; the three test images pulled before each run are left in place.
set -euo pipefail
cd "$(dirname "$0")"

QUICK=()
case "${1:-}" in
  "") ;;
  --quick) QUICK=(--quick) ;;
  -h|--help) sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
  *) echo "unknown option: $1 (use --quick or --help)" >&2; exit 2 ;;
esac
REGISTRY="${REGISTRY:-mirror.gcr.io}"
REGISTRY="${REGISTRY%/}"
[ -n "$REGISTRY" ] || { echo "REGISTRY is empty" >&2; exit 2; }
export REGISTRY
IMAGES=("$REGISTRY/library/alpine:3.21" "$REGISTRY/library/nginx:alpine" "$REGISTRY/networkstatic/iperf3")

say() { printf '\n== %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
int() { [[ "$1" =~ ^[1-9][0-9]*$ ]] || die "$2 is not a positive number: '$1'"; }

# ---------------------------------------------------------------- checks
say "Checking this Mac"
[ "$(uname -s)" = Darwin ] || die "this script is for macOS"
[ "$(uname -m)" = arm64 ] || die "Docker VMM on Mac needs Apple silicon"
command -v docker >/dev/null || die "docker CLI not found"
command -v python3 >/dev/null || die "python3 not found"
python3 -c 'import sys; sys.exit(0 if sys.version_info >= (3, 9) else 1)' || die "Python 3.9 or newer is needed"
command -v kiri >/dev/null || die "kiri not found: install it from https://runkiri.com"
command -v iperf3 >/dev/null || echo "note: iperf3 not installed (brew install iperf3); network throughput will be skipped"

APP=/Applications/Docker.app
[ -d "$APP" ] || die "Docker Desktop not found in /Applications"
DDV=$(defaults read "$APP/Contents/Info.plist" CFBundleShortVersionString)
python3 - "$DDV" <<'PY' || die "Docker Desktop $DDV is too old: Docker VMM is GA from 4.101"
import re, sys
v = [int(x) for x in re.findall(r"\d+", sys.argv[1])[:2]]
sys.exit(0 if v >= [4, 101] else 1)
PY
docker context inspect kiri >/dev/null 2>&1 || die "no 'kiri' Docker context: run 'kiri setup' once"

SOCK="$HOME/Library/Containers/com.docker.docker/Data/backend.sock"
api() { curl -sf --unix-socket "$SOCK" "$@"; }
# get <dotted.path> : one value from Docker Desktop's settings
get() {
  api http://localhost/app/settings | python3 -c '
import json, sys
d = json.load(sys.stdin)
for k in sys.argv[1].split("."):
    d = d[k]
print(d)' "$1"
}
# set_docker <engine> <cpus> <memoryMiB> : change backend and resources
set_docker() {
  local body
  body=$(python3 -c 'import json,sys; e,c,m=sys.argv[1],int(sys.argv[2]),int(sys.argv[3]); print(json.dumps({"desktop":{"engineTypeMac":{"value":e}},"vm":{"resources":{"cpus":{"value":c},"memoryMiB":{"value":m}}}}))' "$1" "$2" "$3")
  api -X POST -H 'Content-Type: application/json' -d "$body" http://localhost/app/settings >/dev/null
}

WAS_RUNNING=1
if ! api http://localhost/app/settings >/dev/null 2>&1; then
  WAS_RUNNING=0
  say "Starting Docker Desktop"
  docker desktop start --timeout 300 >/dev/null
fi

docker --context kiri info >/dev/null 2>&1 || die "Kiri's engine does not answer: start Kiri and try again"
KIRI_JSON=$(kiri engine status --json)
read -r KCPU KMEM KVER < <(python3 -c 'import json,sys; d=json.loads(sys.argv[1]); print(d["cpus"], d["memory_bytes"]//1048576, d["version"])' "$KIRI_JSON")
int "$KCPU" "Kiri's CPU count"
int "$KMEM" "Kiri's memory"
echo "Kiri $KVER: $KCPU CPUs, $KMEM MiB"
echo "Docker Desktop $DDV"

OUT="results/$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p "$OUT"
ORIG_ENGINE=$(get desktop.engineTypeMac.value)
ORIG_CPU=$(get vm.resources.cpus.value)
ORIG_MEM=$(get vm.resources.memoryMiB.value)
case "$ORIG_ENGINE" in docker-vmm|apple-virtualization-framework) ;; *) die "unexpected Docker Desktop backend: '$ORIG_ENGINE'";; esac
int "$ORIG_CPU" "Docker Desktop's CPU count"
int "$ORIG_MEM" "Docker Desktop's memory"
python3 -c 'import json,sys; print(json.dumps({"engineTypeMac":sys.argv[1],"cpus":int(sys.argv[2]),"memoryMiB":int(sys.argv[3])}))' \
  "$ORIG_ENGINE" "$ORIG_CPU" "$ORIG_MEM" > "$OUT/docker-desktop-settings-before.json"
echo "Docker Desktop now: $ORIG_ENGINE, $ORIG_CPU CPUs, $ORIG_MEM MiB (saved in $OUT, put back at the end)"

RESTORED=0
restore() {
  [ "$RESTORED" = 1 ] && return
  RESTORED=1
  trap - EXIT INT TERM HUP
  say "Putting Docker Desktop back: $ORIG_ENGINE, $ORIG_CPU CPUs, $ORIG_MEM MiB"
  if set_docker "$ORIG_ENGINE" "$ORIG_CPU" "$ORIG_MEM" \
     && [ "$(get desktop.engineTypeMac.value)" = "$ORIG_ENGINE" ] \
     && [ "$(get vm.resources.cpus.value)" = "$ORIG_CPU" ] \
     && [ "$(get vm.resources.memoryMiB.value)" = "$ORIG_MEM" ]; then
    if [ "$WAS_RUNNING" = 1 ]; then
      docker desktop restart --timeout 300 >/dev/null 2>&1 || echo "warning: restart Docker Desktop by hand to apply the old settings"
    else
      docker desktop stop >/dev/null 2>&1 || true
    fi
    echo "done"
  else
    echo "WARNING: could not put Docker Desktop's settings back. Set them by hand in"
    echo "Settings: $ORIG_ENGINE, $ORIG_CPU CPUs, $ORIG_MEM MiB (also saved in $OUT)"
  fi
}
trap restore EXIT
trap 'restore; exit 130' INT TERM HUP

# ---------------------------------------------------------------- engines
use_docker() {   # $1 = apple-virtualization-framework | docker-vmm
  say "Docker Desktop: $1, $KCPU CPUs, $KMEM MiB"
  set_docker "$1" "$KCPU" "$KMEM"
  docker desktop restart --timeout 300 >/dev/null
  [ "$(get desktop.engineTypeMac.value)" = "$1" ] || die "Docker Desktop did not switch to $1"
  local n m
  read -r n m < <(docker --context desktop-linux info --format '{{.NCPU}} {{.MemTotal}}')
  [ "$n" = "$KCPU" ] || die "Docker Desktop has $n CPUs, Kiri has $KCPU"
  # Both VMs report a little less than they were given; allow 5%.
  python3 -c 'import sys; a,b=int(sys.argv[1])//1048576,int(sys.argv[2]); sys.exit(0 if abs(a-b) <= b*0.05 else 1)' "$m" "$KMEM" \
    || die "Docker Desktop has $((m / 1048576)) MiB, Kiri has $KMEM MiB"
}

prepull() {   # $1 = docker context
  for img in "${IMAGES[@]}"; do
    docker --context "$1" pull -q "$img" >/dev/null
  done
}

bench() {   # $1 = engine name in the suite, $2 = docker context, $3 = folder
  local running
  running=$(docker --context "$2" ps -q)
  [ -z "$running" ] || echo "note: containers are running in $1; they share the machine with the test"
  mkdir -p "$OUT/$3"
  if ! python3 bench.py matrix --engines "$1" --label "$3" --out "$OUT/$3" "${QUICK[@]+"${QUICK[@]}"}" > "$OUT/$3.log" 2>&1; then
    tail -20 "$OUT/$3.log"
    die "the suite failed on $3 (full log: $OUT/$3.log)"
  fi
  grep -E ': (fail|skip)' "$OUT/$3.log" || true
  echo "results: $OUT/$3"
}

say "1/3 Kiri"
prepull kiri
bench kiri kiri kiri

use_docker apple-virtualization-framework
say "2/3 Docker Desktop, Apple Virtualization"
prepull desktop-linux
bench docker-desktop desktop-linux apple-vf

use_docker docker-vmm
say "3/3 Docker Desktop, Docker VMM"
prepull desktop-linux
bench docker-desktop desktop-linux docker-vmm

say "Report"
python3 compare.py "$OUT"
echo "Saved: $OUT/report.md"
