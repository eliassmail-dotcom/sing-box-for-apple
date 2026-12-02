"""Render approved xv artwork for iOS and Windows without redesign."""
from pathlib import Path
import hashlib
import math
from PIL import Image, ImageOps

ROOT = Path(__file__).resolve().parents[1]
MASTER = ROOT / 'Branding/xv-master.png'
EXPECTED_SHA256 = 'd8fb77b51165d91381562a084afb1a07b86631ecda755a6863d1f26219a4e7f2'
assert hashlib.sha256(MASTER.read_bytes()).hexdigest() == EXPECTED_SHA256, 'Unexpected approved artwork'
original = Image.open(MASTER).convert('RGBA')
assert original.size == (1254, 1254)
# Remove negligible alpha speckles outside the silhouette; preserve edge AA.
alpha = original.getchannel('A').point(lambda a: 0 if a <= 8 else 255 if a >= 250 else a)
original.putalpha(alpha)
resample = Image.Resampling.LANCZOS
# Fit the complete visible silhouette, including the overhanging white xv.,
# into a 992px square (16px nominal padding at 1024px), not the raw PNG canvas.
# Never alter the approved master or stretch the logo.
visible = alpha.getbbox()
assert visible is not None
w, h = visible[2] - visible[0], visible[3] - visible[1]
side = math.ceil(max(w, h) * 1024 / 992)
cx, cy = (visible[0] + visible[2]) / 2, (visible[1] + visible[3]) / 2
left, top = round(cx - side / 2), round(cy - side / 2)
win = original.crop((left, top, left + side, top + side)).resize((1024, 1024), resample)
wa = win.getchannel('A')
assert all(wa.getpixel(p) == 0 for p in [(0, 0), (0, 1023), (1023, 0), (1023, 1023)])
wb = wa.point(lambda a: 255 if a >= 128 else 0).getbbox()
assert wb is not None and 980 <= max(wb[2] - wb[0], wb[3] - wb[1]) <= 1000
assert min(wb[0], wb[1], 1024 - wb[2], 1024 - wb[3]) >= 10
win.save(ROOT / 'Branding/xv-windows-1024.png', optimize=True)
# iOS applies its own corner mask; fill the exterior and remove canvas padding.
box = alpha.point(lambda a: 255 if a >= 128 else 0).getbbox()
assert box is not None
cx, cy = (box[0] + box[2]) / 2, (box[1] + box[3]) / 2
side = max(box[2] - box[0], box[3] - box[1])
left, top = round(cx - side / 2), round(cy - side / 2)
crop = original.crop((left, top, left + side, top + side)).resize((1024, 1024), resample)
base = Image.new('RGBA', crop.size, (16, 24, 21, 255))
ios = Image.alpha_composite(base, crop).convert('RGB')
tinted = ImageOps.grayscale(ios).convert('RGB')
for target, names in [
    ('SFI', ('1024.png', '1024-dark.png', '1024-tinted.png')),
    ('WidgetExtension', ('1024.png', '1024-dark.png', '1024-tinted.png')),
    ('ActionExtension', ('AppIcon.png', 'AppIcon-Dark.png', 'AppIcon-Tinted.png')),
]:
    out = ROOT / target / 'Assets.xcassets/AppIcon.appiconset'
    for name, image in zip(names, (ios, ios, tinted)):
        image.save(out / name, optimize=True)
        with Image.open(out / name) as check:
            assert check.size == (1024, 1024) and check.mode == 'RGB'
print('XV_ICON_ASSETS_OK', EXPECTED_SHA256)
