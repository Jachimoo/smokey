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

export_and_verify() {
  local kind=$1 file=$2 style=$3 first=$4 result="$out/$1 – wyjście.mp4"
  "$cli" export "$file" "$out/$kind.json" "$result" "$style" "$first"
  "$cli" verify "$file" "$out/$kind.json" "$result" "$style" "$first"
  grep -q "Żółta łódź" "${result%.mp4}.srt" || { echo "BŁĄD: SRT bez polskiego tekstu"; exit 1; }
}

wait_all() {
  local failed=0
  for pid in "$@"; do wait "$pid" || failed=1; done
  [[ $failed == 0 ]] || { cat "$out"/*.log 2>/dev/null; echo "BŁĄD: test nie przeszedł" >&2; exit 1; }
}

kinds=(landscape portrait hdr)
files=("$out/Żółta łódź.mp4" "$out/Pionowy film.mov" "$out/HDR.mov")
styles=(Latarnia Neon Kartka)
# Pierwszy napis każdego filmu ma własny styl.
first_styles=(Neon Kartka Kino)

pids=()
for i in 0 1 2; do "$cli" sample "${kinds[$i]}" "${files[$i]}" "$out/mowa.aiff" & pids+=($!); done
"$cli" sample silent "$out/bez dźwięku.mp4" & pids+=($!)
wait_all "${pids[@]}"

# Po kolei: wszystkie transkrypcje korzystają z tego samego modelu i układu Neural Engine.
for i in 0 1 2; do "$cli" transcribe "${files[$i]}" "$out/${kinds[$i]}.json" | tail -2; done

# Własne podświetlenie słowa musi trafić do eksportu tak samo jak do podglądu.
plutil -insert words.0.highlight -json \
  '{"mode":"box","isPermanent":true,"color":{"red":0,"green":0.6,"blue":0.2,"alpha":1}}' "$out/landscape.json"

pids=()
for i in 0 1 2; do
  export_and_verify "${kinds[$i]}" "${files[$i]}" "${styles[$i]}" "${first_styles[$i]}" > "$out/${kinds[$i]}.log" 2>&1 & pids+=($!)
done
wait_all "${pids[@]}"
cat "$out"/{landscape,portrait,hdr}.log
"$cli" patches "$out/HDR.mov" "$out/hdr – wyjście.mp4"

if message=$("$cli" transcribe "$out/bez dźwięku.mp4" "$out/silent.json" 2>&1); then
  echo "BŁĄD: film bez audio powinien zakończyć się błędem"; exit 1
fi
[[ "$message" == *"nie ma ścieżki audio"* ]] || { echo "BŁĄD: nieczytelny komunikat: $message"; exit 1; }
echo "Film bez audio: czytelny błąd, OK"
echo "Test end-to-end zakończony poprawnie"
