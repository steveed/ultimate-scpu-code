#!/bin/sh
# Seed sweep for ultimate-scpu128.
#
# Hardening, each item from a real failure:
#  - the sta.rpt is DELETED before every build, so a stale report can never
#    be read as this build's result (that once produced eight identical
#    "timing failures" that were really one syntax error);
#  - every per-seed report is KEPT as sta-seed<N>.rpt, so a parser bug can be
#    corrected and the results re-derived WITHOUT rebuilding;
#  - an empty slack reading is reported as PARSE FAILURE, never as a pass;
#  - seed 6 is run first as a control: it is known to fail at -0.573, so if
#    the sweep does not reproduce that, the sweep itself is not measuring.
BEST=""; BESTSLACK=""
mkdir -p logs
for S in "$@"; do
  sed -i "s/^set_global_assignment -name SEED .*/set_global_assignment -name SEED $S/" ultimate-scpu128.qsf
  rm -f output_files/ultimate-scpu128.sta.rpt output_files/ultimate-scpu128.sof
  LOG=logs/sweep-seed$S.log
  make scpu128 > "$LOG" 2>&1
  if grep -qa "^Error" "$LOG"; then
    echo "seed $S: COMPILE ERROR -> $(grep -am1 '^Error' "$LOG")"
    # An error on the FIRST seed means the environment is broken, not the
    # seed - e.g. a killed sweep leaving orphan quartus_sh/quartus_map
    # processes contending on the project. Grinding through nine more
    # builds cannot help, so stop and say so.
    if [ "$S" = "$1" ]; then
      echo "=== ABORTING: control seed failed to compile. Environment problem,"
      echo "=== not a timing problem. Check for orphan Quartus processes."
      exit 1
    fi
    continue
  fi
  if [ ! -f output_files/ultimate-scpu128.sta.rpt ]; then
    echo "seed $S: NO TIMING REPORT (build did not reach STA)"; continue
  fi
  cp output_files/ultimate-scpu128.sta.rpt "output_files/sta-seed$S.rpt"
  W=$(./slack.sh output_files/ultimate-scpu128.sta.rpt)
  if [ -z "$W" ]; then
    echo "seed $S: PARSE FAILURE - report kept as output_files/sta-seed$S.rpt"; continue
  fi
  case "$W" in
    -*) echo "seed $S: FAIL  worst setup slack $W" ;;
     *) echo "seed $S: PASS  worst setup slack $W"
        cp output_files/ultimate-scpu128.sof "output_files/pass-seed$S.sof"
        if [ -z "$BESTSLACK" ]; then BEST=$S; BESTSLACK=$W; fi ;;
  esac
done
echo "=== first passing seed: ${BEST:-NONE} (slack ${BESTSLACK:-n/a}) ==="
