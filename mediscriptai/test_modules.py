import json
import copy
from pathlib import Path

from openfda import check_interactions
from translation import translate_output

# Configuration
desired_lang = "hindi"
file_path = Path(__file__).with_name("output.json")

def assess_interaction_risk(interactions):
    """
    interactions: list of dicts, each with 'severity' (string) and 'report_count'
    Returns: (high_risk_flag, warning_message)
    """
    severity_to_percent = {
        'high': 80,
        'moderate': 40,
        'low': 10,
        'minor': 5
    }
    high_risk = False
    for inter in interactions:
        sev = inter.get('severity', '').lower()
        percent = severity_to_percent.get(sev, 0)
        inter['severity_percent'] = percent
        if percent >= 50:
            high_risk = True
    warning = "Please consult a doctor moving forward." if high_risk else ""
    return high_risk, warning

def print_summary(data, title):
    print(f"--- {title} ---")
    print("\nMedicines:")
    for med in data["medicines"]:
        print(f"- {med['name']}: {med.get('plain_english', 'No instructions')}")

    print("\nInteractions & Risks:")
    if not data.get("interactions"):
        print("No interactions recorded.")
    else:
        for inter in data["interactions"]:
            print(f"\nInteraction: {inter['drugs']}")
            print(f"Severity: {inter['severity']}")
            print(f"Effects: {inter['effects']}")
            print(f"Warning: {inter['warning']}")
            print(f"Description: {inter['description']}")
    print("\n" + "="*40 + "\n")


def main():
    # 1. Load data
    with open(file_path, "r") as f:
        claude_json = json.load(f)

    if "doctor_notes" not in claude_json:
        claude_json["doctor_notes"] = "Follow the dosage instructions carefully."

    # 2. Get Interactions (English)
    print(f"Analyzing medicines from {file_path}...\n")
    claude_json["interactions"] = check_interactions(claude_json["medicines"])

    # 3. Create Translated Version
    translated_json = translate_output(copy.deepcopy(claude_json), desired_lang)

    # 4. Display both summaries
    print_summary(claude_json, "ENGLISH SUMMARY")
    print_summary(translated_json, f"{desired_lang.upper()} SUMMARY")


if __name__ == "__main__":
    main()

