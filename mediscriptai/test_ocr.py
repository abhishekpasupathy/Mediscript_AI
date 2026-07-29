from pathlib import Path

import pytest


def test_paddleocr_smoke_reads_sample_image():
    try:
        from paddleocr import PaddleOCR
    except Exception as exc:
        pytest.skip(f"PaddleOCR is unavailable in this environment: {exc}")

    image_path = Path(__file__).with_name("test.jpg")
    ocr = PaddleOCR(show_log=False)
    result = ocr.ocr(str(image_path))

    assert result is not None
