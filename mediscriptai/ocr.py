# ocr.py
_ocr = None

def _load():
    global _ocr
    if _ocr is None:
        try:
            from paddleocr import PaddleOCR
        except ImportError as exc:
            raise RuntimeError(
                "PaddleOCR is not installed. Install backend dependencies with "
                "`python3 -m pip install -r requirements.txt`."
            ) from exc

        print("[OCR] Loading PaddleOCR...")
        _ocr = PaddleOCR()
        print("[OCR] Ready.")
    return _ocr

def _preprocess(image_path: str) -> str:
    from PIL import Image, ImageEnhance, ImageFilter
    import tempfile

    img = Image.open(image_path).convert("RGB")
    img = img.filter(ImageFilter.SHARPEN)
    img = ImageEnhance.Contrast(img).enhance(1.3)
    img = ImageEnhance.Sharpness(img).enhance(1.8)
    img = ImageEnhance.Brightness(img).enhance(1.1)

    tmp = tempfile.mktemp(suffix=".jpg")
    img.save(tmp, quality=95)
    return tmp


def extract_text(image_path: str) -> tuple[str, float]:
    ocr = _load()
    processed_path = _preprocess(image_path)
    try:
        result = ocr.predict(processed_path)
    finally:
        import os
        if os.path.exists(processed_path):
            os.remove(processed_path)

    lines = []
    scores = []
    for res in result:
        texts = res.get('rec_texts', [])
        confs = res.get('rec_scores', [])
        for text, conf in zip(texts, confs):
            text = text.strip()
            if text and conf >= 0.55:   # ← only keep lines above 60%
                lines.append(text)
                scores.append(conf)
                print(f"  [{conf*100:.0f}%] {text}")
            else:
                print(f"  [SKIP {conf*100:.0f}%] {text}")  # shows what got filtered

    raw_text = "\n".join(lines)
    avg_confidence = round(sum(scores) / max(len(scores), 1) * 100, 1)
    return raw_text, avg_confidence
