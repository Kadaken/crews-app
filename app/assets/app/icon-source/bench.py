"""Only the workbench idea, refined. No letters anywhere.

The first pass lost its legs at 32px, which is the size that decides whether an
icon works. Everything here is drawn heavier and checked at that size.
"""
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont
from make_icons import canvas, glow, text_layer, S, GREEN, CYAN, ORANGE, FONT

# Found from this file's own location, never written out: see make_icons.py.
APP_DIR = Path(__file__).resolve().parents[3]

def bench(d, top_y, colour, thick=22, span=(96, 416), leg=86, leg_w=26, inset=34):
    x0, x1 = span
    d.rounded_rectangle([x0, top_y, x1, top_y + thick], thick // 2, fill=colour + (255,))
    for x in (x0 + inset, x1 - inset - leg_w):
        d.rounded_rectangle([x, top_y + thick, x + leg_w, top_y + thick + leg],
                            leg_w // 3, fill=colour + (255,))

def prompt(size, colour, xy, glyph=">_"):
    return text_layer(glyph, size, colour, xy)

def a_bolder():
    """Same idea, drawn thick enough to survive."""
    img = canvas()
    img = glow(img, prompt(146, GREEN, (256, 208)), 24, 0.85)
    lay = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    bench(ImageDraw.Draw(lay), 322, CYAN)
    return glow(img, lay, 22, 0.7)

def b_on_the_bench():
    """The prompt sits ON the surface, not floating above it."""
    img = canvas()
    img = glow(img, prompt(132, GREEN, (256, 252)), 22, 0.85)
    lay = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    bench(ImageDraw.Draw(lay), 312, CYAN, thick=24, span=(84, 428), leg=94)
    return glow(img, lay, 22, 0.7)

def c_one_colour():
    """One colour throughout. Quietest, most confident."""
    img = canvas()
    img = glow(img, prompt(140, GREEN, (256, 214)), 24, 0.85)
    lay = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    bench(ImageDraw.Draw(lay), 324, GREEN)
    return glow(img, lay, 22, 0.6)

def d_caret_only():
    """No glyphs at all: a lit block on the bench. Zero letters, zero symbols."""
    img = canvas()
    cur = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    ImageDraw.Draw(cur).rounded_rectangle([222, 150, 292, 300], 10, fill=GREEN + (255,))
    img = glow(img, cur, 28, 0.9)
    lay = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    bench(ImageDraw.Draw(lay), 324, CYAN)
    return glow(img, lay, 22, 0.7)

def e_orange():
    """Your original orange on the bench, in case the colour is what you liked."""
    img = canvas()
    img = glow(img, prompt(146, ORANGE, (256, 208)), 24, 0.85)
    lay = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    bench(ImageDraw.Draw(lay), 322, ORANGE)
    return glow(img, lay, 22, 0.6)

def f_wide_bench():
    """Bench edge to edge, prompt smaller. Reads as furniture, not text."""
    img = canvas()
    img = glow(img, prompt(118, GREEN, (256, 216)), 20, 0.85)
    lay = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    bench(ImageDraw.Draw(lay), 316, CYAN, thick=26, span=(58, 454), leg=104,
          leg_w=30, inset=26)
    return glow(img, lay, 24, 0.7)

VARIANTS = [("b1-bolder", "Bolder legs", a_bolder),
            ("b2-on-bench", "Sitting on it", b_on_the_bench),
            ("b3-one-colour", "All green", c_one_colour),
            ("b4-no-glyph", "No symbols at all", d_caret_only),
            ("b5-orange", "Your orange", e_orange),
            ("b6-wide", "Wide bench", f_wide_bench)]

def sheet(items, current):
    pad, cell, gap = 34, 210, 26
    cols = len(items) + 1
    w = pad * 2 + cols * cell + (cols - 1) * gap
    sheet = Image.new("RGB", (w, pad * 2 + cell + 170), (18, 20, 26))
    d = ImageDraw.Draw(sheet)
    lab = ImageFont.truetype(FONT, 18); tiny = ImageFont.truetype(FONT, 14)
    rows = [("CURRENT", current)] + [(l, i) for _, l, i in items]
    for n, (label, img) in enumerate(rows):
        x = pad + n * (cell + gap)
        sheet.paste(img.resize((cell, cell), Image.LANCZOS).convert("RGB"), (x, pad))
        for k, sz in enumerate((48, 32, 24)):
            t = img.resize((sz, sz), Image.LANCZOS).convert("RGB")
            sheet.paste(t, (x + 24 + k * 62 + (48 - sz) // 2, pad + cell + 20 + (48 - sz) // 2))
        d.text((x + cell // 2, pad + cell + 76), "48   32   24 px", font=tiny,
               fill=(120, 132, 148), anchor="ma")
        d.text((x + cell // 2, pad + cell + 104), label, font=lab,
               fill=(234, 241, 247), anchor="ma")
    return sheet

if __name__ == "__main__":
    out = []
    for name, label, fn in VARIANTS:
        img = fn(); img.save(f"{name}.png"); out.append((name, label, img))
    cur = Image.open(APP_DIR / "assets" / "app" / "crews-icon.png").convert("RGBA")
    sheet(out, cur).save("bench-compare.png")
    print(f"{len(out)} bench variants rendered")
