#!/bin/zsh
# Draws the 3D artwork beside the page titles (Sources/MojoPulse/Window/HaloArt.swift).
# Once: swiftc -O rt.swift -o rt; mkdir -p raw out
# Then: ./ship.sh ../../Resources/Art    (needs Python with Pillow)
# Every small picture the app ships: 8 battery levels, calm and warning, plus AI and Thermal.
B=0.46,0.32,6.5,30,0,0.03; I=0.0,0.36,6.9,27,0,0; T=-0.50,0.22,7.1,27,0,0; J=(); D=900,600,40
for l in 0 1; do N=(dark light); n=${N[$((l+1))]}
for c in 1 2 3 4 5 6 7 8; do v=$(printf %.4f $((c/8.0))); J+=(battery-calm-$c-$n,0,$l,0,$v,$D,$B battery-watch-$c-$n,0,$l,1,$v,$D,$B); done
J+=(battery-serious-1-$n,0,$l,2,0.125,$D,$B battery-off-$n,0,$l,3,0,$D,$B)
for k in 0 1 2 3; do K=(calm watch serious off); t=${K[$((k+1))]}; J+=(ai-$t-$n,1,$l,$k,0,$D,$I thermal-$t-$n,2,$l,$k,0,$D,$T); done; done
./rt $J | awk '{s+=$5} END {print NR,s}'; python3 post.py 0.36 $J
python3 - "$1" $J <<'P'
import sys,os
from PIL import Image
d=sys.argv[1]; os.makedirs(d,exist_ok=True); t=0
for j in sys.argv[2:]:
    n=j.split(',')[0]; im=Image.open(f'out/{n}.png'); p=f'{d}/{n}.webp'; im.save(p,quality=82,method=6,alpha_quality=90); t+=os.path.getsize(p)
print(len(sys.argv)-2,im.size,t//1024,'KB')
P
