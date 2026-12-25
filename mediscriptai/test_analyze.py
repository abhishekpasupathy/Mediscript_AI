import base64
import json
from io import BytesIO
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import Mock

import httpx
import pytest
import requests
from fastapi.testclient import TestClient
from groq import APITimeoutError, NotFoundError, RateLimitError
from PIL import Image

import llm
import main
import ocr
from openfda import AdverseEventLookup
from ocr import OCRReading, OCRSourceRegion
from pdf_report import PrescriptionReport, _report_sections


client = TestClient(main.app)


@pytest.fixture
def scan(monkeypatch):
    ocr = Mock(return_value=OCRReading("Synthetic prescription text", 92.0))
    lookup = Mock(wraps=main.lookup_adverse_events)
    voice = Mock(return_value=False)
    completion = Mock()
    monkeypatch.setattr(main, "read_prescription", ocr)
    monkeypatch.setattr(main, "lookup_adverse_events", lookup)
    monkeypatch.setattr(main, "generate_voice_summary", voice)
    monkeypatch.setattr(
        llm, "_load",
        lambda: SimpleNamespace(chat=SimpleNamespace(
            completions=SimpleNamespace(create=completion)
        )),
    )
    return SimpleNamespace(
        ocr=ocr, lookup=lookup, voice=voice, completion=completion,
    )


def _provider_reply(content, finish_reason="stop"):
    return SimpleNamespace(choices=[
        SimpleNamespace(
            finish_reason=finish_reason, message=SimpleNamespace(content=content)
        )
    ])


def _post_scan(lang="english"):
    return client.post(
        "/analyze",
        files={"file": ("synthetic.jpg", b"synthetic fixture", "image/jpeg")},
        data={"include_voice": "true", "lang": lang},
    )


def _retry_crop():
    buffer = BytesIO()
    Image.new("RGB", (140, 24), "white").save(buffer, format="JPEG")
    return client.post(
        "/ocr/retry", files={"file": ("line.jpg", buffer.getvalue(), "image/jpeg")},
    )


@pytest.mark.parametrize(
    ("texts", "expected_status"),
    [(["Example 50 ng"], 200), (["First row", "Second row"], 422), ([], 422)],
)
def test_retry_runs_only_line_ocr(scan, monkeypatch, texts, expected_status):
    engine = Mock()
    engine.predict.return_value = [{"rec_texts": texts, "rec_scores": [0.95] * len(texts)}]
    monkeypatch.setattr(ocr, "_load", lambda: engine)
    response = _retry_crop()
    assert response.status_code == expected_status
    assert response.headers["cache-control"] == "no-store"
    if expected_status == 200:
        assert response.json() == {"text": "Example 50 ng"}
    else:
        assert response.json()["code"] == "no_readable_line"
    assert engine.predict.call_args.kwargs == {
        "use_doc_orientation_classify": False,
        "use_doc_unwarping": False,
        "use_textline_orientation": False,
    }
    assert not Path(engine.predict.call_args.args[0]).exists()
    scan.completion.assert_not_called()
    scan.lookup.assert_not_called()


@pytest.mark.parametrize(
    ("data", "status", "code"),
    [
        (b"not an image", 422, "invalid_ocr_crop"),
        (b"0" * (ocr.LINE_PREVIEW_MAX_BYTES + 1), 413, "ocr_crop_too_large"),
    ],
)
def test_retry_rejects_invalid_crop_before_loading_ocr(monkeypatch, data, status, code):
    load = Mock()
    monkeypatch.setattr(ocr, "_load", load)
    response = client.post("/ocr/retry", files={"file": ("line.jpg", data, "image/jpeg")})
    assert response.status_code == status
    assert response.json()["code"] == code
    load.assert_not_called()


