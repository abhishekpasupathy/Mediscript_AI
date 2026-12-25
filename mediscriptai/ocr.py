# ocr.py
import tempfile
from collections.abc import Mapping
from dataclasses import dataclass, field
from difflib import SequenceMatcher
from io import BytesIO
from pathlib import Path
from threading import Lock

from PIL import Image, ImageOps, UnidentifiedImageError

_ocr = None
_ocr_lock = Lock()
LINE_PREVIEW_SIZE = (1000, 220)
LINE_PREVIEW_MAX_BYTES = 256 * 1024
LINE_REVIEW_CONFIDENCE = 0.85


@dataclass(frozen=True)
class OCRSourceRegion:
    image: Image.Image
    bounds: tuple[int, int, int, int]

    def jpeg_preview(self) -> bytes:
        crop = self.image.crop(self.bounds)
        crop.thumbnail(LINE_PREVIEW_SIZE, Image.Resampling.LANCZOS)
        buffer = BytesIO()
        crop.save(buffer, format="JPEG", quality=90)
        return buffer.getvalue()


@dataclass(frozen=True)
class OCRReading:
    text: str
    confidence: float
    review_lines: frozenset[int] = frozenset()
    alternate_lines: dict[int, str] = field(default_factory=dict)
    source_regions: dict[int, OCRSourceRegion] = field(default_factory=dict)
    line_bounds: dict[int, tuple[int, int, int, int]] = field(default_factory=dict)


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

def _preprocess(image_path: str, processed_path: Path, *, scale: int = 1) -> bool:
    from PIL import Image, ImageEnhance, ImageFilter, UnidentifiedImageError

    try:
        with Image.open(image_path) as source:
            img = source.convert("RGB")
    except (OSError, Image.DecompressionBombError):
        raise UnidentifiedImageError("The upload is not a readable image.") from None
    small_image = max(img.size) <= 800
    if small_image and scale != 1:
        img = img.resize((img.width * scale, img.height * scale), Image.Resampling.LANCZOS)
    img = img.filter(ImageFilter.SHARPEN)
    img = ImageEnhance.Contrast(img).enhance(1.3)
    img = ImageEnhance.Sharpness(img).enhance(1.8)
    img = ImageEnhance.Brightness(img).enhance(1.1)

    img.save(processed_path, quality=95)
    return small_image


def _source_image(result: Mapping) -> Image.Image | None:
    preprocessor = result.get("doc_preprocessor_res")
    frame = preprocessor.get("output_img") if isinstance(preprocessor, Mapping) else None
    if frame is None or getattr(frame, "ndim", None) != 3 or frame.shape[2] != 3:
        return None
    # PaddleOCR returns the same BGR frame used to compute rec_boxes.
    try:
        return Image.fromarray(frame[:, :, ::-1])
    except (TypeError, ValueError):
        return None


def _line_bounds(box) -> tuple[int, int, int, int] | None:
    try:
        left, top, right, bottom = (int(value) for value in box)
    except (TypeError, ValueError, OverflowError):
        return None
    if left < right and top < bottom:
        return left, top, right, bottom
    return None


def _source_region(image: Image.Image, box: tuple[int, int, int, int]) -> OCRSourceRegion | None:
    left, top, right, bottom = box
    bounds = max(0, left), max(0, top), min(right, image.width), min(bottom, image.height)
    if bounds[0] >= bounds[2] or bounds[1] >= bounds[3]:
        return None
    return OCRSourceRegion(image, bounds)


