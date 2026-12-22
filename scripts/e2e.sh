#!/bin/bash
# Test end-to-end: mowa z `say` → transkrypcja → eksport → kontrola klatek i SRT.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/toolchain.sh
swift build --product smokey-cli ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"}
cli="$(swift build --show-bin-path ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"})/smokey-cli"

voice=$(say -v '?' | awk '/pl_PL/ {print $1; exit}')
[[ -n "$voice" ]] || { echo "Brak polskiego głosu. Dodaj go w Ustawieniach systemowych." >&2; exit 1; }

out=build/e2e
rm -rf "$out"
mkdir -p "$out"
say -v "$voice" -o "$out/mowa.aiff" "Cześć, sprawdzamy polskie napisy. Żółta łódź płynie szybciej niż świerszcz. [[slnc 1500]] To już koniec, dziękuję za uwagę."

run() {
  local kind=$1 file=$2 style=$3 result="$out/$1 – wyjście.mp4"
  "$cli" sample "$kind" "$file" "$out/mowa.aiff"
  "$cli" transcribe "$file" "$out/$kind.json" | tail -2
  "$cli" export "$file" "$out/$kind.json" "$result" "$style"
  "$cli" verify "$file" "$out/$kind.json" "$result" "$style"
  grep -q "Żółta łódź" "${result%.mp4}.srt" || { echo "BŁĄD: SRT bez polskiego tekstu"; exit 1; }
}

run landscape "$out/Żółta łódź.mp4" Latarnia
run portrait "$out/Pionowy film.mov" Neon
run hdr "$out/HDR.mov" Kartka
"$cli" patches "$out/HDR.mov" "$out/hdr – wyjście.mp4"

"$cli" sample silent "$out/bez dźwięku.mp4"
if message=$("$cli" transcribe "$out/bez dźwięku.mp4" "$out/silent.json" 2>&1); then
  echo "BŁĄD: film bez audio powinien zakończyć się błędem"; exit 1
fi
[[ "$message" == *"nie ma ścieżki audio"* ]] || { echo "BŁĄD: nieczytelny komunikat: $message"; exit 1; }
echo "Film bez audio: czytelny błąd, OK"
echo "Test end-to-end zakończony poprawnie"
