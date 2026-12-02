# Střed „inkoustu“ (světlé / žluté pixely) v každém prvku proti středu prvku, v CSS px: python ink.py out
import sys, json
from PIL import Image
o = sys.argv[1]; im = Image.open(o + '_full.png').convert('RGB'); k = im.width / 390
for e in json.load(open(o + '_rects.json', encoding='utf-8')):
    x0, y0, x1, y1 = [int(round(v * k)) for v in (e['x'] + 3, e['y'] + 3, e['x'] + e['w'] - 3, e['y'] + e['h'] - 3)]
    xs = []; ys = []
    for y in range(y0, y1):
        for x in range(x0, x1):
            r, g, b = im.getpixel((x, y))
            if max(r, g) > 150 and b < r + 30: xs.append(x); ys.append(y)
    if not xs: print(e['n'][:14].ljust(14), 'bez inkoustu'); continue
    cx = (min(xs) + max(xs)) / 2 / k - (e['x'] + e['w'] / 2); cy = (min(ys) + max(ys)) / 2 / k - (e['y'] + e['h'] / 2)
    print(e['n'][:14].ljust(14), 'dx %+.2f  dy %+.2f  x0 %.1f' % (cx, cy, min(xs) / k))
