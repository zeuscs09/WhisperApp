"""Pim logo candidates. Run: python3 make_pim_logos.py  -> pim-A.png, pim-B.png, pim-compare.png"""
from PIL import Image, ImageDraw
import make_logos as m

S = m.S
GREEN = "#0E7C6B"
WHITE = "#FFFFFF"


# A: three sound bars, the voice turns into a text line with a cursor
def logo_a():
    img = Image.new("RGB", (S, S), GREEN)
    d = ImageDraw.Draw(img)
    cy = S // 2
    x = 360
    for h in (330, 640, 330):
        m.rr(d, (x, cy - h / 2, x + 118, cy + h / 2), 59, WHITE)
        x += 118 + 70
    # text lines (the voice, written)
    tx = 1080
    m.rr(d, (tx, cy - 150 - 59, tx + 620, cy - 150 + 59), 59, WHITE)
    m.rr(d, (tx, cy + 0 - 59, tx + 620, cy + 0 + 59), 59, WHITE)
    m.rr(d, (tx, cy + 150 - 59, tx + 360, cy + 150 + 59), 59, WHITE)
    return img


# B: a speech bubble holding a text cursor
def logo_b():
    img = Image.new("RGB", (S, S), GREEN)
    d = ImageDraw.Draw(img)
    bx0, by0, bx1, by1 = 340, 460, 1708, 1400
    m.rr(d, (bx0, by0, bx1, by1), 300, WHITE)
    d.polygon([(560, 1340), (470, 1660), (900, 1360)], fill=WHITE)
    # the cursor and one typed line
    cx = 760
    m.rr(d, (cx, 640, cx + 112, 1220), 56, GREEN)
    m.rr(d, (cx + 230, 760, cx + 230 + 560, 760 + 112), 56, GREEN)
    m.rr(d, (cx + 230, 960, cx + 230 + 360, 960 + 112), 56, GREEN)
    return img


if __name__ == "__main__":
    a = m.finish(logo_a(), "pim-A.png")
    b = m.finish(logo_b(), "pim-B.png")
    sheet = Image.new("RGB", (2 * 1024 + 3 * 80 + 300, 1024 + 160 + 200), "#F4F2EA")
    for i, t in enumerate((a, b)):
        sheet.paste(t, (80 + i * (1024 + 80), 80), t)
        for j, px in enumerate((120, 60, 29)):  # how it reads small
            small = t.resize((px, px), Image.LANCZOS)
            sheet.paste(small, (80 + i * (1024 + 80) + j * 160, 1024 + 120), small)
    sheet.save("pim-compare.png")
    print("ok")
