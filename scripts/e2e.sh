#!/bin/bash
# End-to-end test: speech from `say` → transcription → export → checks of frames and SRT.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/toolchain.sh
swift build --product smokey-cli ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"}
cli="$(swift build --show-bin-path ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"})/smokey-cli"

voice=$(say -v '?' | awk '/pl_PL/ {print $1; exit}')
[[ -n "$voice" ]] || { echo "No Polish voice. Add one in System Settings." >&2; exit 1; }

out=build/e2e
rm -rf "$out"
mkdir -p "$out"
say -v "$voice" -o "$out/speech.aiff" "Cześć, sprawdzamy polskie napisy. Żółta łódź płynie szybciej niż świerszcz. [[slnc 1500]] To już koniec, dziękuję za uwagę."

export_and_verify() {
  local kind=$1 file=$2 style=$3 first=$4 result="$out/$1 – output.mp4"
  "$cli" export "$file" "$out/$kind.json" "$result" "$style" "$first"
  "$cli" verify "$file" "$out/$kind.json" "$result" "$style" "$first"
  grep -q "Żółta łódź" "${result%.mp4}.srt" || { echo "FAILED: the SRT has no Polish text"; exit 1; }
}

wait_all() {
  local failed=0
  for pid in "$@"; do wait "$pid" || failed=1; done
  [[ $failed == 0 ]] || { cat "$out"/*.log 2>/dev/null; echo "FAILED: a check did not pass" >&2; exit 1; }
}

kinds=(landscape portrait hdr)
files=("$out/Żółta łódź.mp4" "$out/Portrait video.mov" "$out/HDR.mov")
styles=(Lantern@0.3,0.7,-20 Headline Stickers@0.7,0.4,35)
# The first caption of every video has its own style.
first_styles=(Typewriter Paper@0.5,0.5,90 Magazine)

pids=()
for i in 0 1 2; do "$cli" sample "${kinds[$i]}" "${files[$i]}" "$out/speech.aiff" & pids+=($!); done
"$cli" sample silent "$out/no sound.mp4" & pids+=($!)
wait_all "${pids[@]}"

# One at a time: every transcription uses the same model and the Neural Engine.
for i in 0 1 2; do "$cli" transcribe "${files[$i]}" "$out/${kinds[$i]}.json" pl | tail -2; done

# A word's own highlight has to reach the export just like the preview.
plutil -insert words.0.highlight -json \
  '{"mode":"box","isPermanent":true,"color":{"red":0,"green":0.6,"blue":0.2,"alpha":1}}' "$out/landscape.json"

pids=()
for i in 0 1 2; do
  export_and_verify "${kinds[$i]}" "${files[$i]}" "${styles[$i]}" "${first_styles[$i]}" > "$out/${kinds[$i]}.log" 2>&1 & pids+=($!)
done
wait_all "${pids[@]}"
cat "$out"/{landscape,portrait,hdr}.log
"$cli" patches "$out/HDR.mov" "$out/hdr – output.mp4"

if message=$("$cli" transcribe "$out/no sound.mp4" "$out/silent.json" 2>&1); then
  echo "FAILED: a video without audio should end with an error"; exit 1
fi
[[ "$message" == *"has no audio track"* ]] || { echo "FAILED: unclear message: $message"; exit 1; }
echo "Video without audio: clear error, OK"
echo "End-to-end test passed"
