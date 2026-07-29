import os
import copy
import tempfile
import io
from fastapi import FastAPI, UploadFile, File, Form, Response
from fastapi.responses import JSONResponse
from fastapi.middleware.cors import CORSMiddleware
from fpdf import FPDF

from ocr import extract_text
from llm import to_json
from openfda import check_interactions
from translation import translate_output

app = FastAPI()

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

@app.post("/analyze")
async def analyze(
    file: UploadFile = File(...),
    lang: str = Form(default="english"),
):
    suffix = os.path.splitext(file.filename or "image.jpg")[1] or ".jpg"
    with tempfile.NamedTemporaryFile(delete=False, suffix=suffix) as tmp:
        tmp.write(await file.read())
        tmp_path = tmp.name

    try:
        print(f"\n[/analyze] OCR starting on {tmp_path}")
        raw_text, ocr_confidence = extract_text(tmp_path)
        print(f"[/analyze] OCR done. Confidence: {ocr_confidence}%")

        print("[/analyze] LLM starting...")
        result = to_json(raw_text)
        medicines = result.get("medicines", [])
        print(f"[/analyze] LLM done. {len(medicines)} medicines found.")

        print("[/analyze] Checking drug interactions...")
        generic_medicines = [
            {**m, "name": m.get("generic_name") or m["name"]}
            for m in medicines
        ]
        interactions = check_interactions(generic_medicines)
        print(f"[/analyze] Interactions found: {len(interactions)}")

        base_json = {
            "raw_ocr": raw_text,
            "ocr_confidence": ocr_confidence,
            "medicines": medicines,
            "interactions": interactions,
            "doctor_notes": "Follow the dosage instructions carefully.",
            "language": lang,
        }

        if lang != "english":
            print(f"[/analyze] Translating to {lang}...")
            output = translate_output(copy.deepcopy(base_json), lang)
        else:
            output = base_json

        return JSONResponse(output)

    except Exception as e:
        import traceback
        traceback.print_exc()
        return JSONResponse(status_code=500, content={"error": str(e)})
    finally:
        if os.path.exists(tmp_path):
            os.unlink(tmp_path)

@app.post("/generate-pdf")
async def generate_pdf(data: dict):
    try:
        pdf = FPDF()
        pdf.add_page()
        
        # UI Matching Style
        pdf.set_fill_color(13, 20, 37) # Matches kBg2
        pdf.rect(0, 0, 210, 297, 'F')
        
        pdf.set_text_color(0, 245, 255) # Matches kCyan
        pdf.set_font("Arial", "B", 22)
        pdf.cell(0, 20, "MediScript AI Analysis Report", ln=True, align='C')
        
        pdf.set_text_color(255, 255, 255)
        pdf.ln(10)
        
        for med in data.get("medicines", []):
            pdf.set_draw_color(0, 245, 255)
            pdf.set_font("Arial", "B", 14)
            pdf.cell(0, 10, f"Medicine: {med.get('name', 'Unknown')}", ln=True)
            
            pdf.set_font("Arial", size=11)
            pdf.cell(0, 8, f"Dosage: {med.get('dosage', 'N/A')}", ln=True)
            pdf.multi_cell(0, 8, f"Instructions: {med.get('instructions', 'None provided')}")
            pdf.ln(5)

        # Interactions Section
        interactions = data.get("interactions", [])
        if interactions:
            pdf.set_text_color(255, 75, 75) # Matches kRed
            pdf.set_font("Arial", "B", 14)
            pdf.cell(0, 15, "Drug Interaction Warnings:", ln=True)
            pdf.set_font("Arial", size=10)
            for inter in interactions:
                pdf.multi_cell(0, 7, f"- {inter.get('description', '')}")
                pdf.ln(2)

        # Output to bytes
        pdf_output = pdf.output(dest='S')
        # fpdf2 returns bytes in 'S' mode, but we wrap in bytes() to be safe for FastAPI
        pdf_bytes = bytes(pdf_output)

        return Response(
            content=pdf_bytes,
            media_type="application/pdf",
            headers={
                "Content-Disposition": "attachment; filename=MediScript_Report.pdf",
                "Access-Control-Expose-Headers": "Content-Disposition"
            }
        )
    except Exception as e:
        print(f"PDF Error: {e}")
        return JSONResponse(status_code=500, content={"error": str(e)})
