# sums the second column, & counts each first
{ n[$1]++; s += $2 }
END { for (k in n) print k, n[k]; print "sum", s }
