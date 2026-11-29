#!/usr/bin/env python3
"""Draw Crews icon candidates at real sizes, using the app's own palette and font.

Every option is rendered large AND at 32px, because an icon that only works big
is not an icon. The current one loses "NATIVE" and its node graph completely at
taskbar size, which is half of why it reads as noisy.
"""
from PIL import Image, ImageDraw, ImageFilter, ImageFont
from pathlib import Path

OUT = Path(__file__).parent
# Found from this file's own location rather than written out: a path naming
# one person's home directory does not exist on anybody else's machine, and the
# release verifier refuses to publish source containing one.
APP_DIR = Path(__file__).resolve().parents[3]
FONT = str(APP_DIR / "fonts" / "JetBrainsMono-Bold.ttf")

# The app's real palette, so the icon and the product finally match. The icon in
# use today is orange on purple while every screen in the app is phosphor green
# and cyan on near-black.
BG = (7, 12, 18)
GREEN = (51, 255, 68)
CYAN = (39, 215, 242)
ORANGE = (255, 138, 42)
TEXT = (234, 241, 247)
PURPLE_A, PURPLE_B = (58, 26, 74), (26, 16, 44)

S = 512  # master size
R = 112  # corner radius


def canvas(top=BG, bottom=None):
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    plate = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(plate)
    if bottom:
        for y in range(S):
            t = y / S
            c = tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3))
            d.line([(0, y), (S, y)], fill=c + (255,))
        mask = Image.new("L", (S, S), 0)
        ImageDraw.Draw(mask).rounded_rectangle([0, 0, S - 1, S - 1], R, fill=255)
        plate.putalpha(mask)
    else:
        d.rounded_rectangle([0, 0, S - 1, S - 1], R, fill=top + (255,))
    img.alpha_composite(plate)
    return img


def glow(img, layer, radius=26, strength=1.0):
    """Bloom a layer under itself. This is what sells the CRT look."""
    b = layer.filter(ImageFilter.GaussianBlur(radius))
    if strength != 1.0:
        a = b.split()[3].point(lambda v: int(v * strength))
        b.putalpha(a)
    img.alpha_composite(b)
    img.alpha_composite(layer)
    return img


def text_layer(msg, size, colour, xy, anchor="mm"):
    layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    ImageDraw.Draw(layer).text(xy, msg, font=ImageFont.truetype(FONT, size),
                               fill=colour + (255,), anchor=anchor)
    return layer


def frame_layer(colour, box, width=10, radius=44):
    layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    ImageDraw.Draw(layer).rounded_rectangle(box, radius, outline=colour + (255,), width=width)
    return layer


# ---------------------------------------------------------------- candidates

def stripped_green():
    """The current idea with the clutter removed, in the app's own colours."""
    img = canvas()
    img = glow(img, frame_layer(GREEN, [64, 96, 448, 372]), 22, 0.55)
    img = glow(img, text_layer("AW", 170, GREEN, (256, 232)), 20, 0.8)
    img = glow(img, text_layer(">", 54, GREEN, (100, 140), "lm"), 14, 0.6)
    return img


def stripped_original():
    """Same simplification, keeping the orange and purple you already had."""
    img = canvas(PURPLE_A, PURPLE_B)
    img = glow(img, frame_layer(ORANGE, [64, 96, 448, 372]), 22, 0.55)
    img = glow(img, text_layer("AW", 170, ORANGE, (256, 232)), 20, 0.8)
    img = glow(img, text_layer(">", 54, ORANGE, (100, 140), "lm"), 14, 0.6)
    return img


def prompt_only():
    """One idea, as big as it will go."""
    img = canvas()
    img = glow(img, text_layer(">", 260, GREEN, (206, 250)), 30, 0.9)
    bar = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    ImageDraw.Draw(bar).rounded_rectangle([300, 150, 372, 350], 8, fill=GREEN + (255,))
    img = glow(img, bar, 26, 0.9)
    return img


def monogram_cyan():
    """No frame at all. The letters ARE the mark."""
    img = canvas()
    img = glow(img, text_layer("AW", 240, CYAN, (256, 262)), 34, 0.85)
    return img


def kadaken_family():
    """One shape for the whole house, one letter per app."""
    img = canvas()
    ring = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    ImageDraw.Draw(ring).rounded_rectangle([76, 76, 436, 436], 96, outline=CYAN + (255,), width=14)
    img = glow(img, ring, 24, 0.6)
    img = glow(img, text_layer("A", 210, CYAN, (256, 262)), 26, 0.85)
    return img


def caret_bench():
    """A prompt sitting on a bench: the workbench, in one stroke."""
    img = canvas()
    img = glow(img, text_layer(">_", 150, GREEN, (256, 216)), 24, 0.85)
    bench = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(bench)
    d.rounded_rectangle([104, 330, 408, 348], 9, fill=CYAN + (255,))
    for x in (128, 368):
        d.rounded_rectangle([x, 348, x + 18, 410], 6, fill=CYAN + (255,))
    img = glow(img, bench, 20, 0.6)
    return img


CANDIDATES = [
    ("1-stripped-green", "Stripped back, app colours", stripped_green),
    ("2-stripped-original", "Stripped back, your orange", stripped_original),
    ("3-prompt", "Prompt only", prompt_only),
    ("4-monogram", "AW monogram, no frame", monogram_cyan),
    ("5-kadaken", "Kadaken family shape", kadaken_family),
    ("6-caret-bench", "Prompt on a workbench", caret_bench),
]


def contact_sheet(rendered, current):
    """Every option, big and at 32px, side by side with what you have today."""
    pad, cell, gap = 34, 200, 26
    cols = len(rendered) + 1
    w = pad * 2 + cols * cell + (cols - 1) * gap
    h = pad * 2 + cell + 150
    sheet = Image.new("RGB", (w, h), (18, 20, 26))
    d = ImageDraw.Draw(sheet)
    small = ImageFont.truetype(FONT, 17)
    tiny = ImageFont.truetype(FONT, 14)

    items = [("CURRENT", current)] + [(label, img) for _, label, img in rendered]
    for i, (label, img) in enumerate(items):
        x = pad + i * (cell + gap)
        sheet.paste(img.resize((cell, cell), Image.LANCZOS).convert("RGB"), (x, pad))
        # the size that actually matters
        t = img.resize((32, 32), Image.LANCZOS).convert("RGB")
        sheet.paste(t, (x + cell // 2 - 16, pad + cell + 16))
        d.text((x + cell // 2, pad + cell + 62), "at 32px", font=tiny,
               fill=(120, 132, 148), anchor="ma")
        for j, line in enumerate(label.split(", ")):
            d.text((x + cell // 2, pad + cell + 86 + j * 22), line, font=small,
                   fill=(234, 241, 247), anchor="ma")
    return sheet


if __name__ == "__main__":
    rendered = []
    for name, label, fn in CANDIDATES:
        img = fn()
        img.save(OUT / f"{name}.png")
        rendered.append((name, label, img))
    cur = Image.open(APP_DIR / "assets" / "app" / "crews-icon.png").convert("RGBA")
    contact_sheet(rendered, cur).save(OUT / "compare.png")
    print(f"wrote {len(rendered)} candidates + compare.png")