@pytest.mark.parametrize(
    ("content", "finish_reason"),
    [
        ("not JSON", "stop"),
        ('{"medicines": []}', "length"),
        (None, "stop"),
        ("{}", "stop"),
        ("[]", "stop"),
        ('{"medicines": [{}]}', "stop"),
        ('{"medicines": [{"name":"   "}]}', "stop"),
        ('{"medicines": [{"name":"Example","dosage":12}]}', "stop"),
    ],
)
def test_invalid_extraction_is_an_upstream_error(scan, content, finish_reason):
    scan.completion.return_value = _provider_reply(content, finish_reason)
    response = _post_scan()
    assert response.status_code == 502
    assert response.json() == {
        "code": "invalid_extraction",
        "error": "The analysis service returned an invalid result. Try the scan again.",
    }
    assert response.headers["cache-control"] == "no-store"
    assert not Path(scan.ocr.call_args.args[0]).exists()
    scan.lookup.assert_not_called()
    scan.voice.assert_not_called()


@pytest.mark.parametrize("text, confidence", [("   \n", 0.0), ("三", 91.1)])
def test_unreadable_ocr_skips_provider(scan, text, confidence):
    scan.ocr.return_value = OCRReading(text, confidence)
    response = _post_scan()
    assert response.status_code == 422
    assert response.json()["code"] == "no_readable_text"
    scan.completion.assert_not_called()


def test_invalid_image_returns_422_without_loading_paddle(monkeypatch):
    import ocr

    load = Mock()
    monkeypatch.setattr(ocr, "_load", load)
    response = _post_scan()
    assert response.status_code == 422
    assert response.json()["code"] == "unreadable_image"
    load.assert_not_called()


def test_valid_empty_extraction_is_a_success_without_voice(scan):
    scan.completion.return_value = _provider_reply('{"medicines":[]}')
    response = _post_scan()
    assert response.status_code == 200
    assert response.json()["medicines"] == []
    assert response.json()["interactions"] == []
    assert response.json()["adverse_event_lookup"]["status"] == "not_applicable"
    assert "voice_base64" not in response.json()
    scan.lookup.assert_called_once_with([])
    scan.voice.assert_not_called()


def test_valid_extraction_continues_after_optional_voice_failure(scan):
    scan.completion.return_value = _provider_reply(
        '```json\n{"medicines":[{"name":"Example","dosage":null,"uncertain":true}]}\n```'
    )
    scan.voice.side_effect = RuntimeError("synthetic voice failure")
    response = _post_scan()
    assert response.status_code == 200
    assert response.json()["medicines"] == [
        {"name": "Example", "dosage": None, "uncertain": True}
    ]
    assert "voice_base64" not in response.json()
    assert response.json()["voice_status"] == "unavailable"
    scan.lookup.assert_called_once()
    assert not Path(scan.voice.call_args.args[2]).parent.exists()


def test_scan_reports_when_no_verified_directions_can_be_read_aloud(scan):
    scan.completion.return_value = _provider_reply(
        '{"medicines":[{"name":"Example","uncertain":true}]}'
    )
    response = _post_scan()
    assert response.status_code == 200
    assert response.json()["voice_status"] == "no_verified_directions"


def test_scan_preserves_strengths_and_queries_only_medicine_names(scan, monkeypatch):
    scan.ocr.return_value = OCRReading("Example Echo 0,5 mg\nExample Foxtrot 125 mg/5 mL", 99.5)
    scan.completion.return_value = _provider_reply(json.dumps({"medicines": [
        {"name": "Example Echo 0,5 mg", "source_line": 1},
        {"name": "Example Foxtrot 125 mg/5 mL", "source_line": 2},
    ]}))
    get = Mock()
    get.return_value.json.return_value = {"meta": {"results": {"total": 1}}}
    get.return_value.status_code = 200
    monkeypatch.setattr(requests.Session, "get", get)
    response = _post_scan()
    assert response.status_code == 200
    payload = response.json()
    assert payload["ocr_confidence"] == 99.5
    assert [(m["name"], m["dosage"], m["source_line"]) for m in payload["medicines"]] == [
        ("Example Echo", "0,5 mg", 1),
        ("Example Foxtrot", "125 mg/5 mL", 2),
    ]
    assert get.call_args.kwargs["params"]["search"] == (
        'patient.drug.medicinalproduct:"example echo" AND '
        'patient.drug.medicinalproduct:"example foxtrot"'
    )
    assert payload["adverse_event_lookup"]["status"] == "complete"


