# voice_summary.py
import os
from gtts import gTTS

# Language code mapping for gTTS
# voice.py
LANGUAGE_CODES = {
    "english": "en",
    "hindi": "hi",
    "kannada": "kn",
    "tamil": "ta",
    "telugu": "te",
    "bengali": "bn",
    "marathi": "mr",
    # add any other language supported by gTTS
}

def generate_voice_summary(prescription_data: dict, lang: str, output_path: str) -> bool:
    """
    Generate an MP3 voice summary from prescription data.
    
    Args:
        prescription_data: Dictionary containing 'medicines' list and 'doctor_notes' (optional)
                          Expected format:
                          {
                              "medicines": [
                                  {"name": "...", "plain_english": "..."},
                                  ...
                              ],
                              "doctor_notes": "..."
                          }
        lang: Language code or name (e.g., 'hindi', 'english', 'ta')
        output_path: Full path where the MP3 file will be saved.
    
    Returns:
        True if successful, False otherwise.
    """
    code = LANGUAGE_CODES.get(lang.lower(), "en")
    medicines = [
        medicine for medicine in prescription_data.get("medicines", [])
        if not medicine.get("uncertain") and medicine.get("plain_english")
    ]
    if not medicines and not prescription_data.get("doctor_notes"):
        return False
    
    # Build the script
    script_parts = []
    
    if lang.lower() == "english":
        script_parts.append("Here is your prescription summary.")
        for med in medicines:
            script_parts.append(
                f"For {med.get('name', 'this medicine')}, {med.get('plain_english', '')}."
            )
        doctor_note = prescription_data.get("doctor_notes")
        if doctor_note:
            script_parts.append(f"Doctor's note: {doctor_note}")
    else:
        for med in medicines:
            script_parts.append(f"{med.get('name', 'Medicine')}: {med['plain_english']}")
        doctor_note = prescription_data.get('doctor_notes', '')
        if doctor_note:
            script_parts.append(doctor_note)
    
    full_text = ". ".join(script_parts)
    if not full_text.strip():
        return False
    
    tts = gTTS(text=full_text, lang=code)
    tts.save(output_path)
    return True


# Example usage (if run directly)
if __name__ == "__main__":
    # Sample prescription data
    sample_data = {
        "medicines": [
            {
                "name": "Betaloc",
                "plain_english": "Take Betaloc (metoprolol) 100mg tablet twice daily — long term medication"
            },
            {
                "name": "Cimetidine",
                "plain_english": "Take Cimetidine (cimetidine) 100mg (2x50mg) tablet three times daily — long term medication"
            }
        ],
        "doctor_notes": "Take with food. Avoid alcohol."
    }
    
    output_file = "prescription_voice.mp3"
    success = generate_voice_summary(sample_data, "english", output_file)
    if success:
        print(f"Voice summary saved to {output_file}")
    else:
        print("Failed to generate voice summary.")
