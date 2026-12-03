#!/usr/bin/env bash
set -euo pipefail

DISK_T=80 CPU_T=90 MEM_T=85
JSON=0
LOG_FILE="health_log.txt"
MAX_LOG_BYTES=$((5*1024*1024))

usage() { cat <<EOF
Usage: $0 [--json] [--disk N] [--cpu N] [--mem N] [--log FILE] [--help]
  --json       Emit JSON only (also appended to log)
  --disk N     Disk usage threshold %% (default $DISK_T)
  --cpu N      CPU usage threshold %% (default $CPU_T)
  --mem N      Memory usage threshold %% (default $MEM_T)
  --log FILE   Log file (default $LOG_FILE)
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --json) JSON=1; shift ;;
    --disk) DISK_T="$2"; shift 2 ;;
    --cpu)  CPU_T="$2";  shift 2 ;;
    --mem)  MEM_T="$2";  shift 2 ;;
    --log)  LOG_FILE="$2"; shift 2 ;;
    --help) usage; exit 0 ;;
    *) echo "unknown arg $1" >&2; usage; exit 2 ;;
  esac
done

cpu_usage() {
  if [ -r /proc/stat ]; then
    awk '/^cpu / {print 100 - ($5*100)/($2+$3+$4+$5+$6+$7+$8)}' /proc/stat | head -1
  else
    top -l 1 -n 0 | awk '/CPU usage/ {gsub("%","",$3); gsub("%","",$5); print $3 + $5}'
  fi
}

mem_usage() {
  if command -v free >/dev/null 2>&1; then
    free -m | awk '/^Mem:/ {printf "%.1f", $3*100/$2}'
  else
    memory_pressure | awk '/System-wide memory free percentage/ {gsub("%","",$5); print 100-$5}' || echo 0
  fi
}

load_avg() {
  if [ -r /proc/loadavg ]; then
    awk '{print $1" "$2" "$3}' /proc/loadavg
  else
    sysctl -n vm.loadavg | awk '{print $2" "$3" "$4}'
  fi
}

file_size() {
  if stat -c%s "$1" >/dev/null 2>&1; then
    stat -c%s "$1"
  else
    stat -f%z "$1"
  fi
}

top5_mem() {
  if [ "$(uname)" = "Darwin" ]; then
    ps -Ao pmem=,comm= | sort -k1 -nr | head -5 | awk '{printf "%s(%s%%) ", $2, $1}'
  else
    ps -eo pmem=,comm= --sort=-pmem | head -5 | awk '{printf "%s(%s%%) ", $2, $1}'
  fi
}

exit_code=0
warnings=()

cpu=$(cpu_usage 2>/dev/null || echo 0)
mem=$(mem_usage 2>/dev/null || echo 0)
cpu_int=$(printf '%.0f' "${cpu:-0}")
mem_int=$(printf '%.0f' "${mem:-0}")

disks=()
while IFS= read -r line; do
  disks+=("$line")
done < <(df -P | awk 'NR>1 && $1 !~ /tmpfs|devtmpfs|overlay/ {print $6"="$5}')

if [ "$cpu_int" -ge "$CPU_T" ]; then
  warnings+=("CPU ${cpu}% >= ${CPU_T}%")
  exit_code=1
fi
if [ "$mem_int" -ge "$MEM_T" ]; then
  warnings+=("MEM ${mem}% >= ${MEM_T}%")
  exit_code=1
fi
for d in "${disks[@]}"; do
  pct="${d#*=}"; pct="${pct%\%}"
  if [ "$pct" -ge "$DISK_T" ]; then
    warnings+=("DISK ${d%%=*} ${pct}% >= ${DISK_T}%")
    exit_code=1
  fi
done
if [ "$exit_code" -eq 1 ] && [ "${#warnings[@]}" -gt 2 ]; then
  exit_code=2
fi

top5=$(top5_mem)
ts=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
disks_json=""
if [ "${#disks[@]}" -gt 0 ]; then
  disks_json=$(printf '"%s",' "${disks[@]}")
  disks_json="[${disks_json%,}]"
else
  disks_json="[]"
fi

if [[ $JSON -eq 1 ]]; then
  entry=$(printf '{"ts":"%s","cpu":%s,"mem":%s,"load":"%s","disks":%s,"top_mem":"%s","warnings":%d,"exit":%d}' \
    "$ts" "$cpu" "$mem" "$(load_avg)" "$disks_json" "$top5" "${#warnings[@]}" "$exit_code")
else
  entry="[$ts] cpu=${cpu}% mem=${mem}% load=$(load_avg) warnings=${#warnings[@]} exit=$exit_code"
fi

for w in "${warnings[@]:-}"; do [ -n "$w" ] && echo "[WARNING] $w" >&2; done
echo "$entry"
echo "$entry" >> "$LOG_FILE"

if [ -f "$LOG_FILE" ] && [ "$(file_size "$LOG_FILE")" -gt "$MAX_LOG_BYTES" ]; then
  mv "$LOG_FILE" "${LOG_FILE}.1"
fi

exit $exit_code