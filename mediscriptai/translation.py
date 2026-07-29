# translation.py
from typing import List, Dict
from deep_translator import GoogleTranslator

SUPPORTED_LANGUAGES = {
    "english": "en",
    "hindi":   "hi",
    "kannada": "kn",
    "tamil":   "ta",
    "telugu":  "te",
    "bengali": "bn",
    "marathi": "mr",
}

FIELDS_TO_TRANSLATE = [
    "plain_english",
    "instructions",
    "frequency",
]


def _translate(text: str, target_code: str) -> str:
    if not text or target_code == "en":
        return text
    try:
        return GoogleTranslator(
            source="en",
            target=target_code
        ).translate(text)
    except Exception as e:
        print(f"[Translation] Error: {e}")
        return text


def translate_medicines(
    medicines: List[Dict],
    target_lang: str
) -> List[Dict]:
    code = SUPPORTED_LANGUAGES.get(target_lang, "en")
    if code == "en":
        return medicines

    translated = []
    for med in medicines:
        m = med.copy()
        for field in FIELDS_TO_TRANSLATE:
            if m.get(field):
                m[field] = _translate(m[field], code)
        translated.append(m)
    return translated
def translate_output(claude_json: dict, lang: str) -> dict:
    if lang == "english":
        return claude_json

    code = SUPPORTED_LANGUAGES.get(lang, "en")

    # Translate medicines
    for medicine in claude_json.get("medicines", []):
        if medicine.get("plain_english"):
            medicine["plain_english"] = _translate(
                medicine["plain_english"], code)

    # Translate doctor notes
    if claude_json.get("doctor_notes"):
        claude_json["doctor_notes"] = _translate(
            claude_json["doctor_notes"], code)

    # Translate interactions
    for interaction in claude_json.get("interactions", []):
        if interaction.get("description"):
            interaction["description"] = _translate(
                interaction["description"], code)
        if interaction.get("severity"):
            interaction["severity"] = _translate(
                interaction["severity"], code)
        # Only translate if field exists — prevents KeyError
        if interaction.get("effects"):
            interaction["effects"] = _translate(
                interaction["effects"], code)
        if interaction.get("warning"):
            interaction["warning"] = _translate(
                interaction["warning"], code)

    return claude_json
