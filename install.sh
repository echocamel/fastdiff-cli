#!/bin/bash
#
# FastDiff CLI — lightweight client for FastDiff.app's local server
# Requires FastDiff.app running with CLI Server enabled in Settings
#
# Install:
#   sudo cp fastdiff-cli.sh /usr/local/bin/fastdiff && sudo chmod +x /usr/local/bin/fastdiff
#
# Usage:
#   fastdiff diff file_a file_b [--json] [-c N]
#   fastdiff image image_a image_b [--json] [-o output.png]
#   fastdiff open file_a file_b
#

set -euo pipefail

FASTDIFF_PORT="${FASTDIFF_PORT:-19960}"

die() { echo "error: $*" >&2; exit 1; }

server_url() { echo "http://127.0.0.1:$FASTDIFF_PORT"; }

check_server() {
  curl -sf --connect-timeout 1 "$(server_url)/health" >/dev/null 2>&1 && return 0
  # Try to launch the app
  echo "Starting FastDiff.app..." >&2
  open -a FastDiff 2>/dev/null || die "FastDiff.app is not installed. Get it from the Mac App Store."
  for i in $(seq 1 10); do
    sleep 1
    curl -sf --connect-timeout 1 "$(server_url)/health" >/dev/null 2>&1 && return 0
  done
  die "FastDiff CLI Server is not responding. Please enable it in FastDiff > Settings > CLI."
}

cmd_diff() {
  local file_a="" file_b="" json_mode=false context=3

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --json) json_mode=true; shift ;;
      -c|--context) context="$2"; shift 2 ;;
      -*) die "unknown option: $1" ;;
      *)
        if [[ -z "$file_a" ]]; then file_a="$1"
        elif [[ -z "$file_b" ]]; then file_b="$1"
        else die "too many arguments"
        fi
        shift ;;
    esac
  done

  [[ -n "$file_a" && -n "$file_b" ]] || die "usage: fastdiff diff <file_a> <file_b> [--json] [-c N]"
  [[ -f "$file_a" ]] || die "file not found: $file_a"
  [[ -f "$file_b" ]] || die "file not found: $file_b"

  check_server

  local text_a text_b
  text_a=$(cat "$file_a")
  text_b=$(cat "$file_b")

  local payload
  payload=$(python3 -c "
import json, sys
a = open(sys.argv[1], 'r').read()
b = open(sys.argv[2], 'r').read()
print(json.dumps({
    'text_a': a,
    'text_b': b,
    'context': int(sys.argv[3]),
    'file_a': sys.argv[1],
    'file_b': sys.argv[2],
}))
" "$file_a" "$file_b" "$context")

  local response
  response=$(curl -sf -X POST "$(server_url)/diff" \
    -H "Content-Type: application/json" \
    -d "$payload") || die "server request failed"

  if $json_mode; then
    echo "$response" | python3 -m json.tool
  else
    local unified
    unified=$(echo "$response" | python3 -c "import json,sys; d=json.load(sys.stdin); print(d.get('unified',''))" 2>/dev/null)
    if [[ -z "$unified" ]]; then
      echo "Files are identical."
    else
      printf '%s' "$unified"
    fi
  fi
}

cmd_image() {
  local image_a="" image_b="" json_mode=false output="diff_output.png"

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --json) json_mode=true; shift ;;
      -o|--output) output="$2"; shift 2 ;;
      -*) die "unknown option: $1" ;;
      *)
        if [[ -z "$image_a" ]]; then image_a="$1"
        elif [[ -z "$image_b" ]]; then image_b="$1"
        else die "too many arguments"
        fi
        shift ;;
    esac
  done

  [[ -n "$image_a" && -n "$image_b" ]] || die "usage: fastdiff image <image_a> <image_b> [--json] [-o output.png]"
  [[ -f "$image_a" ]] || die "file not found: $image_a"
  [[ -f "$image_b" ]] || die "file not found: $image_b"

  check_server

  local payload
  payload=$(python3 -c "
import json, sys, base64
a = base64.b64encode(open(sys.argv[1], 'rb').read()).decode()
b = base64.b64encode(open(sys.argv[2], 'rb').read()).decode()
print(json.dumps({
    'image_a': a,
    'image_b': b,
    'file_a': sys.argv[1],
    'file_b': sys.argv[2],
}))
" "$image_a" "$image_b")

  local response
  response=$(curl -sf -X POST "$(server_url)/image-diff" \
    -H "Content-Type: application/json" \
    -d "$payload") || die "server request failed"

  if $json_mode; then
    # Remove diff_image field from output (too large for terminal)
    echo "$response" | python3 -c "
import json, sys
d = json.load(sys.stdin)
d.pop('diff_image', None)
print(json.dumps(d, indent=2))
"
  else
    python3 -c "
import json, sys, base64
d = json.load(sys.stdin)
dp = d.get('diff_pixels', 0)
tp = d.get('total_pixels', 1)
r = float(d.get('diff_ratio', 0))
print(f'Diff ratio: {r*100:.2f}% ({dp} / {tp} pixels)')
if dp == 0:
    print('Images are identical.')
else:
    img = d.get('diff_image', '')
    if img:
        with open(sys.argv[1], 'wb') as f:
            f.write(base64.b64decode(img))
        print(f'Diff image saved to: {sys.argv[1]}')
" "$output" <<< "$response"
  fi
}

cmd_open() {
  [[ $# -ge 2 ]] || die "usage: fastdiff open <file_a> <file_b>"
  [[ -f "$1" ]] || die "file not found: $1"
  [[ -f "$2" ]] || die "file not found: $2"
  local abs_a abs_b
  abs_a=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
  abs_b=$(cd "$(dirname "$2")" && pwd)/$(basename "$2")
  open -a FastDiff --args open "$abs_a" "$abs_b"
}

show_help() {
  cat <<'EOF'
FastDiff CLI — compare text, files, and images

Requires FastDiff.app with CLI Server enabled (Settings > CLI).

Usage:
  fastdiff diff  <file_a> <file_b> [--json] [-c N]    Compare two text files
  fastdiff image <image_a> <image_b> [--json] [-o out] Compare two images
  fastdiff open  <file_a> <file_b>                     Open files in GUI

Options:
  --json          Output structured JSON (for AI agents)
  -c, --context N Number of context lines (default: 3)
  -o, --output F  Diff image output path (default: diff_output.png)
  -h, --help      Show this help

Environment:
  FASTDIFF_PORT   Server port (default: 19960, must match app settings)

Examples:
  fastdiff diff old.json new.json
  fastdiff diff old.json new.json --json
  fastdiff image before.png after.png --json
  FASTDIFF_PORT=9000 fastdiff diff a.txt b.txt
EOF
}

# Main
case "${1:-}" in
  diff)   shift; cmd_diff "$@" ;;
  image)  shift; cmd_image "$@" ;;
  open)   shift; cmd_open "$@" ;;
  -h|--help|help) show_help ;;
  "")     show_help ;;
  *)      die "unknown command: $1. Run 'fastdiff --help' for usage." ;;
esac
