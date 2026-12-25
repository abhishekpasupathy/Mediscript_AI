# MediScript AI macOS contributor handoff

This guide brings up the Flutter web app and FastAPI backend on a second Mac.
Use synthetic prescription images and synthetic report payloads for development.
The initial health and PDF checks run without a Groq key or OCR model.

## 1. Clone the shared code

Use a GitHub account with access to the repository.

```sh
git clone https://github.com/TarunShailendra/Mediscript_AI.git
cd Mediscript_AI
git status -sb
git rev-parse --short HEAD
```

Run the remaining commands from the directory containing the top-level
`pubspec.yaml` and `requirements.txt`. The main Flutter app starts at
`lib/main.dart` and the backend at `mediscriptai/main.py`. The nested
`mediscriptai/app/` is a compatibility launcher for the same Flutter app.
Run native builds from the repository root, where the platform integrations live.

A clone contains only revisions available on the remote. The shared branch
must include `mediscriptai/pdf_report.py` and
`mediscriptai/test_pdf_report.py` for the PDF checks below.

## 2. Match the development tools

| Tool | Setup |
| --- | --- |
| Git and command-line tools | Run `xcode-select --install` if the macOS command-line tools are missing. |
| Python | Match the repository's `mediscriptai/.python-version`, currently **3.10.13**. The setup below uses [pyenv](https://github.com/pyenv/pyenv#installation). |
| Flutter | The recorded baseline is **Flutter 3.41.5 stable with Dart 3.11.3**. Download the Mac SDK for the machine's architecture from the [Flutter archive](https://docs.flutter.dev/install/archive) and add its `bin` directory to `PATH`. |
| Browser | Install Chrome for the initial web run. See [Flutter web setup](https://docs.flutter.dev/platform-integration/web/setup). |

```sh
uname -m
flutter --version
flutter doctor -v
flutter devices
```

`arm64` is the Apple Silicon target and `x86_64` is the Intel target. On Apple
Silicon, use a native terminal and ARM64 SDKs to keep Python and Paddle wheel
architectures aligned. Full Xcode and Android Studio are optional for this
web workflow.

## 3. Start the backend in Terminal 1

```sh
project_python="$(cat mediscriptai/.python-version)"
pyenv install -s "$project_python"
PYENV_VERSION="$project_python" pyenv exec python -m venv venv
source venv/bin/activate
python --version
python -m pip install -r requirements.txt
python -m pip check
python -m uvicorn main:app --app-dir mediscriptai --host 127.0.0.1 --port 8000 --reload
```

On later runs, activate `venv` and start Uvicorn from the project root. The
`--app-dir mediscriptai` argument makes the backend's sibling modules
importable. The API docs are at <http://127.0.0.1:8000/docs>.

## 4. Check the API and start Flutter in Terminal 2

```sh
curl --fail-with-body http://127.0.0.1:8000/
curl --fail-with-body http://127.0.0.1:8000/generate-pdf \
  -H 'Content-Type: application/json' \
  --data '{"medicines":[{"name":"Synthetic example","plain_english":"Test report"}]}' \
  --output /tmp/mediscript-smoke.pdf
file /tmp/mediscript-smoke.pdf
open /tmp/mediscript-smoke.pdf
```

The health request should return
`{"message":"MediScript backend is running"}`. The second request should
open a PDF containing the synthetic medicine.

```sh
flutter pub get
flutter run -d chrome
```

The browser app defaults to `http://localhost:8000`. To point it at a
different local port, use the same port in Uvicorn and the Flutter build
configuration:

```sh
flutter run -d chrome --dart-define=MEDISCRIPT_API_BASE_URL=http://127.0.0.1:8001
```

### Native development and PDF export

| Target | Local development and reporting |
| --- | --- |
| Android emulator | Run the top-level app with `flutter run -d <emulator-id>`. Its default API address is `http://10.0.2.2:8000`. Debug builds allow HTTP for the emulator host alias and loopback addresses. Android release builds use HTTPS for the backend. |
| iOS simulator | Run the top-level app with `flutter run -d <simulator-id>`. The default API address is `http://127.0.0.1:8000`. Use the photo picker with a JPEG or PNG for simulator checks. |
| Physical Android or iOS device | Supply a reachable HTTPS API URL through `--dart-define=MEDISCRIPT_API_BASE_URL=https://...`. To test Android against a local debug server over USB, run `adb reverse tcp:8000 tcp:8000` and set the URL to `http://127.0.0.1:8000`. |
| macOS | Run `flutter run -d macos` from the root. The app uses the file picker and defaults to the local backend at `http://127.0.0.1:8000`. |

The web app starts a browser download. Android and iOS open system document
export pickers, and macOS opens a save dialog. Cancellation leaves the scan
on screen. Use an HTTPS backend for distributed builds. See the
[Flutter image picker setup](https://pub.dev/packages/image_picker) and
[Android emulator networking documentation](https://developer.android.com/studio/run/emulator-networking).

## 5. Enable live prescription analysis

The API loads Paddle lazily, so health and PDF checks can pass before OCR is
installed. PaddleOCR 3.x requires a compatible PaddlePaddle 3.x runtime.
On Apple Silicon, `requirements.txt` installs PaddlePaddle 3.3.1. After
installing the requirements, check that the correct runtime loaded:

```sh
source venv/bin/activate
python -c 'import platform, paddle; print(platform.machine(), paddle.__version__); paddle.utils.run_check()'
```

The wheel's availability is confirmed in [PyPI release files](https://pypi.org/project/paddlepaddle/3.3.1/#files).
This pairing still needs a live OCR run on the contributor's Mac. On Intel,
the browser and API smoke checks are available on macOS, while the native
Intel OCR path remains unverified. The 3.3.1 release has no macOS Intel wheel.
See the [PaddleOCR runtime requirements](https://www.paddleocr.ai/latest/en/quick_start.html).

Set your own Groq API key in the shell that will start Uvicorn. These
commands use zsh and keep the key out of the command line:

```sh
read -rs 'GROQ_API_KEY?Groq API key: '
printf '\n'
export GROQ_API_KEY
python -m uvicorn main:app --app-dir mediscriptai --host 127.0.0.1 --port 8000 --reload
```

Stop the previous backend process before starting it again on the same port.
The first OCR request can download model files. A live scan also needs internet
access for Groq, openFDA, and any translation or speech requested. In Flutter,
upload a synthetic prescription image and verify the medicine results before
exercising PDF export. `GOOGLE_API_KEY` belongs to the standalone Gemini OCR
experiment. The main app uses PaddleOCR. Keep credentials and patient data out
of Git, fixtures, logs shared with others, and PR descriptions.

Groq extraction uses `openai/gpt-oss-20b` with JSON object output and local
schema and dose checks. Groq documented it as the replacement for
`llama-3.1-8b-instant` after the August 16, 2026 shutdown for free and
developer-tier use. The backend logs the outgoing model ID and upstream
HTTP status on provider rejection. See the [Groq deprecation notice](https://console.groq.com/docs/deprecations).
PaddleOCR initializes and runs predictions serially within each backend
process, so simultaneous first scans share one model load.

Scan failures return a non-200 HTTP status with a safe `error` message and
a machine-readable `code`. A completed scan with no identified medicines
returns HTTP 200 with `medicines: []` and shows a separate empty-result message.

| Result | HTTP status and scan code |
| --- | --- |
| Image cannot be opened or has no readable OCR text | `422 unreadable_image` or `422 no_readable_text` |
| Model returns malformed, incomplete, or structurally invalid extraction data | `502 invalid_extraction` |
| Provider rejects the request | `502 analysis_provider_error` |
| Provider is rate limited or unreachable, or the Groq key is unset | `503 analysis_unavailable` |
| Provider request times out | `504 analysis_timeout` |
| Unexpected backend failure | `500 scan_failed` |

The extraction schema requires Pydantic 2, which is declared in
`requirements.txt`. The Groq client uses a 30-second request timeout without
automatic retries. For a local scan smoke check without credentials, upload
an invalid image file through the API docs and confirm `422 unreadable_image`.
The automated cases exercise the endpoint with synthetic uploads and mocked
provider responses.

### Transcription and translation checks

After an image is selected and before **Analyze**, Flutter checks the image
locally for low resolution, low contrast, likely blur, and groups of dark marks
at its edges. The preview shows the full frame. Warnings are advisory, so the
contributor can analyze the image or replace it. The glare guidance accompanies
the low-contrast warning. These are capture checks based on image properties,
with no score or claim about prescription accuracy.

Select **Crop or straighten** below the preview to rotate the page or
fine-adjust its angle. Drag around the medicine lines after adjusting the
angle, then select **Apply to scan**. The editor applies the selection to
the original image resolution before preparing the upload. The original stays
in memory for **Restore full image**, and changing the scan area clears old
results so the display matches the next scan. Edited uploads omit EXIF
metadata. Cropping is user-controlled.
PaddleOCR still applies its document orientation and unwarping during full
prescription scans.

Scans whose longest side is at most 800 pixels get a second PaddleOCR pass at
3× resolution. The extraction preserves the reading with more lines when one
pass finds fewer lines and uses the enlarged pass when counts are equal.
Changed lines are paired when an equal-length replacement block provides
one alternate per line. Individual retained lines below 85% recognition
confidence also go to review. A photo that produces only one readable letter
or number asks for a clearer image without sending text to extraction.
If both readings agree on the name, supported
directions are compared field by field. Flutter and PDF keep agreed fields
and identify the others through `review_fields`. A name disagreement or
missing alternate leaves the full entry under review. Partial entries
are excluded from voice narration. The Flutter OCR score is the mean
recognition score for retained lines from the selected pass. The results bar
uses that score. If a voice summary is unavailable or playback fails, the
results stay visible with a separate audio message.

On a flagged medicine card, expand **Review OCR evidence** to compare the
selected reading and any aligned alternate. The crop comes from the
rectified image used by PaddleOCR, using that pass's recognized line box.
If the scan has no linked line, matching alternate, or valid box, the panel
shows which evidence is unavailable. The API attaches `review_evidence`
only to flagged entries linked to a source line. Crops are generated in
memory and are omitted from PDF requests and reports.

Use **Retry this line** inside the review panel when a crop is available.
`POST /ocr/retry` accepts that bounded JPEG crop, pads it and enlarges short
lines, then runs one local OCR pass without page orientation or unwarping.
The panel shows the new reading and its agreement with the earlier readings
after collapsing whitespace. A retry adds review evidence only. It does not
change extracted fields, review flags, openFDA eligibility, or PDF output.

Groq returns the source line number containing the medicine name. The backend
separates the leading name from the amount and directions and preserves
printed strengths, including decimal commas and concentrations such as
`125 mg/5 mL`. It can recover supported directions from the same line or
from nearby directions-only lines in the same OCR column. It uses the line
boxes to check that relationship. When the layout is unavailable or the
directions conflict, the affected fields are withheld and linked for review.
Hyphenated schedules such as `1-0-1` can be preserved alongside the strength.
Unknown frequency abbreviations are left uninterpreted.
Frequency and duration must match recognized wording in the direction text.
The same text cannot be reused as instructions. A misplaced field puts the
entry under review and withholds its dosing directions from the scan and PDF.
The OCR score and source-line checks measure recognition and traceability.
Correctness against the image requires independently transcribed ground truth.

The selected language applies to the summary, instructions, and frequency.
Machine translation preserves detected numeric expressions, written quantities,
and dose units. Negations and restrictions are kept as written. The scan and
PDF show when translation was unavailable or original wording was retained.
When a translation is incomplete, audio uses the English source wording and
each medicine is named in the narration. Where an instruction
or frequency is translated, its source wording is also available in the app
and PDF. openFDA interpretation text remains in English. The CLI accepts the
same supported language names and keeps the interactive selection if no
language argument is provided.

```sh
python mediscriptai/run_full.py /path/to/synthetic-prescription.jpg hindi
MEDISCRIPT_RUN_LIVE_OCR=1 python -m pytest -q mediscriptai/test_ocr.py
```

The default OCR regression uses a synthetic image and a stub recognizer.
The opt-in check calls the real PaddleOCR 3.x `predict` path and requires a
compatible PaddlePaddle runtime and available model files.

### openFDA adverse-event lookup

A successful prescription extraction still returns HTTP 200 when openFDA
fails. Use `adverse_event_lookup` in the response to distinguish coverage from
matching records. The PDF endpoint accepts the same object. It recomputes
coverage text from the counters. The older `interactions` array remains a
compatibility alias for the positive match rows. It carries no severity and
cannot communicate coverage on its own.

| Lookup status | Meaning |
| --- | --- |
| `not_applicable` | Fewer than two distinct extracted medicine names were available. |
| `complete` | Every pair received either a valid count or an explicit openFDA no-match response. |
| `partial` | At least one pair completed and at least one remained unchecked. |
| `unavailable` | Pairs existed and none completed. |

The lookup excludes entries with uncertain names or unresolved whole-entry
review and reports the excluded count. It can use an agreed name when only
directions are disputed. For eligible entries it searches each distinct pair using the extracted
generic name when verified in the printed medicine label and the extracted
medicine name otherwise. A dosing token cannot serve as an alternate name.
All positive report counts
are retained, including counts below the former filter. A timeout, unexpected
HTTP response, or malformed count leaves the pair unchecked. The lookup checks
a 12-second budget before starting each request and uses a per-request timeout
of up to four seconds. Access denial and rate limiting stop further requests.
Counts do not establish interactions or clinical severity. See the
[openFDA endpoint documentation](https://open.fda.gov/apis/drug/event/) and
[FDA reporting-data limitations](https://fis.fda.gov/extensions/FPD-FAQ/FPD-FAQ.html).

Update the backend and Flutter client together to make coverage visible.
The lookup summary and limitation are rendered in English across the app and
reports. Historical generated reports may contain older wording. Use the
current scan and export paths for experiment records.

## 6. Enable multilingual PDF export

The English PDF smoke check uses the built-in font. The PDF renders both
printed forms of the microgram symbol with its supported micro sign when no
Unicode font is configured. To exercise Hindi,
Marathi, Kannada, Tamil, Telugu, and Bengali exports, install the six static
Noto font files listed in [README.md](README.md#pdf-report-export), then set
their directory in both the backend and test shells:

```sh
export MEDISCRIPT_PDF_FONT_DIR="$HOME/mediscript-fonts"
```

The example assumes the font files are in that directory. Restart Uvicorn
after changing the environment. `uharfbuzz` is installed by
`requirements.txt`. The integration tests report skips when the font
directory variable is absent. HTTP 503 means the backend could not initialize
its multilingual fonts or shaping support.

## 7. Validate and submit a change

```sh
source venv/bin/activate
python -m pytest -q mediscriptai
flutter analyze lib test
flutter test
git switch -c feature/short-description
```

Commit the change on the feature branch and open a pull request into the
shared base branch. Include the commands run and their results. For
paper-related experiments, record the commit hash, macOS version, machine
architecture, Python and Flutter versions, Paddle versions, dataset version,
and any skipped checks. Flutter dependencies have a lockfile. Python
dependencies are only partially pinned, so capture `python -m pip freeze`
alongside a reported experiment.

### Known baseline failures

| Symptom | Interpretation |
| --- | --- |
| Browser reaches the UI but the API is unavailable | Verify the health endpoint and that Flutter's base URL matches the Uvicorn bind address and port. |
| PDF responses are clean but the live scan fails | The PDF checks exercise report rendering. OCR model setup, provider connectivity, and model output require the separate live scan. |
| Live OCR reports an incompatible Paddle runtime | Verify the PaddlePaddle 3.x installation in the active Python 3.10.13 virtual environment. The default synthetic test does not load the inference runtime. |

The English PDF endpoint and its three local regression cases have been
verified on the existing development Mac. A fresh clone on a second Mac and
all six multilingual rendering cases remain unverified.

## Handoff history

| Change | Verification |
| --- | --- |
| PDF export now returns downloadable PDF bytes, preserves the generated summary and uncertainty flag, and supports configured Indic fonts. | Three endpoint regression cases passed. An independent parser verified 32 synthetic entries across six pages. The six multilingual cases require the deployment fonts and shaping dependency. |
| The macOS handoff now lives at the repository root and is maintained through [AGENTS.md](AGENTS.md). | Shell snippets passed zsh syntax checks. A fresh installation on a second Mac remains unverified. |
| Scan failures now return explicit API errors. Flutter shows those separately from a completed scan with no medicines. | Fifteen scan API cases and three PDF cases passed, with six multilingual PDF cases skipped. Five standalone Dart response checks passed. The Flutter test runner could not open a local socket in the development workspace. Live OCR and Groq calls still need verification on the contributor's Mac. |
| openFDA report lookup now records pair coverage and report counts. Flutter, PDF, and CLI output show the lookup limitations and omit inferred severity. | Thirty-four backend cases passed and six multilingual PDF cases were skipped. Six standalone Dart lookup checks and static analysis passed. A synthetic partial lookup was verified in PDF, Markdown, and JSON. The workspace could not resolve the live FDA endpoint. |
| Dosage and directions are grounded against OCR text, translations preserve numeric expressions and units, and interactive and explicit CLI language selections persist. | Fifty-seven backend tests passed. Six Indic PDF cases and the opt-in live OCR case were skipped. The installed local PaddlePaddle runtime was older than the Apple Silicon version now pinned in the requirements. |
| The nested Flutter app uses the main entry point. Android, iOS, and macOS have native PDF export and local-development configuration in the root app. | Both Flutter packages passed static analysis and built for web. iOS and macOS export code type-checked against the local Flutter frameworks, and the permission files parsed. Workspace socket restrictions blocked the Flutter test runner and Gradle. Native picker behavior remains unverified on devices. |
| Groq extraction migrated to `openai/gpt-oss-20b` after the previous model was retired for free and developer tiers. The OCR engine now shares a serial initialization and prediction path. | Fifty-eight backend regression cases passed, and the separate live PaddleOCR test read the synthetic image on the development Mac. The new Groq model was tested through a mocked provider response. Live authentication and extraction remain to be verified in the running app. |
| Low-resolution scans now get an enlarged OCR pass and track line disagreements. Extraction keeps the source line, separates the name from directions, and excludes uncertain names from openFDA. | Sixty-five backend cases passed, including live OCR. The repository sample produced four clean medicine titles with improved OCR readings for the first brand and two directions. Both passes still disagreed on all four sample rows, so all four were held for review and no openFDA searches were sent. The updated authenticated Groq flow still needs a browser rerun. |
| Field-level review preserves agreed OCR text in Flutter and reports, identifies withheld fields, and gates openFDA on medicine-name agreement. | Seventy-two backend cases passed, including live OCR. Six multilingual PDF cases were skipped. Flutter static analysis passed. On the repository sample, Cimetidine and Dorzolamidum retained amount and tablet count while frequency stayed under review. Live Groq and browser rendering with this change remain to be checked. |
| Flagged cards now offer an expandable OCR evidence panel with the selected reading, matched alternate, and source-line crop when available. | Seventy-four backend cases passed, including live OCR. Six multilingual PDF cases were skipped. The repository sample produced four linked crops and paired readings. Flutter static analysis, the web build, and all eight Flutter tests passed. |
| Targeted OCR retries now run on demand for a single review crop and add an explicitly unverified reading to the panel. | Seventy-nine backend cases passed and six multilingual PDF cases were skipped. All nine Flutter tests and static analysis passed. The live retry endpoint returned readable text on all four repository sample crops. Three matched the selected reading and one differed from both. |
| Flutter now gives advisory image quality feedback before analysis and shows the full image frame in the preview. | All fifteen Flutter tests and static analysis passed. The 364 × 500 repository sample triggered only the low-resolution warning. Synthetic tests covered blur, contrast, edge marks, and resizing. |
| The image editor adds reversible cropping, quarter-turn rotation, and fine straightening before a scan. | All nineteen Flutter tests passed, including crop dragging in a portrait phone layout. Live PaddleOCR read all four medicine rows from the cropped sample, with the page header excluded. |
| Direction validation rejects text copied into the wrong field. | With `MEDISCRIPT_RUN_LIVE_OCR=1` and `MEDISCRIPT_PDF_FONT_DIR` pointing to temporary TrueType fixtures from local fonts, `python -m pytest -q mediscriptai` passed all 95 tests. A synthetic image also passed through live PaddleOCR, replayed extraction, and PDF export with the misplaced fields withheld. Live Groq requires a configured key. Flutter tests could not open their loopback socket in the workspace. |
| Written quantities survive translation, clean names reach openFDA, and OCR preserves supported continuation lines, decimal commas, and concentrations. English PDF export handles both microgram glyphs. Flutter shows the true OCR score and audio errors. | All 108 backend tests and 20 Flutter tests passed. `flutter analyze lib test` found no issues. The backend run used live PaddleOCR and local TrueType fixtures for all six multilingual PDF tests. A synthetic scan exercised live OCR, replayed extraction, a mock openFDA lookup, a simulated voice outage, and PDF export. External Groq, translation, openFDA, and speech calls were not exercised live. |
| OCR line geometry gates continuation ownership. Inline schedules are recovered or flagged when conflicting. Translation preserves qualified directions and reports fallback. Narration names each medicine, and web PDF export uses a browser file object. | All 119 backend tests and 21 Flutter tests passed. Flutter analysis and the web build passed. The backend suite used live PaddleOCR and local font fixtures. A 695-pixel handwriting-style photo with tilt, blur, JPEG compression, and shadow preserved both strengths and the correct medicine's directions in the browser, and its PDF downloaded. A skewed two-column image went to review and a severely blurred 300-pixel image returned `422 no_readable_text`. The four entries from the repository sample still required review. External provider responses were simulated. |