@pytest.mark.parametrize("include_following", [False, True])
def test_scan_keeps_following_directions_even_if_the_model_omits_them(scan, include_following):
    scan.ocr.return_value = OCRReading(
        "Example 50 mg\nTake 1 tablet twice daily for 5 days\nUnrelated header", 99.5,
        line_bounds={1: (10, 10, 140, 32), 2: (15, 50, 280, 72)},
    )
    medicine = {"name": "Example", "source_line": 1, "dosage": "50 mg"}
    if include_following:
        medicine.update(instructions="Take 1 tablet", frequency="twice daily", duration="5 days")
    scan.completion.return_value = _provider_reply(json.dumps({"medicines": [medicine]}))
    response = _post_scan()
    assert response.status_code == 200
    result = response.json()["medicines"][0]
    assert not result.get("uncertain")
    assert result["dosage"] == "50 mg"
    assert result["instructions"] == "Take 1 tablet"
    assert result["frequency"] == "twice daily"
    assert result["duration"] in {"5 days", "for 5 days"}


def test_scan_assigns_two_column_continuation_to_the_printed_medicine(scan):
    scan.ocr.return_value = OCRReading(
        "Example Echo 0,5 mg\nExample Foxtrot 125 mg/5 mL\n1 tab BD", 99.8,
        line_bounds={1: (25, 20, 380, 54), 2: (580, 20, 988, 54), 3: (30, 90, 172, 122)},
    )
    scan.lookup.return_value = AdverseEventLookup(total_pairs=1, checked_pairs=1, matches=[])
    scan.completion.return_value = _provider_reply(json.dumps({"medicines": [
        {"name": "Example Echo", "source_line": 1},
        {"name": "Example Foxtrot", "source_line": 2},
    ]}))
    response = _post_scan()
    assert response.status_code == 200
    echo, foxtrot = response.json()["medicines"]
    assert echo["instructions"] == "1 tab"
    assert echo["frequency"] == "BD"
    assert foxtrot.get("instructions") is None and foxtrot.get("frequency") is None


def test_scan_recovers_inline_directions_missing_from_the_model(scan):
    scan.ocr.return_value = OCRReading("Example Amber 50 mg - 1 tab twice daily for 5 days", 99.5)
    scan.completion.return_value = _provider_reply(
        '{"medicines":[{"name":"Example Amber","source_line":1,"dosage":"50 mg"}]}',
    )
    result = _post_scan().json()["medicines"][0]
    assert (result["instructions"], result["frequency"], result["duration"]) == (
        "1 tab", "twice daily", "for 5 days",
    )


def test_scan_flags_both_printed_frequencies_even_if_model_chooses_one(scan):
    scan.ocr.return_value = OCRReading("Example Birch 50 mg BD TID", 98.3)
    scan.completion.return_value = _provider_reply(
        '{"medicines":[{"name":"Example Birch","source_line":1,"dosage":"50 mg","frequency":"BD"}]}',
    )
    result = _post_scan().json()["medicines"][0]
    assert result["dosage"] == "50 mg"
    assert result["frequency"] is None and result["uncertain"]
    assert result["review_evidence"] == {"selected_text": "Example Birch 50 mg BD TID"}


def test_scan_ignores_generic_name_copied_from_frequency(scan, monkeypatch):
    scan.ocr.return_value = OCRReading("Example Dove 50 mg BD\nExample Elm 25 mg", 99.8)
    scan.completion.return_value = _provider_reply(
        '{"medicines":[{"name":"Example Dove","source_line":1,"generic_name":"BD"},'
        '{"name":"Example Elm","source_line":2}]}',
    )
    get = Mock()
    get.return_value.json.return_value = {"meta": {"results": {"total": 0}}}
    get.return_value.status_code = 200
    monkeypatch.setattr(requests.Session, "get", get)
    data = _post_scan().json()
    assert data["medicines"][0]["generic_name"] is None
    assert 'medicinalproduct:"example dove"' in get.call_args.kwargs["params"]["search"]


