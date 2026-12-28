#!/bin/bash
# Stand-in for the parts of Slurm the app uses. It runs jobs on this computer. The name it is called by picks the command.
J=${PLASMA_SLURM:?}; mkdir -p "$J"
opt() { while [ $# -gt 1 ]; do [ "$1" = -j ] && echo "$2"; shift; done; }
case $(basename "$0") in
sbatch)
  for f; do :; done
  grep -q '^#SBATCH -A bad' "$f" && { echo "sbatch: error: Batch job submission failed: Invalid account or account/partition combination specified" >&2; exit 1; }
  id=$(( $(cat "$J/last" 2>/dev/null || echo 1000) + 1 )); echo $id > "$J/last"; echo PENDING > "$J/$id"; cp "$f" "$J/$id.sh"
  ( sleep ${PLASMA_WAIT:-1}; [ "$(cat "$J/$id")" = PENDING ] || exit; echo RUNNING > "$J/$id"; b=$(date +%s)
    bash "$f" > osiris.log 2>&1; r=$?; [ "$(cat "$J/$id")" = CANCELLED ] && exit
    echo $(( $(date +%s) - b )) > "$J/$id.time"; [ $r = 0 ] && echo COMPLETED > "$J/$id" || echo FAILED > "$J/$id" ) > /dev/null 2>&1 < /dev/null &
  echo "$id;perlmutter" ;;
srun) while [ "${1#-}" != "$1" ]; do shift; done; echo $$ > "$J/pid"; exec "$@" ;;
squeue) for id in $(opt "$@" | tr , ' '); do s=$(cat "$J/$id" 2>/dev/null); case $s in PENDING|RUNNING) echo "$id|$s|0" ;; esac; done ;;
sacct) for id in $(opt "$@" | tr , ' '); do [ -f "$J/$id" ] && echo "$id|$(cat "$J/$id")|$(cat "$J/$id.time" 2>/dev/null || echo 0)"; done; true ;;
scancel) echo CANCELLED > "$J/$1"; kill "$(cat "$J/pid" 2>/dev/null)" 2>/dev/null; true ;;
esac
