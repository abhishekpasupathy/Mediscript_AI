import base64
import copy
import logging
import shutil
import tempfile
from pathlib import Path

from fastapi import FastAPI, UploadFile, File, Form, Response
from fastapi.responses import JSONResponse
from fastapi.middleware.cors import CORSMiddleware
from groq import APIConnectionError, APIError, APIStatusError, APITimeoutError, RateLimitError
from PIL import UnidentifiedImageError

from ocr import LINE_PREVIEW_MAX_BYTES, read_prescription, retry_source_line
from llm import GROQ_MODEL, InvalidModelResponse, ModelConfigurationError, to_json
from openfda import lookup_adverse_events
from pdf_report import (
    PrescriptionReport,
    ReportFontUnavailable,
    UnsupportedReportText,
    render_prescription_report,
)
from translation import SUPPORTED_LANGUAGES, translate_output
from voice import generate_voice_summary

app = FastAPI()
logger = logging.getLogger(__name__)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

@app.get("/")
def home():
    return {"message": "MediScript backend is running"}


def _scan_error(status: int, code: str, message: str) -> JSONResponse:
    logger.warning("Scan failed: %s", code)
    return JSONResponse(
        status_code=status,
        content={"error": message, "code": code},
        headers={"Cache-Control": "no-store"},
    )


@app.post("/analyze")
def analyze(
    file: UploadFile = File(...),
    lang: str = Form(default="english"),
    include_voice: bool = Form(default=False),
):
    lang = lang.strip().lower()
    if lang not in SUPPORTED_LANGUAGES:
        return _scan_error(422, "unsupported_language", "Choose a supported report language.")
    try:
        with tempfile.TemporaryDirectory() as work_dir:
            image_path = Path(work_dir) / "upload"
            with image_path.open("wb") as image_file:
                shutil.copyfileobj(file.file, image_file)
            reading = read_prescription(str(image_path), include_evidence=True)
        raw_text, ocr_confidence = reading.text, reading.confidence

        if sum(char.isalnum() for char in raw_text) < 2:
            return _scan_error(
                422, "no_readable_text",
                "No readable prescription text was detected. Try a clearer image.",
            )
        medicines = to_json(
            raw_text, reading.review_lines, reading.alternate_lines, reading.line_bounds,
        )["medicines"]
        lines = raw_text.splitlines()
        for medicine in medicines:
            line = medicine.get("review_source_line", medicine.get("source_line"))
            if not medicine.get("uncertain") or not isinstance(line, int) or not 1 <= line <= len(lines):
                continue
            evidence = {"selected_text": lines[line - 1]}
            if alternate := reading.alternate_lines.get(line):
                evidence["alternate_text"] = alternate
            if region := reading.source_regions.get(line):
                try:
                    preview = region.jpeg_preview()
                except (OSError, ValueError):
                    logger.warning("OCR source crop could not be encoded")
                else:
                    evidence["crop_jpeg_base64"] = base64.b64encode(preview).decode("ascii")
            medicine["review_evidence"] = evidence
        lookup = lookup_adverse_events(medicines).model_dump(mode="json")
        base_json = {
            "raw_ocr": raw_text,
            "ocr_confidence": ocr_confidence,
            "medicines": medicines,
            "adverse_event_lookup": lookup,
            "interactions": lookup["matches"],
            "doctor_notes": "",
            "language": lang,
        }

        if medicines and lang != "english":
            output = translate_output(copy.deepcopy(base_json), lang)
        else:
            output = base_json

        if include_voice and medicines:
            use_source = bool(output.get("translation_status"))
            voice_data = base_json if use_source else output
            voice_language = "english" if use_source else lang
            try:
                with tempfile.TemporaryDirectory() as work_dir:
                    voice_path = Path(work_dir) / "summary.mp3"
                    if generate_voice_summary(voice_data, voice_language, str(voice_path)):
                        audio = voice_path.read_bytes()
                        if audio:
                            output["voice_base64"] = base64.b64encode(audio).decode("ascii")
                            output["voice_language"] = voice_language
                        else:
                            output["voice_status"] = "unavailable"
                    else:
                        output["voice_status"] = "no_verified_directions"
            except Exception as exc:
                logger.warning("Scan voice generation failed: %s", type(exc).__name__)
                output["voice_status"] = "unavailable"

        return JSONResponse(output, headers={"Cache-Control": "no-store"})

    except UnidentifiedImageError:
        return _scan_error(
            422, "unreadable_image",
            "The uploaded file could not be opened as an image.",
        )
    except InvalidModelResponse:
        return _scan_error(
            502, "invalid_extraction",
            "The analysis service returned an invalid result. Try the scan again.",
        )
    except APITimeoutError:
        return _scan_error(
            504, "analysis_timeout",
            "The analysis service took too long to respond. Try again.",
        )
    except (ModelConfigurationError, RateLimitError, APIConnectionError):
        return _scan_error(
            503, "analysis_unavailable",
            "The analysis service is temporarily unavailable.",
        )
    except APIError as exc:
        status = exc.status_code if isinstance(exc, APIStatusError) else "unknown"
        logger.warning("Groq request failed: model=%s status=%s", GROQ_MODEL, status)
        return _scan_error(
            502, "analysis_provider_error",
            "The analysis service could not complete the scan.",
        )
    except Exception as exc:
        logger.error("Scan processing error: %s", type(exc).__name__)
        return _scan_error(500, "scan_failed", "The prescription scan could not be completed.")

@app.post("/ocr/retry")
def retry_ocr(file: UploadFile = File(...)):
    try:
        jpeg = file.file.read(LINE_PREVIEW_MAX_BYTES + 1)
        if len(jpeg) > LINE_PREVIEW_MAX_BYTES:
            return _scan_error(413, "ocr_crop_too_large", "The source crop is too large.")
        text = retry_source_line(jpeg)
    except UnidentifiedImageError:
        return _scan_error(422, "invalid_ocr_crop", "The source crop could not be opened.")
    except Exception as exc:
        logger.warning("Targeted OCR failed: %s", type(exc).__name__)
        return _scan_error(500, "ocr_retry_failed", "The OCR retry could not be completed.")
    if not text:
        return _scan_error(422, "no_readable_line", "The retry found no single readable line.")
    return JSONResponse({"text": text}, headers={"Cache-Control": "no-store"})


@app.post("/generate-pdf")
def generate_pdf(data: PrescriptionReport):
    try:
        pdf_bytes = render_prescription_report(data)
    except ReportFontUnavailable as exc:
        logger.error("PDF font setup unavailable: %s", exc)
        return JSONResponse(
            status_code=503,
            content={"error": "Multilingual PDF export is unavailable on this server."},
        )
    except UnsupportedReportText:
        return JSONResponse(
            status_code=422,
            content={"error": "The report contains characters the PDF fonts cannot render."},
        )
    except Exception as exc:
        logger.error("PDF rendering failed: %s", type(exc).__name__)
        return JSONResponse(status_code=500, content={"error": "PDF generation failed."})

    return Response(
        content=pdf_bytes,
        media_type="application/pdf",
        headers={
            "Content-Disposition": "attachment; filename=MediScript_Report.pdf",
            "Access-Control-Expose-Headers": "Content-Disposition",
            "Cache-Control": "no-store",
        },
    )
