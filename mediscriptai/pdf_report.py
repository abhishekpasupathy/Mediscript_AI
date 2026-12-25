import os
import re
from pathlib import Path
from typing import Literal

from fpdf import FPDF
from fpdf.errors import FPDFException
from pydantic import BaseModel, Field

from dose_grounding import DIRECTION_FIELDS, has_partial_review, review_message
from openfda import LOOKUP_LIMITATION, AdverseEventLookup


class ReportMedicine(BaseModel):
    name: str | None = None
    dosage: str | None = None
    frequency: str | None = None
    duration: str | None = None
    instructions: str | None = None
    plain_english: str | None = None
    uncertain: bool = False
    review_fields: list[str] = Field(default_factory=list)
    source_directions: dict[str, str] = Field(default_factory=dict)


class PrescriptionReport(BaseModel):
    medicines: list[ReportMedicine] = Field(default_factory=list)
    adverse_event_lookup: AdverseEventLookup | None = None
    translation_status: Literal["unavailable", "source_preserved"] | None = None


class ReportFontUnavailable(Exception):
    pass


class UnsupportedReportText(Exception):
    pass


# Hindi and Marathi share the Devanagari script.
SCRIPT_FONTS = (
    (0x0900, 0x097F, "NotoSansDevanagari"),
    (0x0980, 0x09FF, "NotoSansBengali"),
    (0x0B80, 0x0BFF, "NotoSansTamil"),
    (0x0C00, 0x0C7F, "NotoSansTelugu"),
    (0x0C80, 0x0CFF, "NotoSansKannada"),
)
GREEK_MICRO_UNIT = re.compile(r"(?<![A-Za-z])μ(?=[gGlL]\b)")


def _report_sections(report: PrescriptionReport) -> list[tuple[str, list[str]]]:
    sections = []
    for medicine in report.medicines:
        heading = f"Medicine: {medicine.name or 'Unknown'}"
        if medicine.uncertain:
            fields = medicine.review_fields
            if not has_partial_review(fields):
                sections.append((heading, ["Uncertain transcription. Verify with the prescriber."]))
                continue
            lines = [
                "Partial transcription. Verify with the prescriber.",
                review_message(fields),
            ]
            for field in DIRECTION_FIELDS:
                value = getattr(medicine, field)
                if field not in fields and value:
                    lines.append(f"{field.capitalize()}: {value}")
                    if field in medicine.source_directions:
                        lines.append(f"Source {field}: {medicine.source_directions[field]}")
            sections.append((heading, lines))
            continue
        lines = [
            f"Dosage: {medicine.dosage or 'N/A'}",
            f"Instructions: {medicine.instructions or 'None provided'}",
        ]
        if medicine.plain_english:
            lines.append(f"Summary: {medicine.plain_english}")
        for field in ("instructions", "frequency"):
            if field in medicine.source_directions:
                lines.append(f"Source {field}: {medicine.source_directions[field]}")
        sections.append((heading, lines))

    if report.translation_status:
        message = (
            "Translation unavailable for some directions. Original wording is shown where needed."
            if report.translation_status == "unavailable"
            else "Some directions are shown in their original wording."
        )
        sections.append(("Translation", [message]))
    lookup = report.adverse_event_lookup
    lines = lookup.report_lines() if lookup else [
        "Lookup coverage is unavailable for this report.",
        LOOKUP_LIMITATION,
    ]
    sections.append(("openFDA Adverse-Event Reports", lines))
    return sections


def _configure_fonts(pdf: FPDF, report_text: str) -> str:
    try:
        report_text.encode("cp1252")
    except UnicodeEncodeError:
        pass
    else:
        pdf.core_fonts_encoding = "cp1252"
        return "Helvetica"

    codepoints = set(map(ord, report_text))
    font_names = ["NotoSans"]
    for first, last, name in SCRIPT_FONTS:
        if any(first <= point <= last for point in codepoints):
            font_names.append(name)

    font_dir = os.environ.get("MEDISCRIPT_PDF_FONT_DIR")
    if not font_dir:
        raise ReportFontUnavailable("MEDISCRIPT_PDF_FONT_DIR is unset")
    for name in font_names:
        path = Path(font_dir) / f"{name}-Regular.ttf"
        try:
            pdf.add_font(name, fname=str(path))
        except (OSError, ValueError, FPDFException) as exc:
            raise ReportFontUnavailable(f"Could not load {name}") from exc
    try:
        pdf.set_text_shaping(True)
    except FPDFException as exc:
        raise ReportFontUnavailable("Could not initialize PDF text shaping") from exc
    pdf.set_fallback_fonts(font_names[1:])

    covered = set().union(*(pdf.fonts[name.lower()].cmap for name in font_names))
    if codepoints - covered - {ord("\n"), ord("\r"), ord("\t")}:
        raise UnsupportedReportText
    return font_names[0]


def render_prescription_report(report: PrescriptionReport) -> bytes:
    title = "MediScript AI Analysis Report"
    sections = [
        (
            GREEK_MICRO_UNIT.sub("µ", heading),
            [GREEK_MICRO_UNIT.sub("µ", line) for line in lines],
        )
        for heading, lines in _report_sections(report)
    ]
    report_lines = [title]
    for heading, lines in sections:
        report_lines.append(heading)
        report_lines.extend(lines)

    pdf = FPDF()
    font = _configure_fonts(pdf, "\n".join(report_lines))
    bold = "B" if font == "Helvetica" else ""
    pdf.set_title(title)
    pdf.set_page_background((13, 20, 37))
    pdf.set_auto_page_break(auto=True, margin=15)
    pdf.add_page()

    pdf.set_text_color(0, 245, 255)
    pdf.set_font(font, style=bold, size=22)
    pdf.multi_cell(0, 12, title, align="C", new_x="LMARGIN", new_y="NEXT")
    pdf.ln(5)

    for heading, lines in sections:
        pdf.set_text_color(0, 245, 255)
        pdf.set_font(font, style=bold, size=14)
        pdf.multi_cell(0, 8, heading, new_x="LMARGIN", new_y="NEXT")
        pdf.set_text_color(255, 255, 255)
        pdf.set_font(font, size=11)
        for line in lines:
            pdf.multi_cell(0, 6, line, new_x="LMARGIN", new_y="NEXT")
        pdf.ln(4)

    return bytes(pdf.output())
