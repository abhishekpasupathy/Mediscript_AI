# mediscriptai_app

For local setup and contribution from another Mac, see the
[macOS contributor handoff](MACOS_MIGRATION.md).

## PDF report export

`POST /generate-pdf` accepts the medicine list and the `adverse_event_lookup`
object returned by the analysis screen. It exports the medicine name, dosage,
instructions, summary, transcription uncertainty, and openFDA lookup coverage
when present. The response is a PDF attachment with `Cache-Control: no-store`.

The backend renders English and Western punctuation with its built-in font.
For Indic text, install the backend dependencies from `requirements.txt` and
set `MEDISCRIPT_PDF_FONT_DIR` to a directory containing these static Noto TrueType
fonts:

- `NotoSans-Regular.ttf`
- `NotoSansDevanagari-Regular.ttf` for Hindi and Marathi
- `NotoSansBengali-Regular.ttf`
- `NotoSansTamil-Regular.ttf`
- `NotoSansTelugu-Regular.ttf`
- `NotoSansKannada-Regular.ttf`

The fonts are deployment assets. The renderer embeds the used glyphs and uses
HarfBuzz shaping for Indic text. Missing font or shaping configuration returns
HTTP 503. Characters outside the provided font coverage return HTTP 422.

Run the endpoint regression tests from the project root using Python 3.10.13:

```sh
python -m pytest -q mediscriptai/test_pdf_report.py
```

Set `MEDISCRIPT_PDF_FONT_DIR` before running the suite to include the six
multilingual integration cases. The tests use synthetic report payloads and
require neither prescription files nor external service credentials.

A new Flutter project.

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Learn Flutter](https://docs.flutter.dev/get-started/learn-flutter)
- [Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Flutter learning resources](https://docs.flutter.dev/reference/learning-resources)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.
