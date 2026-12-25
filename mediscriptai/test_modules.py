import json
import copy
from pathlib import Path

from openfda import AdverseEventLookup, lookup_adverse_events
from translation import translate_output

# Configuration
desired_lang = "hindi"
file_path = Path(__file__).with_name("output.json")

def print_summary(data, title, lookup: AdverseEventLookup):
    print(f"--- {title} ---")
    print("\nMedicines:")
    for med in data["medicines"]:
        print(f"- {med['name']}: {med.get('plain_english', 'No instructions')}")

    print("\nopenFDA adverse-event reports:")
    for line in lookup.report_lines():
        print(line)
    print("\n" + "="*40 + "\n")


def main():
    # 1. Load data
    with open(file_path, "r") as f:
        claude_json = json.load(f)

    # 2. Look up adverse-event reports
    print(f"Analyzing medicines from {file_path}...\n")
    lookup = lookup_adverse_events(claude_json["medicines"])

    # 3. Create Translated Version
    translated_json = translate_output(copy.deepcopy(claude_json), desired_lang)

    # 4. Display both summaries
    print_summary(claude_json, "ENGLISH SUMMARY", lookup)
    print_summary(translated_json, f"{desired_lang.upper()} SUMMARY", lookup)


if __name__ == "__main__":
    main()

