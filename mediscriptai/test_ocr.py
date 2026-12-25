import os
from pathlib import Path
from unittest.mock import Mock

import pytest
import numpy as np
from PIL import Image, ImageDraw, ImageFont

import ocr


@pytest.fixture
def synthetic_image(tmp_path):
    path = tmp_path / "fixture.png"
    image = Image.new("RGB", (900, 140), "white")
    ImageDraw.Draw(image).text(
        (20, 30), "SAMPLE TEXT 123", fill="black", font=ImageFont.load_default(size=52),
    )
    image.save(path)
    return path


def test_ocr_preprocesses_filters_and_cleans_up(monkeypatch, synthetic_image):
    def predict(path):
        with Image.open(path) as image:
            assert image.format == "JPEG"
            assert image.mode == "RGB"
        return [{"rec_texts": [" FIRST ", "LOW", "SECOND"], "rec_scores": [0.95, 0.3, 0.75]}]

    engine = Mock()
    engine.predict.side_effect = predict
    monkeypatch.setattr(ocr, "_load", lambda: engine)
    assert ocr.extract_text(str(synthetic_image)) == ("FIRST\nSECOND", 85.0)
    assert not Path(engine.predict.call_args.args[0]).exists()


def test_small_scan_uses_enlarged_reading_and_marks_disagreement(monkeypatch, tmp_path):
    path = tmp_path / "small.png"
    Image.new("RGB", (364, 500), "white").save(path)
    sizes = []

    def predict(path):
        with Image.open(path) as image:
            sizes.append(image.size)
        first = "Example A 50 ng" if len(sizes) == 1 else "Example A 50 mg"
        return [{"rec_texts": [first, "Example B 50 mg"], "rec_scores": [0.95, 0.95]}]

    monkeypatch.setattr(ocr, "_load", lambda: Mock(predict=predict))
    reading = ocr.read_prescription(str(path))
    assert sizes == [(364, 500), (1092, 1500)]
    assert reading.text.splitlines() == ["Example A 50 mg", "Example B 50 mg"]
    assert reading.review_lines == frozenset({1})
    assert reading.alternate_lines == {1: "Example A 50 ng"}


def test_unaligned_lines_have_no_alternate_evidence():
    reading = ocr._compare_readings(
        ocr.OCRReading("First\nUnsplittable\nLast", 90.0),
        ocr.OCRReading("First\nExample 1\nExample 2\nLast", 95.0),
    )
    assert reading.review_lines == frozenset({2, 3})
    assert reading.alternate_lines == {}


def test_source_crop_follows_retained_line_after_confidence_filter(monkeypatch, synthetic_image):
    frame = np.zeros((100, 150, 3), dtype=np.uint8)
    frame[25:40, 20:90] = [10, 40, 200]
    result = {
        "doc_preprocessor_res": {"output_img": frame},
        "rec_texts": ["Filtered", "Retained"],
        "rec_scores": [0.20, 0.91],
        "rec_boxes": [[0, 0, 17, 17], [20, 25, 90, 40]],
    }
    monkeypatch.setattr(ocr, "_load", lambda: Mock(predict=Mock(return_value=[result])))
    reading = ocr.read_prescription(str(synthetic_image), include_evidence=True)
    assert reading.text == "Retained"
    assert reading.source_regions[1].bounds == (20, 25, 90, 40)
    assert reading.source_regions[1].image.getpixel((30, 30)) == (200, 40, 10)


def test_line_below_review_threshold_keeps_its_location_without_a_preview(monkeypatch, synthetic_image):
    result = {"rec_texts": ["Example 50 mg", "1 tab BD"], "rec_scores": [0.99, 0.82],
              "rec_boxes": [[10, 10, 80, 30], [10, 45, 62, 70]]}
    monkeypatch.setattr(ocr, "_load", lambda: Mock(predict=Mock(return_value=[result])))
    reading = ocr.read_prescription(str(synthetic_image))
    assert reading.confidence == 90.5
    assert reading.review_lines == {2}
    assert reading.line_bounds[2] == (10, 45, 62, 70)
    assert not reading.source_regions


@pytest.mark.skipif(
    os.getenv("MEDISCRIPT_RUN_LIVE_OCR") != "1",
    reason="Live OCR requires a compatible PaddlePaddle runtime and the model files",
)
def test_live_ocr_reads_synthetic_image(synthetic_image):
    text, confidence = ocr.extract_text(str(synthetic_image))
    assert "SAMPLE" in text.upper()
    assert 0 < confidence <= 100
