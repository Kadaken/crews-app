# The app icon, and how to change it

`crews-icon.png` is generated, not hand-drawn. Do not edit the PNG.

## To change it

    cd app/assets/app/icon-source
    python3 bench.py          # renders b1..b6 and bench-compare.png

Open `bench-compare.png`. Every candidate is shown large AND at 48, 32 and 24
pixels, because that is the size that decides whether an icon works. The icon
this replaced lost its wordmark and its node graph entirely below 32px.

Pick one, then regenerate the three files that ship:

    python3 - <<'PY'
    from PIL import Image
    img = Image.open("b1-bolder.png").convert("RGBA")   # <- your pick
    img.resize((256, 256), Image.LANCZOS).save("../crews-icon.png")
    img.save("crews-icon-512.png")
    img.save("../../../windows/runner/resources/app_icon.ico",
             sizes=[(16,16),(24,24),(32,32),(48,48),(64,64),(128,128),(256,256)])
    PY

`make_icons.py` holds the shared drawing helpers and the app's real palette.

## Why this one

A workbench with a prompt on it. It says what Crews actually is: a bench where
command-line agents do work. The 2026 shorthand for AI is the four-pointed
sparkle, which is on every AI button in every product and therefore says
nothing about any of them.

Colours come from the app itself (`_green` #33FF44, `_accent` #27D7F2, `_bg`
#070C12). The previous icon was orange on purple while every screen inside the
app is phosphor green and cyan on near-black.

Expected to change. That is why the source is here.
