10 rem ---------------------------------------
20 rem scpu128 basic speed benchmark
30 rem basic 2.0 keywords only, so this runs in
40 rem c64 mode and in c128 mode both.
50 rem load with  load"basicbench",8  (no ,1)
60 rem so it relocates to whichever basic start
70 rem the machine is using.
80 rem run/stop aborts.
90 rem ---------------------------------------
100 print chr$(147)
110 print "scpu128 - basic speed benchmark"
120 print
130 print "1 = 1 mhz    2 = 20 mhz"
140 input "speed";s
150 if s=1 then poke 53370,0
160 if s=2 then poke 53371,0
170 print
180 print "empty loop, 10000 iterations..."
190 t=ti
200 for i=1 to 10000
210 next i
220 e1=ti-t
230 print "  loop      ";e1;"jiffies"
240 print
250 print "float mult, 2000 iterations..."
260 t=ti
270 for i=1 to 2000
280 x=i*1.234567
290 next i
300 e2=ti-t
310 print "  float     ";e2;"jiffies"
320 print
330 print "string build, 500 iterations..."
340 t=ti
350 a$=""
360 for i=1 to 500
370 a$=a$+"x"
380 if len(a$)>200 then a$=""
390 next i
400 e3=ti-t
410 print "  string    ";e3;"jiffies"
420 print
430 print "total       ";e1+e2+e3;"jiffies"
440 print "            ";(e1+e2+e3)/60;"seconds"
450 print
460 rem leave the machine at 1 mhz
470 poke 53370,0
480 print "back to 1 mhz. press a key."
490 get k$: if k$="" then 490
500 end
