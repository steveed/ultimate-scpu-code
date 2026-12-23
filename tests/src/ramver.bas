10 rem ---------------------------------------
20 rem superram detection test
30 rem reads the supercpu rom version string
40 rem at $e487 (decimal 58503). per cmd's
50 rem superram documentation this field is
60 rem valid in 64 mode only. a version of
70 rem "1.40" or higher means expansion ram
80 rem (superram) is present and supported.
90 rem load without ,1 and run in 64 mode
100 rem (use go64 first on a c128).
110 rem ---------------------------------------
120 print chr$(147)
130 print "superram detection"
140 print "rom version at $e487 (64 mode only)"
150 print
160 rem force the kernal rom to be banked in
170 poke 1,peek(1) or 2
180 a=58503
190 v$=""
200 print "raw bytes:"
210 for i=0 to 3
220 b=peek(a+i)
230 c$="?":if b>=32 and b<128 then c$=chr$(b)
240 if b>=32 and b<128 then v$=v$+c$
250 print "  ";a+i;"=";b;"   ";c$
260 next i
270 print
280 print "version string: ";v$
290 r=val(v$)
300 print "numeric value:  ";r
310 print
320 if r>=1.4 then 350
330 print "result: no superram ( < 1.40 )"
340 goto 360
350 print "result: superram supported ( >= 1.40 )"
360 print
370 print "note: 64 mode only. garbage bytes"
380 print "mean not in 64 mode, or the supercpu"
390 print "rom is not banked in here."
400 end
