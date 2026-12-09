"""Logo concepts for the renamed app. Run: python3 make_logos.py  (needs Pillow, macOS Thai fonts)."""
import math
from PIL import Image, ImageDraw, ImageFont, ImageFilter

S = 2048  # supersampled canvas; downsampled to 1024


def squircle_mask(size, n=4.0):
    m = Image.new("L", (size, size), 0)
    px = m.load()
    r = size / 2
    for y in range(size):
        dy = abs((y + 0.5 - r) / r)
        # solve |x|^n = 1 - |y|^n  -> analytic span per row
        v = 1 - dy ** n
        if v <= 0:
            continue
        half = v ** (1 / n) * r
        for x in range(max(0, int(r - half)), min(size, int(r + half) + 1)):
            px[x, y] = 255
    return m


def finish(img, name):
    mask = squircle_mask(S).filter(ImageFilter.GaussianBlur(1.2))
    out = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    out.paste(img, (0, 0), mask)
    out = out.resize((1024, 1024), Image.LANCZOS)
    out.save(name)
    return out


def rr(d, box, radius, fill):
    d.rounded_rectangle(box, radius=radius, fill=fill)


# A: "Pood" (พูด) — speech bubble with sound bars
def logo_a():
    img = Image.new("RGB", (S, S), "#23245C")
    d = ImageDraw.Draw(img)
    # bubble
    bx0, by0, bx1, by1 = 400, 480, 1648, 1440
    rr(d, (bx0, by0, bx1, by1), 330, "#FF8A5B")
    d.polygon([(700, 1380), (560, 1700), (980, 1400)], fill="#FF8A5B")
    # bars
    heights = [260, 520, 760, 520, 260]
    w, gap = 118, 64
    total = len(heights) * w + (len(heights) - 1) * gap
    x = (S - total) / 2
    cy = (by0 + by1) / 2
    for h in heights:
        rr(d, (x, cy - h / 2, x + w, cy + h / 2), 59, "#FFF6EC")
        x += w + gap
    return img


# B: "Kham" (คำ) — voice becomes text: sound bars turn into text lines
def logo_b():
    img = Image.new("RGB", (S, S), "#0E7C6B")
    d = ImageDraw.Draw(img)
    cy = S // 2
    x = 330
    for h in (240, 480, 340, 160):
        rr(d, (x, cy - h / 2, x + 96, cy + h / 2), 48, "#FFD166")
        x += 96 + 52
    tx = 1010
    for i, (ln, dy) in enumerate(((620, -190), (620, 0), (380, 190))):
        rr(d, (tx, cy + dy - 48, tx + ln, cy + dy + 48), 48, "#F7FFF9")
    return img


# C: "Siang" (เสียง) — a bold microphone
def logo_c():
    img = Image.new("RGB", (S, S), "#FF6B3D")
    d = ImageDraw.Draw(img)
    c = "#FFF3E6"
    cx = S // 2
    rr(d, (cx - 200, 430, cx + 200, 1130), 200, c)
    d.arc((cx - 340, 640, cx + 340, 1320), 0, 180, fill=c, width=84)
    d.rectangle((cx - 42, 1300, cx + 42, 1500), fill=c)
    rr(d, (cx - 230, 1470, cx + 230, 1554), 42, c)
    return img


if __name__ == "__main__":
    names = {"A-pood": logo_a, "B-kham": logo_b, "C-siang": logo_c}
    tiles = []
    for key, fn in names.items():
        tiles.append(finish(fn(), f"concept-{key}.png"))

    sheet = Image.new("RGB", (3 * 1024 + 4 * 80, 1024 + 160), "#F4F2EA")
    for i, t in enumerate(tiles):
        sheet.paste(t, (80 + i * (1024 + 80), 80), t)
    sheet.save("concepts.png")
