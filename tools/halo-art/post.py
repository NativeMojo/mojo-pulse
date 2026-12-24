import sys
from PIL import Image
sc=float(sys.argv[1])
for j in sys.argv[2:]:
    x=j.split(','); w,h=int(x[5]),int(x[6]); im=Image.frombytes('RGBA',(w,h),open(f'raw/{x[0]}.rgba','rb').read())
    if sc!=1: im=im.convert('RGBa').resize((round(w*sc),round(h*sc)),Image.LANCZOS).convert('RGBA')
    im.save(f'out/{x[0]}.png')
