import json
from unittest.mock import Mock

import pytest
import requests

import openfda


PAIR = [{"name": "Example A"}, {"name": "Example B"}]
THREE_MEDICINES = [*PAIR, {"name": "Example C"}]


def _response(status, body):
    response = requests.Response()
    response.status_code = status
    response.url = openfda.OPENFDA_EVENT_URL
    response._content = json.dumps(body).encode("utf-8")
    return response


def _count_response(count):
    return _response(200, {"meta": {"results": {"total": count}}})


def test_fewer_than_two_distinct_names_make_no_request(monkeypatch):
    get = Mock()
    monkeypatch.setattr(requests.Session, "get", get)
    lookup = openfda.lookup_adverse_events([
        {"name": "Example A", "generic_name": "Example Generic"},
        {"name": " example generic "},
    ])
    assert lookup.status == "not_applicable"
    assert lookup.total_pairs == lookup.checked_pairs == 0
    get.assert_not_called()


def test_uncertain_entries_are_excluded_from_openfda_requests(monkeypatch):
    get = Mock(return_value=_count_response(0))
    monkeypatch.setattr(requests.Session, "get", get)
    lookup = openfda.lookup_adverse_events([
        *PAIR, {"name": "Unreadable 50 mg - 1 tab QD", "uncertain": True},
    ])
    assert lookup.total_pairs == lookup.checked_pairs == 1
    assert lookup.excluded_uncertain == 1
    assert "1 uncertain medicine entry was excluded" in lookup.summary
    assert "Unreadable" not in get.call_args.kwargs["params"]["search"]


def test_agreed_name_remains_eligible_when_only_frequency_is_disputed(monkeypatch):
    get = Mock(return_value=_count_response(0))
    monkeypatch.setattr(requests.Session, "get", get)
    lookup = openfda.lookup_adverse_events([
        PAIR[0],
        {**PAIR[1], "uncertain": True, "review_fields": ["frequency"]},
        {"name": "Unknown", "uncertain": True, "review_fields": ["name"]},
    ])
    assert lookup.checked_pairs == 1
    assert lookup.excluded_uncertain == 1


def test_explicit_no_match_counts_as_a_completed_lookup(monkeypatch):
    get = Mock(return_value=_response(404, {
        "error": {"code": "NOT_FOUND", "message": "No matches found!"},
    }))
    monkeypatch.setattr(requests.Session, "get", get)
    lookup = openfda.lookup_adverse_events(PAIR)
    assert lookup.status == "complete"
    assert lookup.checked_pairs == lookup.total_pairs == 1
    assert lookup.matches == []
    assert lookup.summary.startswith("No matching reports")


@pytest.mark.parametrize("count", [1, 10001])
def test_counts_are_not_filtered_or_mapped_to_severity(monkeypatch, count):
    get = Mock(return_value=_count_response(count))
    monkeypatch.setattr(requests.Session, "get", get)
    lookup = openfda.lookup_adverse_events([
        {"name": "Brand", "generic_name": "Gen A"},
        {"name": 'Example "B"'},
    ])
    assert lookup.status == "complete"
    assert lookup.matches[0].drugs == ("gen a", 'example "b"')
    assert lookup.matches[0].count == count
    assert "severity" not in lookup.matches[0].model_dump()
    assert get.call_args.kwargs["params"]["search"] == (
        'patient.drug.medicinalproduct:"gen a" AND '
        'patient.drug.medicinalproduct:"example \\"b\\""'
    )


@pytest.mark.parametrize(
    "result",
    [
        requests.Timeout(),
        _response(404, {"error": {"code": "NOT_FOUND", "message": "Unknown route"}}),
        _response(500, {}),
        _response(200, {}),
        _count_response(True),
        _count_response(-1),
        _count_response("0"),
    ],
)
def test_failed_pair_never_counts_as_zero_matches(monkeypatch, result):
    get = Mock(side_effect=[result])
    monkeypatch.setattr(requests.Session, "get", get)
    lookup = openfda.lookup_adverse_events(PAIR)
    assert lookup.status == "unavailable"
    assert lookup.checked_pairs == 0
    assert lookup.matches == []
    assert "unavailable" in lookup.summary


def test_rate_limit_keeps_prior_results_and_leaves_unsearched_pairs(monkeypatch):
    get = Mock(side_effect=[_count_response(2), _response(429, {})])
    monkeypatch.setattr(requests.Session, "get", get)
    lookup = openfda.lookup_adverse_events(THREE_MEDICINES)
    assert (lookup.checked_pairs, lookup.total_pairs) == (1, 3)
    assert lookup.status == "partial"
    assert lookup.matches[0].count == 2
    assert get.call_count == 2


def test_expired_time_budget_leaves_remaining_pairs_unsearched(monkeypatch):
    monkeypatch.setattr(openfda, "monotonic", Mock(side_effect=[0, 0, 13]))
    get = Mock(return_value=_count_response(0))
    monkeypatch.setattr(requests.Session, "get", get)
    lookup = openfda.lookup_adverse_events(THREE_MEDICINES)
    assert get.call_count == 1
    assert (lookup.status, lookup.checked_pairs, lookup.total_pairs) == ("partial", 1, 3)
    assert lookup.matches == []
