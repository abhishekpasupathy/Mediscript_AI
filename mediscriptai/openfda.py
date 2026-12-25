import logging
from itertools import combinations
from time import monotonic

import requests
from pydantic import BaseModel, Field, computed_field, model_validator

from dose_grounding import has_partial_review, is_medicine_name, medicine_name_prefix

OPENFDA_EVENT_URL = "https://api.fda.gov/drug/event.json"
LOOKUP_BUDGET_SECONDS = 12
REQUEST_TIMEOUT_SECONDS = 4
LOOKUP_LIMITATION = (
    "openFDA counts reports that mention both searched names. Counts do not "
    "establish an interaction, clinical severity, or whether medicines are safe together."
)
logger = logging.getLogger(__name__)


class AdverseEventMatch(BaseModel):
    drugs: tuple[str, str]
    count: int = Field(gt=0, strict=True)

    @computed_field
    @property
    def description(self) -> str:
        noun = "report" if self.count == 1 else "reports"
        return f"{self.count:,} matching {noun}"


class AdverseEventLookup(BaseModel):
    total_pairs: int = Field(ge=0, strict=True)
    checked_pairs: int = Field(ge=0, strict=True)
    matches: list[AdverseEventMatch]
    excluded_uncertain: int = Field(default=0, ge=0, strict=True)

    @model_validator(mode="after")
    def validate_coverage(self) -> "AdverseEventLookup":
        if not len(self.matches) <= self.checked_pairs <= self.total_pairs:
            raise ValueError("Invalid openFDA lookup coverage")
        return self

    @computed_field
    @property
    def status(self) -> str:
        if self.total_pairs == 0:
            return "not_applicable"
        if self.checked_pairs == 0:
            return "unavailable"
        if self.checked_pairs < self.total_pairs:
            return "partial"
        return "complete"

    @computed_field
    @property
    def summary(self) -> str:
        message = self._coverage_summary()
        if self.excluded_uncertain:
            count = self.excluded_uncertain
            noun = "entry was" if count == 1 else "entries were"
            message += f" {count} uncertain medicine {noun} excluded."
        return message

    def _coverage_summary(self) -> str:
        if self.status == "not_applicable":
            return "Fewer than two distinct medicine names were available to search."
        coverage = f"Searched {self.checked_pairs} of {self.total_pairs} medicine pairs."
        if self.status == "unavailable":
            return f"openFDA lookup unavailable. {coverage}"
        if self.status == "partial":
            return f"openFDA lookup incomplete. {coverage}"
        if not self.matches:
            return f"No matching reports were found for the searched names. {coverage}"
        return coverage

    @computed_field
    @property
    def limitation(self) -> str:
        return LOOKUP_LIMITATION

    def report_lines(self) -> list[str]:
        return [
            self.summary,
            self.limitation,
            *(f"{' + '.join(match.drugs)}: {match.description}" for match in self.matches),
        ]


def _quoted_term(name: str) -> str:
    escaped = name.replace("\\", "\\\\").replace('"', '\\"')
    return f'patient.drug.medicinalproduct:"{escaped}"'


def _report_count(response: requests.Response) -> int:
    if response.status_code == 404:
        payload = response.json()
        error = payload.get("error") if isinstance(payload, dict) else None
        if (
            isinstance(error, dict)
            and error.get("code") == "NOT_FOUND"
            and error.get("message") == "No matches found!"
        ):
            return 0
    response.raise_for_status()
    if response.status_code != 200:
        raise ValueError("Unexpected openFDA response status")
    payload = response.json()
    count = payload["meta"]["results"]["total"]
    if type(count) is not int or count < 0:
        raise ValueError("Invalid openFDA report count")
    return count


def lookup_adverse_events(medicines: list[dict]) -> AdverseEventLookup:
    eligible = [
        item for item in medicines
        if not item.get("uncertain") or has_partial_review(item.get("review_fields", []))
    ]
    names = dict.fromkeys(
        name
        for item in eligible
        if (name := next((
            value.lower() for field in ("generic_name", "name")
            if is_medicine_name(value := medicine_name_prefix(item.get(field) or ""))
        ), ""))
    )
    total_pairs = len(names) * (len(names) - 1) // 2
    checked_pairs = 0
    matches = []
    deadline = monotonic() + LOOKUP_BUDGET_SECONDS

    if total_pairs:
        with requests.Session() as session:
            for drug_a, drug_b in combinations(names, 2):
                time_left = deadline - monotonic()
                if time_left <= 0:
                    break
                try:
                    response = session.get(
                        OPENFDA_EVENT_URL,
                        params={
                            "search": f"{_quoted_term(drug_a)} AND {_quoted_term(drug_b)}",
                            "limit": 1,
                        },
                        timeout=min(time_left, REQUEST_TIMEOUT_SECONDS),
                    )
                    count = _report_count(response)
                except requests.HTTPError as exc:
                    status = exc.response.status_code
                    logger.warning("openFDA pair lookup returned HTTP %s", status)
                    if status in (401, 403, 429):
                        break
                    continue
                except (requests.RequestException, ValueError, TypeError, KeyError) as exc:
                    logger.warning("openFDA pair lookup failed: %s", type(exc).__name__)
                    continue

                checked_pairs += 1
                if count:
                    matches.append(AdverseEventMatch(drugs=(drug_a, drug_b), count=count))

    return AdverseEventLookup(
        total_pairs=total_pairs, checked_pairs=checked_pairs, matches=matches,
        excluded_uncertain=len(medicines) - len(eligible),
    )
