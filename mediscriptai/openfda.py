import requests
from itertools import combinations

def check_interactions(medicines: list) -> list:
    interactions = []
    seen_pairs = set()

    drug_names = [m["name"] for m in medicines]

    # Remove duplicates from the list first
    unique_names = list(dict.fromkeys(drug_names))

    pairs = list(combinations(unique_names, 2))

    for drug_a, drug_b in pairs:
        # Skip same drug against itself
        if drug_a == drug_b:
            continue

        # Skip already seen pairs
        pair_key = tuple(sorted([drug_a, drug_b]))
        if pair_key in seen_pairs:
            continue
        seen_pairs.add(pair_key)

        try:
            url = (
                f'https://api.fda.gov/drug/event.json?'
                f'search=patient.drug.medicinalproduct:"{drug_a}"'
                f'+AND+patient.drug.medicinalproduct:"{drug_b}"'
                f'&limit=1'
            )
            response = requests.get(url, timeout=5)
            if response.status_code == 200:
                data = response.json()
                count = (data.get("meta", {})
                             .get("results", {})
                             .get("total", 0))
                if count > 100:
                    severity = "severe" if count > 10000 else "moderate"
                    interactions.append({
                        "drugs":       [drug_a, drug_b],
                        "severity":    severity,
                        "description": f"{count} adverse event reports found"
                    })
        except Exception as e:
            print(f"[OpenFDA] Error checking {drug_a}+{drug_b}: {e}")

    return interactions
