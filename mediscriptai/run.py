# run.py
import sys
import json
from ocr import extract_text
from llm import to_json

image_path = sys.argv[1] if len(sys.argv) > 1 else "test.jpg"

print(f"\nImage: {image_path}")
print("=" * 55)

# ── Step 1: OCR ───────────────────────────────────────────
print("Step 1: OCR — PaddleOCR\n")
raw_text, confidence = extract_text(image_path)

print("\nRaw OCR output:")
print("-" * 55)
print(raw_text)
print("-" * 55)
print(f"Avg Confidence: {confidence}%")

# ── Step 2: LLM ───────────────────────────────────────────
print("\nStep 2: LLM correction — Groq Llama 3\n")
result = to_json(raw_text)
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
if result.get("parse_error"):
    print(f"  Parse error: {result['parse_error']}")
elif not meds:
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


