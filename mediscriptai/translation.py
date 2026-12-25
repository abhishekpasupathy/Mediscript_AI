import logging
import re

from deep_translator import GoogleTranslator

from dose_grounding import COUNT_UNIT, DOSE, DOSE_UNIT, WORD_NUMBER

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
WORD_QUANTITY = (
    rf"(?:{WORD_NUMBER}(?:[ -]+(?:and\s+)?(?:a\s+)?{WORD_NUMBER})*|"
    rf"once|twice|thrice|a\s+(?:{COUNT_UNIT}|half|quarter))"
)
PROTECTED_VALUES = re.compile(
    rf"(?:{DOSE.pattern})|\d+(?:[.,:/-]\d+)*(?:\s+{COUNT_UNIT}(?!\w))?|"
    rf"(?<!\w){WORD_QUANTITY}(?:\s+{COUNT_UNIT})?(?!\w)",
    re.IGNORECASE,
)
UNIT_TOKEN = re.compile(rf"(?<!\w){DOSE_UNIT}(?!\w)", re.IGNORECASE)
QUALIFIED_DIRECTION = re.compile(
    r"\b(?:no|not|never|avoid|without|unless|only|if|until|except|stop|skip|hold|"
    r"mustn't|don't|do[’']?nt|cannot|can't|mustn’t|don’t|can’t)\b",
    re.IGNORECASE,
)
MARKER_PREFIX = "__MEDISCRIPTVALUE"
logger = logging.getLogger(__name__)


def _translate(text: str, target_code: str) -> str | None:
    if not text or target_code == "en":
        return text
    try:
        return GoogleTranslator(
            source="en",
            target=target_code
        ).translate(text)
    except Exception as exc:
        logger.warning("Translation failed: %s", type(exc).__name__)
        return None


def _translate_directions(text: str, target_code: str) -> tuple[str, str | None]:
    if MARKER_PREFIX in text or QUALIFIED_DIRECTION.search(text):
        return text, "source_preserved"
    values = PROTECTED_VALUES.findall(text)
    markers = [f"{MARKER_PREFIX}{index}__" for index in range(len(values))]
    replacements = iter(markers)
    masked = PROTECTED_VALUES.sub(lambda _: next(replacements), text)
    translated = _translate(masked, target_code)
    if not isinstance(translated, str) or not translated.strip():
        return text, "unavailable"
    if UNIT_TOKEN.findall(translated) != UNIT_TOKEN.findall(masked):
        return text, "source_preserved"
    for marker, value in zip(markers, values):
        if translated.count(marker) != 1:
            return text, "source_preserved"
        translated = translated.replace(marker, value)
    if MARKER_PREFIX in translated or PROTECTED_VALUES.findall(translated) != values:
        return text, "source_preserved"
    return translated, None


def _translate_medicines(
    medicines: list[dict], code: str, statuses: set[str],
) -> list[dict]:
    translated = []
    for med in medicines:
        m = med.copy()
        source_directions = {}
        for field in FIELDS_TO_TRANSLATE:
            if m.get(field):
                m[field], status = _translate_directions(m[field], code)
                if status:
                    statuses.add(status)
                if field != "plain_english" and m[field] != med[field]:
                    source_directions[field] = med[field]
        if source_directions:
            m["source_directions"] = source_directions
        translated.append(m)
    return translated


def translate_medicines(medicines: list[dict], target_lang: str) -> list[dict]:
    code = SUPPORTED_LANGUAGES.get(target_lang, "en")
    return medicines if code == "en" else _translate_medicines(medicines, code, set())


def translate_output(output: dict, lang: str) -> dict:
    code = SUPPORTED_LANGUAGES.get(lang, "en")
    if code == "en":
        return output
    statuses = set()
    output["medicines"] = _translate_medicines(output.get("medicines", []), code, statuses)

    if output.get("doctor_notes"):
        output["doctor_notes"], status = _translate_directions(output["doctor_notes"], code)
        if status:
            statuses.add(status)

    if "unavailable" in statuses:
        output["translation_status"] = "unavailable"
    elif statuses:
        output["translation_status"] = "source_preserved"
    return output
