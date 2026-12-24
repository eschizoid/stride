#!/usr/bin/env sh
# Draws fake athletes from seeds and builds each the way
# tools/fake-athletes.sh builds the athletes of tests/athletes, holding it
# to every check they meet and to the engine's invariants the script states
# beside random_invariants (ADR 0028, ADR 0026, ADR 0009). The e2e
# harness's random athlete role (tests/E2eRandom.roc) draws each spec, so a
# seed rebuilds its athlete exactly, and a failing build prints its seed and
# its spec.
#
# Each seed's spec is drawn twice and must read the same both times, and no
# two seeds of a run may draw the same athlete. The athletes build at once,
# each into <out dir>/<seed>, its output in <out dir>/<seed>.log, printed
# under its seed once every one is done.
#
# usage: sh tools/random-athletes.sh <stride command> <e2e binary> <out dir> <seed> ...
#        sh tools/random-athletes.sh <stride command> <e2e binary> <out dir> --fresh <count>
#   --fresh draws <count> seeds from /dev/urandom, for a run that meets
#   athletes no earlier run met; CI runs a fixed set of seeds.
set -eu
usage="usage: sh tools/random-athletes.sh <stride command> <e2e binary> <out dir> <seed> ...
       sh tools/random-athletes.sh <stride command> <e2e binary> <out dir> --fresh <count>"
[ $# -ge 4 ] || { echo "$usage" >&2; exit 2; }
root="$(cd "$(dirname "$0")/.." && pwd -P)"
cli="$1" mock="$2" out="$3"
shift 3
if [ "$1" = --fresh ]; then
  [ $# -eq 2 ] || { echo "$usage" >&2; exit 2; }
  case "$2" in ''|*[!0-9]*) echo "random-athletes: --fresh takes a count" >&2; exit 2 ;; esac
  seeds="$(od -An -N"$(($2 * 4))" -tu4 /dev/urandom | tr -s ' \n' '\n' | sed '/^$/d')"
else
  seeds="$*"
fi
for seed in $seeds; do
  case "$seed" in ''|*[!0-9]*) echo "random-athletes: a seed is a whole number, not '$seed'" >&2; exit 2 ;; esac
done
mkdir -p "$out"
out="$(cd "$out" && pwd -P)"

failed=""
drawn=""
for seed in $seeds; do
  rm -rf "${out:?}/$seed"
  mkdir -p "$out/$seed/specs"
  spec="$out/$seed/specs/random-$seed.json"
  E2E_MODE=random-athlete E2E_SEED="$seed" "$mock" > "$spec" || { echo "random-athletes: the random athlete role refused seed $seed" >&2; exit 1; }
  again="$(E2E_MODE=random-athlete E2E_SEED="$seed" "$mock")"
  [ "$again" = "$(cat "$spec")" ] || { echo "random-athletes: seed $seed drew two different athletes" >&2; exit 1; }
  body="$(jq -c 'del(.name, .seed, .about)' "$spec")"
  for other in $drawn; do
    [ "$body" != "$(jq -c 'del(.name, .seed, .about)' "$out/$other/specs/random-$other.json")" ] || { echo "random-athletes: seeds $other and $seed drew the same athlete" >&2; exit 1; }
  done
  drawn="$drawn $seed"
done

for seed in $seeds; do
  ( if FAKE_SPECS="$out/$seed/specs" sh "$root/tools/fake-athletes.sh" "$cli" "$mock" "$out/$seed" "random-$seed" > "$out/$seed.log" 2>&1; then echo 0; else echo 1; fi > "$out/$seed.status" ) &
done
wait
for seed in $seeds; do
  echo "── seed $seed: $(jq -r '.about[0]' "$out/$seed/specs/random-$seed.json")"
  cat "$out/$seed.log"
  [ "$(cat "$out/$seed.status")" = 0 ] || failed="$failed $seed"
done
[ -z "$failed" ] || { echo "random-athletes: the athletes of seeds$failed failed; each prints its spec above, and its seed rebuilds it" >&2; exit 1; }
echo "random-athletes: every athlete held (seeds $(echo $seeds))"