@pytest.mark.parametrize("outage", [False, True])
def test_scan_keeps_qualifiers_and_uses_original_voice_when_needed(scan, monkeypatch, outage):
    import translation

    line = "Example Fern 25 mg Take one tablet" if outage else "Example Fern 25 mg Do not crush"
    instructions = line.split(" mg ")[1]
    scan.ocr.return_value = OCRReading(line, 99.5)
    scan.completion.return_value = _provider_reply(json.dumps({"medicines": [
        {"name": "Example Fern", "source_line": 1, "dosage": "25 mg", "instructions": instructions},
    ]}))
    translator = Mock(return_value=None if outage else "कुचलें")
    monkeypatch.setattr(translation, "_translate", translator)

    def save_voice(data, language, path):
        assert data["medicines"][0]["instructions"] == instructions
        assert language == "english"
        Path(path).write_bytes(b"synthetic voice data")
        return True

    scan.voice.side_effect = save_voice
    response = _post_scan(lang="hindi")
    assert response.status_code == 200
    data = response.json()
    assert data["medicines"][0]["instructions"] == instructions
    assert data["translation_status"] == ("unavailable" if outage else "source_preserved")
    assert data["voice_language"] == "english"
    assert "Translation" in [heading for heading, _ in _report_sections(PrescriptionReport.model_validate(data))]
    if not outage:
        translator.assert_not_called()


def test_scan_flags_unresolved_continuation_and_links_its_evidence(scan):
    scan.ocr.return_value = OCRReading("Example 50 mg\n1 tab TTD", 92.0)
    scan.completion.return_value = _provider_reply(
        '{"medicines":[{"name":"Example","source_line":1,"dosage":"50 mg"}]}'
    )
    response = _post_scan()
    assert response.status_code == 200
    medicine = response.json()["medicines"][0]
    assert medicine["uncertain"]
    assert medicine["dosage"] == "50 mg"
    assert medicine["frequency"] is None
    assert medicine["review_evidence"] == {"selected_text": "1 tab TTD"}


def test_openfda_unavailable_preserves_extracted_medicines(scan):
    scan.completion.return_value = _provider_reply(
        '{"medicines":[{"name":"Example A"},{"name":"Example B"}]}'
    )
    scan.lookup.return_value = AdverseEventLookup(total_pairs=1, checked_pairs=0, matches=[])
    response = _post_scan()
    assert response.status_code == 200
    assert len(response.json()["medicines"]) == 2
    lookup = response.json()["adverse_event_lookup"]
    assert lookup["status"] == "unavailable"
    assert lookup["checked_pairs"] == 0
    assert lookup["matches"] == response.json()["interactions"] == []


def test_scan_withholds_a_model_unit_change(scan):
    scan.ocr.return_value = OCRReading("Example 50 ng", 92.0)
    scan.completion.return_value = _provider_reply(
        '{"medicines":[{"name":"Example","dosage":"50 mg","plain_english":"Take 50 mg"}]}'
    )
    response = _post_scan()
    assert response.status_code == 200
    assert response.json()["medicines"] == [
        {"name": "Example", "dosage": None, "source_line": 1, "uncertain": True,
         "review_evidence": {"selected_text": "Example 50 ng"}}
    ]
    provider_args = scan.completion.call_args.kwargs
    assert provider_args["model"] == "openai/gpt-oss-20b"
    assert provider_args["response_format"] == {"type": "json_object"}


def test_scan_keeps_name_separate_and_withholds_disputed_directions(scan):
    line = "Example 50 ng - 1 tab TID"
    scan.ocr.return_value = OCRReading(line, 92.0, frozenset({1}))
    scan.completion.return_value = _provider_reply(
        '{"medicines":[{"name":"Example 50 ng - 1 tab TID","source_line":1,"dosage":"50 ng"}]}'
    )
    response = _post_scan()
    assert response.status_code == 200
    assert response.json()["medicines"] == [
        {"name": "Example", "source_line": 1, "dosage": None,
         "uncertain": True, "ocr_disagreement": True,
         "review_evidence": {"selected_text": line}},
    ]
    assert response.json()["adverse_event_lookup"]["excluded_uncertain"] == 1


