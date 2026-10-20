#!/usr/bin/env python3
"""Makes the launch screen's wordmark (owner, 20 Oct): the icon's AGAIN, A in
white and GAIN in red, alone and trimmed, shown centred on black while the
app starts. Made from assets/icon/app_icon_ios_dark.png (the wordmark on
transparent, from tool/art/app_icon_neon.py).

    python3 -m venv /tmp/iconenv && /tmp/iconenv/bin/pip install pillow
    /tmp/iconenv/bin/python tool/art/launch_image.py

writes ios/Runner/Assets.xcassets/LaunchImage.imageset/LaunchImage{,@2x,@3x}.png
and android/app/src/main/res/drawable-*/launch_mark.png, WIDTH points (dp)
wide. The iOS storyboard centres it at that size; Android's
launch_background.xml centres the bitmap. Android 12 and later draw their
own splash from the launcher icon instead.
"""
import os

from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SOURCE = os.path.join(ROOT, 'assets', 'icon', 'app_icon_ios_dark.png')
IOS = os.path.join(ROOT, 'ios', 'Runner', 'Assets.xcassets', 'LaunchImage.imageset')
ANDROID = os.path.join(ROOT, 'android', 'app', 'src', 'main', 'res')
WIDTH = 200  # points / dp

ANDROID_SCALES = {'mdpi': 1, 'hdpi': 1.5, 'xhdpi': 2, 'xxhdpi': 3, 'xxxhdpi': 4}


def main():
    mark = Image.open(SOURCE).convert('RGBA')
    mark = mark.crop(mark.getchannel('A').point(lambda a: 255 if a > 8 else 0).getbbox())
    ratio = mark.height / mark.width

    def at(scale):
        w = round(WIDTH * scale)
        return mark.resize((w, round(w * ratio)), Image.LANCZOS)

    for scale, suffix in [(1, ''), (2, '@2x'), (3, '@3x')]:
        at(scale).save(os.path.join(IOS, f'LaunchImage{suffix}.png'), optimize=True)
    for folder, scale in ANDROID_SCALES.items():
        out = os.path.join(ANDROID, f'drawable-{folder}')
        os.makedirs(out, exist_ok=True)
        at(scale).save(os.path.join(out, 'launch_mark.png'), optimize=True)
    print(f'launch mark: {WIDTH} x {round(WIDTH * ratio)} pt')


if __name__ == '__main__':
    main()
