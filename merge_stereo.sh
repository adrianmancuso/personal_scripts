#!/usr/bin/env bash
# merge_stereo.sh — Tascam Model 12/16/24n quick-mix converter
#
# Tascam Model-series recorders (12, 16, 24n, etc.) write each track as a
# separate mono WAV file per session folder. The stereo mix bus is recorded
# across two tracks: TR11 (left) and TR12 (right) by default. This script
# walks a folder of session subfolders, finds those two mono files in each,
# merges them into a single stereo WAV, and normalises the output to a target
# integrated loudness (default: -16 LUFS) using a two-pass ffmpeg analysis.
#
# Usage: ./merge_stereo.sh [OPTIONS] /path/to/sessions
#
# Options:
#   -o DIR      Output directory (default: <source>/stereo_output)
#   -l TRACK    Left channel track suffix, e.g. TR11 (default: TR11)
#   -r TRACK    Right channel track suffix, e.g. TR12 (default: TR12)
#   -t LUFS     Target integrated loudness in LUFS (default: -16)
#   -h          Show this help

set -euo pipefail

LEFT_TRACK="TR11"
RIGHT_TRACK="TR12"
TARGET_LUFS=-16
OUTPUT_DIR=""

usage() {
  grep '^#' "$0" | sed 's/^# \{0,1\}//'
  exit 0
}

while getopts ":o:l:r:t:h" opt; do
  case $opt in
    o) OUTPUT_DIR="$OPTARG" ;;
    l) LEFT_TRACK="$OPTARG" ;;
    r) RIGHT_TRACK="$OPTARG" ;;
    t) TARGET_LUFS="$OPTARG" ;;
    h) usage ;;
    :) echo "Option -$OPTARG requires an argument." >&2; exit 1 ;;
    \?) echo "Unknown option: -$OPTARG" >&2; exit 1 ;;
  esac
done
shift $((OPTIND - 1))

SOURCE_DIR="${1:?Usage: $0 [OPTIONS] /path/to/folder}"
OUTPUT_DIR="${OUTPUT_DIR:-$SOURCE_DIR/stereo_output}"

if ! command -v ffmpeg &>/dev/null; then
  echo "Error: ffmpeg is not installed or not in PATH." >&2
  exit 1
fi

mkdir -p "$OUTPUT_DIR"

found=0

for subfolder in "$SOURCE_DIR"/*/; do
  [[ -d "$subfolder" ]] || continue

  tr_left=$(find "$subfolder" -maxdepth 1 -name "*_${LEFT_TRACK}.wav" | head -1)
  tr_right=$(find "$subfolder" -maxdepth 1 -name "*_${RIGHT_TRACK}.wav" | head -1)

  if [[ -z "$tr_left" || -z "$tr_right" ]]; then
    echo "Skipping $(basename "$subfolder") — missing ${LEFT_TRACK} or ${RIGHT_TRACK}"
    continue
  fi

  out_name="$(basename "$subfolder")_stereo.wav"
  out_path="$OUTPUT_DIR/$out_name"

  if [[ -f "$out_path" ]]; then
    echo "Skipping $(basename "$subfolder") — output already exists"
    continue
  fi

  echo "Merging: $(basename "$tr_left") + $(basename "$tr_right") → $out_name"

  # Pass 1: measure integrated loudness
  echo "  Analyzing loudness..."
  pass1=$(ffmpeg -y \
    -i "$tr_left" \
    -i "$tr_right" \
    -filter_complex "[0:a][1:a]join=inputs=2:channel_layout=stereo,ebur128=peak=true[a]" \
    -map "[a]" -f null - 2>&1)

  measured_I=$(echo "$pass1" | grep -E '^\s+I:' | tail -1 | awk '{print $2}')

  if [[ -z "$measured_I" || "$measured_I" == "-inf" ]]; then
    echo "  ✗ Failed to measure loudness"
    continue
  fi

  gain=$(awk "BEGIN {printf \"%.2f\", $TARGET_LUFS - ($measured_I)}")

  echo "  Normalizing (measured I=${measured_I} LUFS, applying ${gain} dB)..."

  # Pass 2: apply linear gain
  ffmpeg -y \
    -i "$tr_left" \
    -i "$tr_right" \
    -filter_complex "[0:a][1:a]join=inputs=2:channel_layout=stereo,volume=${gain}dB[a]" \
    -map "[a]" \
    "$out_path" \
    2>/dev/null && echo "  ✓ Saved to $out_path" || echo "  ✗ Failed"

  ((found++))
done

echo ""
echo "Done. $found stereo file(s) written to $OUTPUT_DIR"
