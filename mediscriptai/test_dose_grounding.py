import runpy
import sys
from pathlib import Path
from unittest.mock import Mock

import pytest

from dose_grounding import ground_directions
import llm
import ocr
import translation
import voice


@pytest.mark.parametrize(
    "dose", ["50 ug", "50 ng", "0.5 mg", "0,5 mg", "100 µg", "50mcg", "125 mg/5 mL"],
)
def test_grounded_dose_preserves_the_literal_amount_and_unit(dose):
    medicine = ground_directions(
        {"name": "Example", "dosage": dose, "plain_english": "Invented directions"},
        f"Example {dose}",
    )
    assert medicine["dosage"] == dose
    assert medicine["plain_english"] == dose
    assert not medicine.get("uncertain")


@pytest.mark.parametrize(
    ("source", "dose"),
    [
        ("Example 50 ng", "50 mg"),
        ("Example 50 ug\nAnother medicine 50 mg", "50 mg"),
        ("Example 0.5 mg", "5 mg"),
        ("Example 0.5 - 1 mg", "1 mg"),
        ("Example 5 mg / mL", "5 mg"),
        ("Example 2 x 50 mg", "50 mg"),
        ("Example 50 mg and 20 mg", "50 mg"),
    ],
)
def test_unsupported_dose_never_reaches_patient_facing_directions(source, dose):
    medicine = ground_directions(
        {"name": "Example", "dosage": dose, "plain_english": f"Take {dose}"},
        source,
    )
    assert medicine["uncertain"] is True
    assert medicine["dosage"] is None
    assert "plain_english" not in medicine


def test_rejects_directions_that_truncate_a_concentration():
    medicine = ground_directions(
        {"name": "Example", "instructions": "5 mg"},
        "Example 5 mg/mL",
    )
    assert medicine["uncertain"] is True
    assert medicine["instructions"] is None


def test_split_ocr_row_without_rewriting_amount_or_abbreviation():
    row = "Example 100mg - 1 tab BD"
    result = ground_directions(
        {"name": row, "dosage": "100 mg", "source_line": 2},
        f"RX\n{row}",
    )
    assert result == {
        "name": "Example", "source_line": 2, "dosage": "100mg",
        "instructions": "1 tab", "frequency": "BD",
        "plain_english": "100mg; 1 tab; BD",
    }


@pytest.mark.parametrize(
    ("field", "value"),
    [
        ("frequency", "1 tab"),
        ("frequency", "5 days"),
        ("duration", "BD"),
        ("instructions", "BD"),
        ("instructions", "1 tab BD"),
        ("instructions", "for 5 days"),
        ("instructions", "Example"),
    ],
)
def test_rejects_literal_text_from_the_wrong_field(field, value):
    row = "Example 50 mg - 1 tab BD for 5 days"
    result = ground_directions({"name": "Example", field: value}, row)
    assert result["uncertain"] is True
    assert result[field] is None
    assert "plain_english" not in result


def test_every_interval_cannot_be_used_as_a_duration():
    row = "Example 50 mg - 1 tab every 2 days"
    result = ground_directions({"name": "Example", "duration": "2 days"}, row)
    assert result["uncertain"] is True
    assert result["duration"] is None


def test_keeps_literal_directions_when_the_fields_match():
    directions = {
        "dosage": "50 mg",
        "instructions": "1 tab after food",
        "frequency": "every 2 days",
        "duration": "for 2 weeks",
    }
    row = "Example 50 mg - 1 tab after food every 2 days for 2 weeks"
    result = ground_directions({"name": "Example", **directions}, row)
    assert {field: result[field] for field in directions} == directions
    assert not result.get("uncertain")


def test_unrecognized_frequency_remains_unexpanded():
    row = "Example 50 mg - 2 tabs TTD"
    result = ground_directions({"name": row}, row)
    assert result["name"] == "Example"
    assert result["frequency"] is None
    assert result["uncertain"]
    assert "plain_english" not in result


def test_schedule_with_hyphens_does_not_remove_the_strength():
    row = "Example Cedar 50 mg - 1-0-1"
    result = ground_directions({"name": "Example Cedar", "dosage": "50 mg", "frequency": "1-0-1"}, row)
    assert result["dosage"] == "50 mg"
    assert result["frequency"] == "1-0-1"
    assert not result.get("uncertain")


def test_frequency_disagreement_keeps_agreed_amount_and_tablet_count():
    row = "Example 50 mg - 2 tabs TID"
    result = ground_directions(
        {"name": "Example", "frequency": "TID"}, row, frozenset({1}),
        {1: "Example 50mg - 2 tabs TTD"},
    )
    assert result["review_fields"] == ["frequency"]
    assert result["dosage"] == "50 mg"
    assert result["instructions"] == "2 tabs"
    assert result["frequency"] is None
    assert "plain_english" not in result


def test_ocr_comparison_cannot_reinstate_a_conflicting_frequency():
    result = ground_directions(
        {"name": "Example", "frequency": "BD"},
        "Example 50 mg BD TID", frozenset({1}), {1: "Example 50mg BD TID"},
    )
    assert result["dosage"] == "50 mg"
    assert result["frequency"] is None
    assert "frequency" in result["review_fields"]


def test_name_disagreement_hides_all_directions():
    result = ground_directions(
        {"name": "Example A", "dosage": "50 mg"}, "Example A 50 mg",
        frozenset({1}), {1: "Example B 50 mg"},
    )
    assert result["review_fields"] == ["name"]
    assert result["dosage"] is None


