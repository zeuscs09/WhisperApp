"""Write the chosen logo (Pim B4) into the Android launcher icons (legacy PNGs + adaptive/monochrome
vectors) and the iOS AppIcon. Run: python3 apply_mobile_icon.py  (from docs/branding)."""
import pathlib
from PIL import Image
import make_pim_logos as p

root = pathlib.Path(__file__).resolve().parents[2]
here = pathlib.Path(__file__).parent

# iOS: full-bleed square (iOS applies its own mask)
p.logo_b4().resize((1024, 1024), Image.LANCZOS).save(root / "ios/App/Assets.xcassets/AppIcon.appiconset/icon-1024.png")

# Android legacy launcher PNGs (squircle, transparent corners)
shaped = Image.open(here / "pim-B4.png")
for d, px in {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}.items():
    shaped.resize((px, px), Image.LANCZOS).save(root / f"android/app/src/main/res/mipmap-{d}/ic_launcher.png")

# Android adaptive icon: 108 dp viewport, mark scaled to ~56 dp wide to stay inside the safe zone.
K = 56 / 1388.0
def X(x): return round(54 + (x - 1024) * K, 2)
def Y(y): return round(54 + (y - 1010) * K, 2)
def R(r): return round(r * K, 2)

def capsule_or_rr(x0, y0, x1, y1, r):
    X0, Y0, X1, Y1, rr = X(x0), Y(y0), X(x1), Y(y1), R(r)
    return (f"M{X0 + rr},{Y0}H{X1 - rr}A{rr},{rr} 0 0 1 {X1},{Y0 + rr}V{Y1 - rr}"
            f"A{rr},{rr} 0 0 1 {X1 - rr},{Y1}H{X0 + rr}A{rr},{rr} 0 0 1 {X0},{Y1 - rr}"
            f"V{Y0 + rr}A{rr},{rr} 0 0 1 {X0 + rr},{Y0}z")

body = capsule_or_rr(330, 470, 1718, 1370, 310)
tail = f"M{X(560)},{Y(1310)}L{X(505)},{Y(1550)}L{X(860)},{Y(1340)}z"
cy = 920
holes = []
x = 520
for h in (300, 560, 300):
    holes.append(capsule_or_rr(x, cy - h / 2, x + 132, cy + h / 2, 66))
    x += 132 + 66
holes.append(capsule_or_rr(1090, cy - 66, 1090 + 470, cy + 66, 66))

HEAD = ('<?xml version="1.0" encoding="utf-8"?>\n'
        '<vector xmlns:android="http://schemas.android.com/apk/res/android"\n'
        '    android:width="108dp" android:height="108dp" android:viewportWidth="108" android:viewportHeight="108">\n')
res = root / "android/app/src/main/res"
(res / "drawable").mkdir(exist_ok=True)

fg = HEAD + f'    <path android:fillColor="#FFFFFF" android:pathData="{body}" />\n'
fg += f'    <path android:fillColor="#FFFFFF" android:pathData="{tail}" />\n'
for h in holes:
    fg += f'    <path android:fillColor="#0E7C6B" android:pathData="{h}" />\n'
(res / "drawable/ic_launcher_foreground.xml").write_text(fg + "</vector>\n")

# Monochrome (themed icons): the holes must be real holes, so body + holes share one even-odd path
mono = HEAD + f'    <path android:fillColor="#000000" android:fillType="evenOdd" android:pathData="{body}{"".join(holes)}" />\n'
mono += f'    <path android:fillColor="#000000" android:pathData="{tail}" />\n'
(res / "drawable/ic_launcher_monochrome.xml").write_text(mono + "</vector>\n")

(res / "mipmap-anydpi-v26").mkdir(exist_ok=True)
(res / "mipmap-anydpi-v26/ic_launcher.xml").write_text(
    '<?xml version="1.0" encoding="utf-8"?>\n'
    '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
    '    <background android:drawable="@color/ic_launcher_background" />\n'
    '    <foreground android:drawable="@drawable/ic_launcher_foreground" />\n'
    '    <monochrome android:drawable="@drawable/ic_launcher_monochrome" />\n'
    '</adaptive-icon>\n')
print("done")
