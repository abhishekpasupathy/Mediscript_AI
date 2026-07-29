# llm.py
import json
import os
import time
from groq import Groq, RateLimitError

_client = None

def _load():
    global _client
    if _client is None:
        api_key = os.environ.get("GROQ_API_KEY")
        if not api_key:
            raise EnvironmentError(
                "GROQ_API_KEY not set.\n"
                "Get a free key at: https://console.groq.com\n"
                "Then run: export GROQ_API_KEY=your_key_here"
            )
        _client = Groq(api_key=api_key)  # Use env var, not hardcoded
        print("[LLM] Groq (Llama 3) ready.")
    return _client


def to_json(raw_text: str) -> dict:
    """
    Takes raw OCR output and returns structured JSON.
    Uses Groq + Llama 3.1 8B (smaller, cheaper) with retry on rate limits.
    """
    client = _load()

    # Shortened prompt - keeps all critical rules but removes verbose examples
    prompt = f"""Parse prescription OCR text into JSON. Fix OCR errors using medical knowledge.

CRITICAL RULES:
- Correct common OCR errors:
  * 'h' at start → 'L' (e.g. hipinta → Lipenta)
  * 'ug'/'ng' → 'mg'
  * '0'/'o' confusion in dosages
  * 'cab.'/'wtab.'/'ab.' → 'Tab.'
  * 'f' misread as 't' (Befaloc → Betaloc)
  * 'rn' → 'm' (Dorzolamidvrn → Dorzolamidum)
- Dosage with multiple tablets: "2 tabs 50mg" → dosage = "100mg (2x50mg)"
- Frequency: BD/TDS/QD/OD → twice/thrice/once daily. Patterns like "1+ab" = twice daily.
- Include generic_name field (lowercase) for every medicine (e.g., 'metoprolol', 'amlodipine').
- plain_english format: "Take [brand] ([generic]) [dosage] [form] [frequency] [timing] — long term medication"
- If uncertain, set "uncertain": true but still fill plain_english with '— please verify with your doctor'.
- Ignore non-medicine lines (addresses, DEA#, signatures, phone numbers).
- Frequency corrections: 
  * 'TD' or 'tid' → 'three times daily' (not twice daily)
  * 'BD' or 'bid' → 'twice daily'
  * 'QD' or 'od' → 'once daily'
- Drug name corrections: 
  * 'Oxprelol' → 'Oxprenolol' (generic 'oxprenolol')
  * 'Befaloc' → 'Betaloc' (generic 'metoprolol')
  * 'Dorzolamidvm' → 'Dorzolamide' (generic 'dorzolamide')
- The 'instructions' field should contain dosing instructions (e.g., 'Take 1 tablet', 'Take 2 tablets with food'), NOT the raw OCR text.
  If unclear, set instructions to null.

Raw OCR text:
{raw_text}

Return ONLY valid JSON (no markdown, no explanation):
{{"medicines":[{{"name":"...","form":"Tab/Cap/Inj/Syrup","dosage":"...","frequency":"...","duration":null,"instructions":"...","plain_english":"...","generic_name":"...","uncertain":false}}]}}"""

    # Retry logic for rate limits (429)
    max_retries = 3
    base_delay = 60  # seconds

    for attempt in range(max_retries):
        try:
            response = client.chat.completions.create(
                model="llama-3.1-8b-instant",  # smaller, cheaper model
                messages=[
                    {
                        "role": "system",
                        "content": "You are a medical prescription parser. You only respond with valid JSON, no markdown, no explanation."
                    },
                    {
                        "role": "user",
                        "content": prompt
                    }
                ],
                temperature=0.1,
                max_tokens=1500,
            )
            break  # success
        except RateLimitError as e:
            if attempt == max_retries - 1:
                raise  # re-raise on last attempt
            wait = base_delay * (2 ** attempt)  # 60, 120, 240 seconds
            print(f"[LLM] Rate limit hit, waiting {wait}s... (attempt {attempt+1}/{max_retries})")
            time.sleep(wait)
        except Exception as e:
            # Other errors (e.g., network) – raise immediately
            raise

    text = response.choices[0].message.content.strip()

    # Strip markdown fences if present
    if text.startswith("```"):
        lines = text.split("\n")
        text = "\n".join(lines[1:-1] if lines[-1] == "```" else lines[1:])
        text = text.strip()

    try:
        return json.loads(text)
    except json.JSONDecodeError:
        return {
            "medicines": [],
            "parse_error": "LLM response was not valid JSON.",
            "raw_response": text,
        }