def test_unit_disagreement_keeps_unit_withheld():
    result = ground_directions(
        {"name": "Example"}, "Example 50 mg", frozenset({1}), {1: "Example 50 ng"},
    )
    assert result["review_fields"] == ["dosage"]
    assert result.get("dosage") is None


def test_model_cannot_ground_directions_against_wrong_source_line():
    result = ground_directions(
        {"name": "Example", "dosage": "100 mg", "source_line": 1},
        "Other 100 mg\nExample 100 mg",
    )
    assert result["uncertain"] is True
    assert result["dosage"] is None

def test_retains_translated_fields_and_the_verbatim_source(monkeypatch):
    monkeypatch.setattr(translation, "_translate", lambda text, _: f"पाठ {text}")
    result = translation.translate_output(
        {"medicines": [{
            "dosage": "50 µg",
            "instructions": "1 tablet",
            "frequency": "2 times",
        }]},
        "hindi",
    )["medicines"][0]
    assert result["dosage"] == "50 µg"
    assert result["instructions"] == "पाठ 1 tablet"
    assert result["frequency"] == "पाठ 2 times"
    assert result["source_directions"] == {"instructions": "1 tablet", "frequency": "2 times"}


@pytest.mark.parametrize(
    "translate",
    [
        lambda text: text.replace("__MEDISCRIPTVALUE0__", "50 mg"),
        lambda text: f"{text} mg",
        lambda text: f"{text} 100",
    ],
)
def test_translation_reverts_when_amounts_or_units_change(monkeypatch, translate):
    monkeypatch.setattr(translation, "_translate", lambda text, _: translate(text))
    result = translation.translate_medicines(
        [{"plain_english": "Synthetic 50 µg"}], "hindi",
    )
    assert result[0]["plain_english"] == "Synthetic 50 µg"


def test_translation_preserves_spelled_out_quantity(monkeypatch):
    monkeypatch.setattr(
        translation, "_translate",
        lambda text, _: f"पाठ {text.replace('one tablet', 'two tablets')}",
    )
    result = translation.translate_medicines([{"instructions": "Take one tablet"}], "hindi")[0]
    assert result["instructions"] == "पाठ Take one tablet"

    monkeypatch.setattr(
        translation, "_translate", lambda text, _: text.replace("__MEDISCRIPTVALUE0__", "two"),
    )
    result = translation.translate_medicines([{"instructions": "Take one tablet"}], "hindi")[0]
    assert result["instructions"] == "Take one tablet"


def test_continuation_cannot_take_directions_from_the_next_medicine():
    result = ground_directions(
        {"name": "Example", "dosage": "50 mg"},
        "Example 50 mg\nOther 10 mg\n1 tab BD",
    )
    assert result["plain_english"] == "50 mg"
    assert "frequency" not in result


def test_conflicting_continuation_is_flagged_instead_of_overwriting_frequency():
    result = ground_directions(
        {"name": "Example", "dosage": "50 mg"},
        "Example 50 mg BD\nTID",
    )
    assert result["uncertain"]
    assert result["frequency"] is None
    assert result["review_source_line"] == 2


def test_continuation_keeps_direction_fragments_on_both_sides_of_frequency():
    result = ground_directions(
        {"name": "Example", "dosage": "50 mg", "instructions": "1 tab after food"},
        "Example 50 mg\n1 tab BD after food",
        line_bounds={1: (10, 10, 100, 30), 2: (10, 50, 165, 70)},
    )
    assert not result.get("uncertain")
    assert result["frequency"] == "BD"
    assert result["instructions"] == "1 tab; after food"


def test_voice_skips_an_unverified_transcription(monkeypatch, tmp_path):
    service = Mock()
    monkeypatch.setattr(voice, "gTTS", service)
    assert voice.generate_voice_summary(
        {"medicines": [{"name": "Example", "uncertain": True, "plain_english": "unverified"}]},
        "english",
        str(tmp_path / "summary.mp3"),
    ) is False
    service.assert_not_called()


def test_non_english_voice_keeps_each_medicine_name(monkeypatch, tmp_path):
    service = Mock()
    monkeypatch.setattr(voice, "gTTS", service)
    assert voice.generate_voice_summary({"medicines": [
        {"name": "Example Echo", "plain_english": "0,5 mg"},
        {"name": "Example Foxtrot", "plain_english": "125 mg/5 mL"},
    ]}, "hindi", str(tmp_path / "summary.mp3"))
    assert service.call_args.kwargs["lang"] == "hi"
    assert service.call_args.kwargs["text"] == "Example Echo: 0,5 mg. Example Foxtrot: 125 mg/5 mL"


@pytest.mark.parametrize("choice", [None, "HiNdI"])
def test_cli_preserves_normalized_or_interactive_language(monkeypatch, tmp_path, choice):
    import json

    cli = Path(__file__).with_name("run_full.py")
    args = [str(cli), "synthetic.jpg"]
    if choice is not None:
        args.append(choice)
    monkeypatch.setattr(sys, "argv", args)
    monkeypatch.setattr("builtins.input", lambda _: "2")
    monkeypatch.setattr(ocr, "read_prescription", lambda _: ocr.OCRReading("Example", 90.0))
    monkeypatch.setattr(llm, "to_json", lambda *_: {"medicines": [{"name": "Example"}]})
    monkeypatch.setattr(voice, "generate_voice_summary", lambda *_: False)
    monkeypatch.chdir(tmp_path)
    runpy.run_path(str(cli), run_name="__main__")
    assert json.loads((tmp_path / "output.json").read_text())["language"] == "hindi"
