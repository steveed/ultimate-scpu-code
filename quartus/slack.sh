#!/bin/sh
# Worst Slow-85C setup slack across ALL clocks.
#
# Three traps this has to survive, all hit for real:
#  1. The heading string also appears in the table of contents, so anchor on
#     the "; " form that only the real table heading has.
#  2. The table has THREE border lines: after the heading, after the column
#     header, and at the end. Data rows sit between the 2nd and 3rd, so an
#     exit-on-first-border rule quits before reading anything.
#  3. Do NOT filter on clock name. Reporting only clk[...] would hide a
#     failing ref_clock; any clock with negative slack is a failure.
awk -F';' '
  /^; Slow 1200mV 85C Model Setup Summary/ { inblk=1; nb=0; next }
  inblk && /^\+-/ { nb++; if (nb>=3) exit; next }
  inblk && nb==2 && /^;/ { gsub(/[[:space:]]/,"",$3); if ($3 != "") print $3 }
' "$1" | sort -g | head -1
