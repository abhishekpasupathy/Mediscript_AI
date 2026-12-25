import os

import pytest
from fastapi.testclient import TestClient

from main import app
from pdf_report import PrescriptionReport, _report_sections


client = TestClient(app)


def assert_pdf(response):
    assert response.status_code == 200, response.text
    assert response.headers["content-type"] == "application/pdf"
    assert response.content.startswith(b"%PDF-")
    assert response.content.rstrip().endswith(b"%%EOF")


def test_pdf_endpoint_returns_downloadable_bytes(monkeypatch):
    monkeypatch.delenv("MEDISCRIPT_PDF_FONT_DIR", raising=False)
    response = client.post(
        "/generate-pdf",
        json={
            "medicines": [
                {
                    "name": "Synthetic example",
                    "dosage": "—",
                    "instructions": None,
                    "plain_english": "Synthetic extraction for testing.",
                    "uncertain": True,
                }
            ],
            "adverse_event_lookup": {
                "total_pairs": 1,
                "checked_pairs": 1,
                "matches": [{"drugs": ["Example A", "Example B"], "count": 2}],
            },
            "ocr_confidence": "90%",
        },
    )
    assert_pdf(response)
    assert response.headers["cache-control"] == "no-store"
    assert response.headers["content-disposition"] == (
        "attachment; filename=MediScript_Report.pdf"
    )


def test_pdf_endpoint_validates_payload():
    response = client.post("/generate-pdf", json={"medicines": ["invalid"]})
    assert response.status_code == 422


@pytest.mark.parametrize("unit", ["µg", "μg"])
def test_english_pdf_exports_microgram_symbol_without_configured_fonts(monkeypatch, unit):
    monkeypatch.delenv("MEDISCRIPT_PDF_FONT_DIR", raising=False)
    response = client.post("/generate-pdf", json={"medicines": [
        {"name": "Example", "dosage": f"50 {unit}", "plain_english": f"50 {unit}"},
    ]})
    assert_pdf(response)


def test_pdf_renders_partial_coverage_and_recomputes_client_claims():
    report = PrescriptionReport.model_validate({
        "adverse_event_lookup": {
            "status": "complete",
            "summary": "All combinations checked",
            "total_pairs": 3,
            "checked_pairs": 1,
            "matches": [{"drugs": ["Example A", "Example B"], "count": 2}],
        },
    })
    heading, lines = _report_sections(report)[-1]
    assert heading == "openFDA Adverse-Event Reports"
    assert lines[0] == "openFDA lookup incomplete. Searched 1 of 3 medicine pairs."
    assert "do not establish" in lines[1]
    assert lines[2] == "Example A + Example B: 2 matching reports"


def test_pdf_rejects_impossible_lookup_coverage():
    response = client.post(
        "/generate-pdf",
        json={"adverse_event_lookup": {"total_pairs": 1, "checked_pairs": 2, "matches": []}},
    )
    assert response.status_code == 422


def test_pdf_withholds_directions_in_uncertain_payloads():
    report = PrescriptionReport.model_validate({
        "medicines": [{
            "name": "Example", "dosage": "50 mg", "instructions": "Test direction",
            "plain_english": "Test summary", "uncertain": True,
        }],
    })
    _, lines = _report_sections(report)[0]
    assert lines == ["Uncertain transcription. Verify with the prescriber."]


def test_pdf_keeps_agreed_fields_and_rejects_disputed_text():
    report = PrescriptionReport.model_validate({
        "medicines": [{
            "name": "Example", "dosage": "50 mg", "frequency": "TID",
            "plain_english": "Unverified summary", "uncertain": True,
            "review_fields": ["frequency"],
        }],
    })
    _, lines = _report_sections(report)[0]
    assert "Dosage: 50 mg" in lines
    assert "Review required: frequency." in lines
    assert all("TID" not in line and "Unverified summary" not in line for line in lines)


def test_pdf_endpoint_reports_missing_multilingual_configuration(monkeypatch):
    monkeypatch.delenv("MEDISCRIPT_PDF_FONT_DIR", raising=False)
    response = client.post(
        "/generate-pdf", json={"medicines": [{"plain_english": "परीक्षण"}]}
    )
    assert response.status_code == 503
    assert response.json() == {
        "error": "Multilingual PDF export is unavailable on this server."
    }


@pytest.mark.skipif(
    not os.environ.get("MEDISCRIPT_PDF_FONT_DIR"),
    reason="Multilingual integration tests require the deployment fonts",
)
@pytest.mark.parametrize(
    "summary",
    [
        "परीक्षण रिपोर्ट",  # Hindi
        "ಪರೀಕ್ಷಾ ವರದಿ",  # Kannada
        "சோதனை அறிக்கை",  # Tamil
        "పరీక్ష నివేదిక",  # Telugu
        "পরীক্ষার প্রতিবেদন",  # Bengali
        "चाचणी अहवाल",  # Marathi
    ],
)
def test_pdf_endpoint_embeds_indic_font(summary):
    response = client.post(
        "/generate-pdf",
        json={"medicines": [{"name": "Synthetic example", "plain_english": summary}]},
    )
    assert_pdf(response)
    assert response.content.count(b"/FontFile2") >= 2
