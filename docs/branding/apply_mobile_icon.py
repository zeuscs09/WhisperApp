"""Write the chosen logo (concept B) into the Android mipmaps and the iOS AppIcon. Run from repo root or here."""
import pathlib
from PIL import Image
import make_logos as m

root = pathlib.Path(__file__).resolve().parents[2]
full = m.logo_b().resize((1024, 1024), Image.LANCZOS)          # full-bleed square: iOS applies its own mask
full.save(root / "ios/App/Assets.xcassets/AppIcon.appiconset/icon-1024.png")
shaped = Image.open(pathlib.Path(__file__).parent / "concept-B-kham.png")  # squircle, transparent corners
for d, px in {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}.items():
    shaped.resize((px, px), Image.LANCZOS).save(root / f"android/app/src/main/res/mipmap-{d}/ic_launcher.png")
print("done")
