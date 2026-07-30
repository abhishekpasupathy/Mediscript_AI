import requests
from itertools import combinations

OPENFDA_EVENT_URL = "https://api.fda.gov/drug/event.json"
REPORT_THRESHOLD = 100


def _clean_name(name) -> str:
    return str(name or "").strip().lower()


def check_interactions(medicines: list) -> list:
    interactions = []
    seen_pairs = set()

    drug_names = [
        _clean_name(m.get("generic_name") or m.get("name"))
        for m in medicines
        if isinstance(m, dict)
    ]
    unique_names = list(dict.fromkeys(name for name in drug_names if name))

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
            response = requests.get(
                OPENFDA_EVENT_URL,
                params={
                    "search": (
                        f'patient.drug.medicinalproduct:"{drug_a}"'
                        f' AND patient.drug.medicinalproduct:"{drug_b}"'
                    ),
                    "limit": 1,
                },
                timeout=10,
            )
            if response.status_code == 404:
                continue
            response.raise_for_status()
            if response.status_code == 200:
                data = response.json()
                count = (data.get("meta", {})
                             .get("results", {})
                             .get("total", 0))
                if count > REPORT_THRESHOLD:
                    severity = "severe" if count > 10000 else "moderate"
                    interactions.append({
                        "drugs":       [drug_a, drug_b],
                        "severity":    severity,
                        "count":       count,
                        "description": f"{count} adverse event reports found"
                    })
        except Exception as e:
            print(f"[OpenFDA] Error checking {drug_a}+{drug_b}: {e}")

    return interactions
