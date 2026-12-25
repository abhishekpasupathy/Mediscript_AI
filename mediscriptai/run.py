# run.py
import sys
import json
from ocr import read_prescription
from llm import GROQ_MODEL, InvalidModelResponse, to_json

image_path = sys.argv[1] if len(sys.argv) > 1 else "test.jpg"

print(f"\nImage: {image_path}")
print("=" * 55)

# ── Step 1: OCR ───────────────────────────────────────────
print("Step 1: OCR — PaddleOCR\n")
reading = read_prescription(image_path)
raw_text, confidence = reading.text, reading.confidence

print("\nRaw OCR output:")
print("-" * 55)
print(raw_text)
print("-" * 55)
print(f"Avg Confidence: {confidence}%")

# ── Step 2: LLM ───────────────────────────────────────────
print(f"\nStep 2: Medicine extraction — Groq {GROQ_MODEL}\n")
try:
    result = to_json(raw_text, reading.review_lines, reading.alternate_lines, reading.line_bounds)
except InvalidModelResponse as exc:
    sys.exit(f"Extraction failed: {exc}")
# Filter out uncertain medicines
if "medicines" in result:
    result["medicines"] = [m for m in result["medicines"] if not m.get("uncertain", False)]
# ── Output ────────────────────────────────────────────────
print("\nFinal JSON:")
print("=" * 55)
print(json.dumps(result, indent=2, ensure_ascii=False))

print("\n" + "=" * 55)
print("MEDICINES FOUND")
print("=" * 55)
meds = result.get("medicines", [])
if not meds:
    print("No medicines found.")
else:
    for i, m in enumerate(meds, 1):
        uncertain_flag = "  ⚠ uncertain" if m.get("uncertain") else ""
        form   = m.get("form", "")
        name   = m.get("name", "Unknown")
        dosage = m.get("dosage") or ""
        freq   = m.get("frequency") or ""
        instr  = m.get("instructions") or ""
        plain  = m.get("plain_english") or ""
        print(f"{i}. {form} {name} {dosage}{uncertain_flag}".strip())
        if freq:  print(f"   Frequency    : {freq}")
        if instr: print(f"   Instructions : {instr}")
        if plain: print(f"   Plain English: {plain}")
        print()

# ── NEW: Save output.json for your friend ─────────────────
output = {
    "raw_ocr":        raw_text,
    "ocr_confidence": confidence,
    "medicines":      result.get("medicines", [])
}

with open("output.json", "w", encoding="utf-8") as f:
    json.dump(output, f, indent=2, ensure_ascii=False)