def _recognize(
    processed_path: Path, *, include_evidence: bool = False, line_only: bool = False,
) -> OCRReading:
    with _ocr_lock:
        engine = _load()
        if line_only:
            result = engine.predict(
                str(processed_path),
                use_doc_orientation_classify=False,
                use_doc_unwarping=False,
                use_textline_orientation=False,
            )
        else:
            result = engine.predict(str(processed_path))
    lines = []
    scores = []
    regions = {}
    line_bounds = {}
    review_lines = set()
    for res in result:
        texts = res.get('rec_texts', [])
        confs = res.get('rec_scores', [])
        boxes = res.get("rec_boxes")
        # Without a one-to-one box list, the crop could belong to a different line.
        image = None
        aligned_boxes = boxes is not None and len(boxes) == len(texts)
        if include_evidence and aligned_boxes:
            image = _source_image(res)
        for index, (text, conf) in enumerate(zip(texts, confs)):
            text = text.strip()
            if text and conf >= 0.55:
                lines.append(text)
                scores.append(conf)
                number = len(lines)
                if conf < LINE_REVIEW_CONFIDENCE:
                    review_lines.add(number)
                if aligned_boxes and (bounds := _line_bounds(boxes[index])):
                    line_bounds[number] = bounds
                    if image is not None and (region := _source_region(image, bounds)):
                        regions[number] = region

    raw_text = "\n".join(lines)
    avg_confidence = round(sum(scores) / max(len(scores), 1) * 100, 1)
    return OCRReading(
        raw_text, avg_confidence, frozenset(review_lines),
        source_regions=regions, line_bounds=line_bounds,
    )


def _compare_readings(baseline: OCRReading, enlarged: OCRReading) -> OCRReading:
    if len(enlarged.text.splitlines()) < len(baseline.text.splitlines()):
        baseline, enlarged = enlarged, baseline
    original = baseline.text.splitlines()
    left = [" ".join(line.split()) for line in original]
    right = [" ".join(line.split()) for line in enlarged.text.splitlines()]
    differences = SequenceMatcher(a=left, b=right, autojunk=False).get_opcodes()
    review_lines = frozenset(
        index + 1
        for tag, _, _, first, last in differences
        if tag != "equal"
        for index in range(first, last)
    )
    alternate_lines = {
        right_index + 1: original[left_index]
        for tag, first_left, last_left, first_right, last_right in differences
        if tag == "replace" and last_left - first_left == last_right - first_right
        for left_index, right_index in zip(
            range(first_left, last_left), range(first_right, last_right),
        )
    }
    return OCRReading(
        enlarged.text, enlarged.confidence, review_lines | enlarged.review_lines,
        alternate_lines, enlarged.source_regions, enlarged.line_bounds,
    )


def read_prescription(image_path: str, *, include_evidence: bool = False) -> OCRReading:
    with tempfile.TemporaryDirectory() as work_dir:
        processed_path = Path(work_dir) / "processed.jpg"
        small_image = _preprocess(image_path, processed_path)
        baseline = _recognize(processed_path, include_evidence=include_evidence)
        if not small_image:
            return baseline
        _preprocess(image_path, processed_path, scale=3)
        enlarged = _recognize(processed_path, include_evidence=include_evidence)
        return _compare_readings(baseline, enlarged)


def extract_text(image_path: str) -> tuple[str, float]:
    reading = read_prescription(image_path)
    return reading.text, reading.confidence


def retry_source_line(jpeg: bytes) -> str | None:
    """Run OCR once on a line preview without full-page orientation or unwarping."""
    try:
        with Image.open(BytesIO(jpeg), formats=("JPEG",)) as source:
            if any(size > limit for size, limit in zip(source.size, LINE_PREVIEW_SIZE)):
                raise UnidentifiedImageError("The image is larger than a line preview.")
            image = source.convert("RGB")
    except (OSError, Image.DecompressionBombError):
        raise UnidentifiedImageError("The upload is not a readable line preview.") from None

    scale = min(1.5, 128 / image.height)
    if scale > 1:
        image = image.resize(
            (round(image.width * scale), round(image.height * scale)),
            Image.Resampling.LANCZOS,
        )
    image = ImageOps.expand(image, border=16, fill="white")
    with tempfile.TemporaryDirectory() as work_dir:
        crop_path = Path(work_dir) / "line.png"
        image.save(crop_path)
        reading = _recognize(crop_path, line_only=True)
    lines = reading.text.splitlines()
    return lines[0] if len(lines) == 1 else None
