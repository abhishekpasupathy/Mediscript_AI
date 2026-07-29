from PIL import Image
import numpy as np
import cv2

img = Image.open("test.jpg").convert("RGB")
w, h = img.size

# Take ONLY the right portion — watermark is on the left
# Right 55%, skip top 22% header, skip bottom 5%
img = img.crop((int(w * 0.45), int(h * 0.22), w, int(h * 0.95)))
img.save("debug_crop.jpg")

# Upscale for better OCR
cw, ch = img.size
scale = 2400 / max(cw, ch)
img = img.resize((int(cw * scale), int(ch * scale)), Image.LANCZOS)
img.save("debug_upscaled.jpg")

print(f"Cropped + upscaled size: {img.size}")

# Split into 12 equal horizontal strips
w2, h2 = img.size
strip_h = h2 // 12
print(f"Strip height: {strip_h}px")
print(f"Number of strips: 12")

# Save each strip so we can see them
for i in range(12):
    y1 = i * strip_h
    y2 = min(y1 + strip_h, h2)
    strip = img.crop((0, y1, w2, y2))
    strip.save(f"debug_strip_{i+1}.jpg")

print("Saved 12 strips as debug_strip_1.jpg ... debug_strip_12.jpg")
print("Open these to see if medicine text is visible in them")
