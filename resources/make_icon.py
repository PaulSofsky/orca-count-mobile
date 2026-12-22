import sys
from PIL import Image
import numpy as np
src = Image.open(sys.argv[1]).convert("RGB")
a = np.asarray(src).astype(np.int32)
x0, x1, y0, y1 = 466, 1489, 308, 1331
crop = a[y0:y1+1, x0:x1+1].copy()
h, w, _ = crop.shape
# Row colour of the gradient: median of the row's pixels that are not near white (text and outside corners are white).
grad = np.zeros((h, 3), np.int32)
for y in range(h):
    row = crop[y]
    keep = row[row.min(axis=1) < 200]
    grad[y] = np.median(keep, axis=0) if len(keep) else grad[y-1]
# Smooth the gradient a little.
k = 9
pad = np.pad(grad, ((k, k), (0, 0)), mode="edge")
grad = np.stack([np.convolve(pad[:, c], np.ones(2*k+1)/(2*k+1), mode="valid") for c in range(3)], axis=1).astype(np.int32)
out = crop.copy()
# Fill the four rounded corners (Apple and Android round the icon themselves), only in corner boxes.
box = int(0.33 * w)
for (ys, xs) in [(slice(0, box), slice(0, box)), (slice(0, box), slice(w-box, w)), (slice(h-box, h), slice(0, box)), (slice(h-box, h), slice(w-box, w))]:
    region = out[ys, xs]
    g = grad[ys][:, None, :]
    lighter = region.sum(axis=2) > g.sum(axis=2) + 12
    region[lighter] = np.broadcast_to(g, region.shape)[lighter]
    out[ys, xs] = region
# Thin edge strips too (the rounded shape bends slightly past the corner boxes), away from the logo rows.
for ys in [slice(0, 330), slice(700, h)]:
    for xs in [slice(0, 10), slice(w-10, w)]:
        region = out[ys, xs]; g = grad[ys][:, None, :]
        lighter = region.sum(axis=2) > g.sum(axis=2) + 12
        region[lighter] = np.broadcast_to(g, region.shape)[lighter]; out[ys, xs] = region
for ys in [slice(0, 10), slice(h-10, h)]:
    region = out[ys, :]; g = grad[ys][:, None, :]
    lighter = region.sum(axis=2) > g.sum(axis=2) + 12
    region[lighter] = np.broadcast_to(g, region.shape)[lighter]; out[ys, :] = region
icon = Image.fromarray(out.clip(0, 255).astype(np.uint8), "RGB")
icon = icon.resize((1024, 1024), Image.LANCZOS)
icon.save(sys.argv[2])
# Background-only version (gradient, no logo) for Android's adaptive icon.
bg = Image.fromarray(np.repeat(grad[:, None, :], w, axis=1).clip(0, 255).astype(np.uint8), "RGB").resize((1024, 1024), Image.LANCZOS)
bg.save(sys.argv[3])
# Foreground: the white logo only, on transparent, from the full icon.
icon_a = np.asarray(icon).astype(np.int32); bga = np.asarray(bg).astype(np.int32)
diff = np.clip((icon_a - bga).max(axis=2), 0, 255)
alpha = np.clip(diff * 255 / np.maximum(1, (255 - bga).max(axis=2)), 0, 255).astype(np.uint8)
fg = np.dstack([np.full((1024, 1024, 3), 251, np.uint8), alpha])
Image.fromarray(fg, "RGBA").save(sys.argv[4])
print("ok")