def test_scan_and_report_withhold_misclassified_directions(scan):
    line = "Example 50 mg - 1 tab BD"
    scan.ocr.return_value = OCRReading(line, 92.0)
    scan.completion.return_value = _provider_reply(
        '{"medicines":[{"name":"Example","source_line":1,"dosage":"50 mg",'
        '"frequency":"1 tab","instructions":"BD","duration":"BD"}]}'
    )

    response = _post_scan()
    assert response.status_code == 200
    payload = response.json()
    medicine = payload["medicines"][0]
    assert medicine["uncertain"] is True
    assert medicine["review_evidence"] == {"selected_text": line}
    for field in ("dosage", "frequency", "duration", "instructions"):
        assert medicine[field] is None
    assert "plain_english" not in medicine

    _, lines = _report_sections(PrescriptionReport.model_validate(payload))[0]
    assert lines == ["Uncertain transcription. Verify with the prescriber."]
    report = client.post("/generate-pdf", json=payload)
    assert report.status_code == 200
    assert report.content.startswith(b"%PDF-")


def test_scan_returns_agreed_fields_for_a_partial_reading(scan):
    line = "Example 50 mg - 2 tabs TID"
    alternate = "Example 50 mg - 2 tabs TTD"
    region = OCRSourceRegion(Image.new("RGB", (90, 50)), (5, 10, 80, 30))
    scan.ocr.return_value = OCRReading(
        line, 92.0, frozenset({1}), {1: alternate}, {1: region},
    )
    scan.completion.return_value = _provider_reply(
        '{"medicines":[{"name":"Example","source_line":1,"frequency":"TID"}]}'
    )
    response = _post_scan()
    assert response.status_code == 200
    medicine = response.json()["medicines"][0]
    assert medicine["dosage"] == "50 mg"
    assert medicine["instructions"] == "2 tabs"
    assert medicine["frequency"] is None
    assert medicine["review_fields"] == ["frequency"]
    evidence = medicine["review_evidence"]
    assert evidence["selected_text"] == line
    assert evidence["alternate_text"] == alternate
    with Image.open(BytesIO(base64.b64decode(evidence["crop_jpeg_base64"]))) as image:
        assert image.format == "JPEG"
        assert image.size == (75, 20)
    assert response.json()["adverse_event_lookup"]["excluded_uncertain"] == 0


def test_scan_omits_review_evidence_for_an_agreed_entry(scan):
    line = "Example 50 mg"
    region = OCRSourceRegion(Image.new("RGB", (90, 50)), (5, 10, 80, 30))
    scan.ocr.return_value = OCRReading(line, 92.0, source_regions={1: region})
    scan.completion.return_value = _provider_reply(
        '{"medicines":[{"name":"Example","source_line":1,"dosage":"50 mg"}]}'
    )
    response = _post_scan()
    assert response.status_code == 200
    assert "review_evidence" not in response.json()["medicines"][0]


@pytest.mark.parametrize("status", [429, 504])
def test_provider_failure_returns_safe_error(scan, status):
    request = httpx.Request("POST", "https://example.invalid")
    if status == 429:
        scan.completion.side_effect = RateLimitError(
            "synthetic provider details",
            response=httpx.Response(429, request=request),
            body=None,
        )
        expected_status, code = 503, "analysis_unavailable"
    else:
        scan.completion.side_effect = APITimeoutError(request)
        expected_status, code = 504, "analysis_timeout"
    response = _post_scan()
    assert response.status_code == expected_status
    assert response.json()["code"] == code
    assert "synthetic provider details" not in response.text
    scan.completion.assert_called_once()


def test_groq_model_rejection_logs_only_model_and_status(scan, caplog):
    request = httpx.Request("POST", "https://example.invalid")
    scan.completion.side_effect = NotFoundError(
        "synthetic confidential provider response",
        response=httpx.Response(404, request=request),
        body=None,
    )
    response = _post_scan()
    assert response.status_code == 502
    assert response.json()["code"] == "analysis_provider_error"
    assert "model=openai/gpt-oss-20b status=404" in caplog.text
    assert "synthetic confidential provider response" not in caplog.text + response.text


def test_unexpected_failure_hides_internal_details(scan):
    scan.ocr.side_effect = RuntimeError("synthetic internal details")
    response = _post_scan()
    assert response.status_code == 500
    assert response.json()["code"] == "scan_failed"
    assert "synthetic internal details" not in response.text
