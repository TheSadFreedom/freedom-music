from pathlib import Path

from PIL import Image

src = Path(r'd:\Projects\MyProjects\freedom-music\apps\windows\assets\app_icon_source.png')
android_res = Path(r'd:\Projects\MyProjects\freedom-music\apps\android\android\app\src\main\res')
android_assets = Path(r'd:\Projects\MyProjects\freedom-music\apps\android\assets')

im = Image.open(src).convert('RGBA')
# Fill transparent corners with brand ink so adaptive masks look solid.
bg = Image.new('RGBA', im.size, (10, 10, 10, 255))
composed = Image.alpha_composite(bg, im).convert('RGBA')

sizes = {
    'mipmap-mdpi': 48,
    'mipmap-hdpi': 72,
    'mipmap-xhdpi': 96,
    'mipmap-xxhdpi': 144,
    'mipmap-xxxhdpi': 192,
}

for folder, size in sizes.items():
    out_dir = android_res / folder
    out_dir.mkdir(parents=True, exist_ok=True)
    resized = composed.resize((size, size), Image.Resampling.LANCZOS)
    resized.save(out_dir / 'ic_launcher.png', optimize=True)
    resized.save(out_dir / 'ic_launcher_round.png', optimize=True)
    print(f'wrote {folder} {size}x{size}')

# Adaptive foreground: 108dp canvas, artwork inset slightly.
fg_size = 432  # xxxhdpi 108*4
pad = int(fg_size * 0.12)
inner = fg_size - pad * 2
fg = Image.new('RGBA', (fg_size, fg_size), (10, 10, 10, 255))
art = composed.resize((inner, inner), Image.Resampling.LANCZOS)
fg.paste(art, (pad, pad), art)
drawable = android_res / 'drawable'
drawable.mkdir(parents=True, exist_ok=True)
fg.save(drawable / 'ic_launcher_foreground.png', optimize=True)
print('wrote drawable/ic_launcher_foreground.png')

anydpi = android_res / 'mipmap-anydpi-v26'
anydpi.mkdir(parents=True, exist_ok=True)
xml = '''<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background"/>
    <foreground android:drawable="@drawable/ic_launcher_foreground"/>
</adaptive-icon>
'''
(anydpi / 'ic_launcher.xml').write_text(xml, encoding='utf-8')
(anydpi / 'ic_launcher_round.xml').write_text(xml, encoding='utf-8')
print('wrote adaptive xml')

values = android_res / 'values'
values.mkdir(parents=True, exist_ok=True)
colors_path = values / 'colors.xml'
if colors_path.exists():
    text = colors_path.read_text(encoding='utf-8')
    if 'ic_launcher_background' not in text:
        text = text.replace(
            '</resources>',
            '    <color name="ic_launcher_background">#0A0A0A</color>\n</resources>',
        )
        colors_path.write_text(text, encoding='utf-8')
        print('patched colors.xml')
    else:
        print('colors.xml already has background')
else:
    colors_path.write_text(
        '''<?xml version="1.0" encoding="utf-8"?>
<resources>
    <color name="ic_launcher_background">#0A0A0A</color>
</resources>
''',
        encoding='utf-8',
    )
    print('wrote colors.xml')

ico_sizes = [(16, 16), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)]
ico_images = [composed.resize(s, Image.Resampling.LANCZOS) for s in ico_sizes]
ico_path = android_assets / 'app_icon.ico'
ico_images[-1].save(ico_path, format='ICO', sizes=ico_sizes)
print('synced', ico_path)
print('done')
