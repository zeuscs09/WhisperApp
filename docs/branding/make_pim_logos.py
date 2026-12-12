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


def _bubble(d):
    # body centred on the tile; short asymmetric tail at the bottom-left
    bx0, by0, bx1, by1 = 300, 420, 1748, 1360
    m.rr(d, (bx0, by0, bx1, by1), 320, WHITE)
    d.polygon([(560, 1300), (500, 1560), (860, 1330)], fill=WHITE)
    return bx0, by0, bx1, by1


# B2: bubble whose content is voice -> text: three sound bars, then two text lines
def logo_b2():
    img = Image.new("RGB", (S, S), GREEN)
    d = ImageDraw.Draw(img)
    _bubble(d)
    cy = 890
    x = 520
    for h in (250, 470, 250):
        m.rr(d, (x, cy - h / 2, x + 104, cy + h / 2), 52, GREEN)
        x += 104 + 62
    tx = 1010
    m.rr(d, (tx, cy - 110 - 52, tx + 520, cy - 110 + 52), 52, GREEN)
    m.rr(d, (tx, cy + 110 - 52, tx + 330, cy + 110 + 52), 52, GREEN)
    return img


# B3: the plain bubble, fixed as the personas asked: centred, shorter tail, thicker strokes,
# a taller caret. No voice cue (to test whether the cue matters).
def logo_b3():
    img = Image.new("RGB", (S, S), GREEN)
    d = ImageDraw.Draw(img)
    _bubble(d)
    cy = 890
    m.rr(d, (560, cy - 280, 560 + 124, cy + 280), 62, GREEN)
    tx = 820
    m.rr(d, (tx, cy - 110 - 62, tx + 700, cy - 110 + 62), 62, GREEN)
    m.rr(d, (tx, cy + 110 - 62, tx + 440, cy + 110 + 62), 62, GREEN)
    return img


# B4: B2 simplified for 29 px as the round-2 reviews asked: bolder, fewer shapes
# (thicker/taller bars, one text line), bubble ~6% smaller and a touch lower.
def logo_b4():
    img = Image.new("RGB", (S, S), GREEN)
    d = ImageDraw.Draw(img)
    bx0, by0, bx1, by1 = 330, 470, 1718, 1370
    m.rr(d, (bx0, by0, bx1, by1), 310, WHITE)
    d.polygon([(560, 1310), (505, 1550), (860, 1340)], fill=WHITE)
    cy = 920
    x = 520
    for h in (300, 560, 300):
        m.rr(d, (x, cy - h / 2, x + 132, cy + h / 2), 66, GREEN)
        x += 132 + 66
    m.rr(d, (1090, cy - 66, 1090 + 470, cy + 66), 66, GREEN)
    return img


if __name__ == "__main__":
    variants = [("A", logo_a), ("B", logo_b), ("B2", logo_b2), ("B3", logo_b3), ("B4", logo_b4)]
    tiles = [m.finish(fn(), f"pim-{k}.png") for k, fn in variants]
    W = len(tiles) * 1024 + (len(tiles) + 1) * 80
    sheet = Image.new("RGB", (W, 1024 + 160 + 200), "#F4F2EA")
    for i, t in enumerate(tiles):
        x0 = 80 + i * (1024 + 80)
        sheet.paste(t, (x0, 80), t)
        for j, px in enumerate((120, 60, 29)):
            small = t.resize((px, px), Image.LANCZOS)
            sheet.paste(small, (x0 + j * 160, 1024 + 120), small)
    sheet.save("pim-compare.png")
    print("ok")
