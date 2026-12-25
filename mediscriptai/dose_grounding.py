import re


DIRECTION_FIELDS = ("dosage", "frequency", "duration", "instructions")
REVIEW_FIELDS = ("name", *DIRECTION_FIELDS)
REVIEW_LABELS = {
    "name": "medicine name",
    "dosage": "amount or unit",
    "frequency": "frequency",
    "duration": "duration",
    "instructions": "directions",
}
AMOUNT = r"\d+(?:[.,]\d+)?"
WORD_NUMBER = (
    r"(?:zero|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|"
    r"thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|"
    r"twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety|hundred|thousand|"
    r"half|halves|quarter|quarters)"
)
DOSE_UNIT = r"(?:mg|mcg|[µμu]g|ng|g|ml|[µμu]l|iu|units?)"
DOSE = re.compile(
    rf"(?<![\w.,]){AMOUNT}[ \t]*{DOSE_UNIT}(?!\w)"
    rf"(?:[ \t]*/[ \t]*(?:{AMOUNT}[ \t]*)?(?:ml|[µμu]l|l)(?!\w))?",
    re.IGNORECASE,
)
COMPOUND_BEFORE = re.compile(r"\d\s*(?:[-–−~×x*/+]|to)\s*$", re.IGNORECASE)
COMPOUND_AFTER = re.compile(r"^\s*(?:[/+×*%]|[-–−~]\s*\d|(?:x|to)\s*\d)", re.IGNORECASE)
NUMBER = rf"(?:{AMOUNT}|{WORD_NUMBER})"
COUNT_UNIT = r"(?:tabs?|tablets?|caps?|capsules?|puffs?|drops?|sachets?)"
TABLET_COUNT = rf"{NUMBER}\s+{COUNT_UNIT}"
FREQUENCY = r"(?:BD|BID|TID|TDS|QD|OD|QID|QHS)"
TIME_UNIT = r"(?:hours?|hrs?|days?|weeks?|wks?|months?|years?)"
NUMERIC_SCHEDULE = r"\d+(?:\s*[-–]\s*\d+){2,3}(?!\d|\s*[-–]\s*\d)"
SCHEDULE = (
    rf"(?:every\s+(?:{NUMBER}\s+)?{TIME_UNIT}|"
    rf"(?:once|twice|thrice|{NUMBER}\s+times?)\s+"
    r"(?:daily|weekly|monthly|a\s+day|per\s+day|a\s+week|per\s+week)|"
    rf"{NUMERIC_SCHEDULE}|daily|weekly|monthly|"
    rf"{FREQUENCY})"
)
DIRECTION_SPANS = re.compile(
    rf"(?<![\w.,])(?:(?P<frequency>{SCHEDULE})|"
    rf"(?:(?:for|x)\s*)?(?P<duration>{NUMBER}\s*{TIME_UNIT}))(?!\w|[.,]\d)",
    re.IGNORECASE,
)
CONTINUATION_INSTRUCTION = re.compile(
    rf"(?:(?P<count>(?:take\s+)?{TABLET_COUNT})|"
    r"(?:before|after|with)\s+(?:food|meals?|breakfast|lunch|dinner)|"
    r"(?:on an empty stomach|by mouth|orally))\b",
    re.IGNORECASE,
)
CONTINUATION_START = re.compile(
    rf"(?:take\b|[-−]?{NUMBER}\s+{COUNT_UNIT}\b|"
    r"(?:before|after|with)\s+(?:food|meals?|breakfast|lunch|dinner)\b|"
    r"for\s+\d)",
    re.IGNORECASE,
)
INLINE_DIRECTION = re.compile(rf"(?<!\w)(?:{TABLET_COUNT})(?!\w)", re.IGNORECASE)
NAME_SEPARATOR = re.compile(r"\s[-–—]\s|:\s")
COMPARISON_SUFFIX = re.compile(
    r"\s*(?:[-–:]\s*)?(?P<instructions>\d+\s+[a-z]+)?"
    r"(?:\s*(?P<frequency>[a-z]+))?\s*",
    re.IGNORECASE,
)
NON_MEDICINE_TOKEN = re.compile(
    rf"(?:{SCHEDULE}|{DOSE_UNIT}|{COUNT_UNIT}|prn|sos|stat|po|iv|im|sc)",
    re.IGNORECASE,
)


def review_message(fields: list[str]) -> str:
    return "Review required: " + ", ".join(REVIEW_LABELS[field] for field in fields) + "."


def has_partial_review(fields: list[str]) -> bool:
    return bool(fields) and "name" not in fields and all(field in REVIEW_FIELDS for field in fields)


def _has_literal(text: str, value: str) -> bool:
    return re.search(rf"(?<!\w){re.escape(value)}(?!\w)", text) is not None


def _single_dose(line: str) -> re.Match[str] | None:
    matches = list(DOSE.finditer(line))
    if len(matches) != 1:
        return None
    match = matches[0]
    suffix = line[match.end():]
    prefix = line[:match.start()]
    if prefix.endswith(("-", "−", "–")) or COMPOUND_BEFORE.search(prefix):
        return None
    if COMPOUND_AFTER.match(suffix) and not re.match(
        rf"(?:\s*[-–]\s*{TABLET_COUNT}(?!\w)|\s+[-–]\s+{NUMERIC_SCHEDULE}(?!\w))",
        suffix, re.IGNORECASE,
    ):
        return None
    return match


def _literal_dose(line: str, dose: str) -> str | None:
    match = _single_dose(line)
    if match and "".join(match.group().split()) == "".join(dose.split()):
        return match.group()
    return None


def medicine_name_prefix(value: str) -> str:
    boundary = min(
        (
            match.start()
            for pattern in (DOSE, INLINE_DIRECTION, NAME_SEPARATOR)
            if (match := pattern.search(value))
        ),
        default=len(value),
    )
    return value[:boundary].strip(" \t-–:;,")


def is_medicine_name(value: str) -> bool:
    return any(char.isalpha() for char in value) and not NON_MEDICINE_TOKEN.fullmatch(value)


def _continuation_fields(line: str) -> dict[str, str] | None:
    """Parse a directions-only line. An empty mapping signals possible directions for review."""
    text = re.sub(r"^[-–—]\s+", "", line.strip(" \t:;,"))
    if not text or DOSE.search(text):
        return None
    if not (CONTINUATION_START.match(text) or CONTINUATION_INSTRUCTION.match(text)
            or DIRECTION_SPANS.match(text)):
        return None
    fields = {}
    instructions = []
    has_count = False
    tail = text
    while tail:
        tail = re.sub(r"^[-–—]\s+", "", tail.lstrip(" \t,;:."))
        if not tail:
            break
        if span := DIRECTION_SPANS.match(tail):
            field = "frequency" if span["frequency"] is not None else "duration"
            if field in fields:
                return {}
            fields[field] = span.group()
        elif span := CONTINUATION_INSTRUCTION.match(tail):
            if span["count"]:
                if has_count:
                    return {}
                has_count = True
            instructions.append(span.group())
        else:
            return {}
        tail = tail[span.end():]
    if instructions:
        # Preserve contiguous wording and keep separated instruction fragments in source order.
        start = text.index(instructions[0])
        end = text.rindex(instructions[-1]) + len(instructions[-1])
        value = text[start:end]
        fields["instructions"] = "; ".join(instructions) if DIRECTION_SPANS.search(value) else value
    return fields


def _name_key(value: str) -> str:
    return " ".join(value.casefold().split())


def _direction_text(line: str) -> str:
    name = medicine_name_prefix(line)
    return line[line.find(name) + len(name):]


def _following_directions(
    lines: list[str], source_number: int, review_lines: frozenset[int],
    line_bounds: dict[int, tuple[int, int, int, int]] | None,
) -> tuple[dict[str, str], int | None, int | None]:
    following = {}
    first_line = None
    bounds_by_line = line_bounds or {}
    previous = bounds_by_line.get(source_number)
    anchor_left = previous[0] if previous else 0
    for number, line in enumerate(lines[source_number:], source_number + 1):
        fields = _continuation_fields(line)
        bounds = bounds_by_line.get(number)
        if not bounds or not previous:
            if fields is not None:
                return {}, first_line or number, number
            break
        height = max(previous[3] - previous[1], bounds[3] - bounds[1])
        if bounds[1] - previous[3] > 4 * height:
            break
        if bounds[1] < previous[1] + height / 2 or not (
            anchor_left - height <= bounds[0] <= anchor_left + 2 * height
        ):
            continue
        previous = bounds
        if fields is None:
            break
        if first_line is None:
            first_line = number
        if not fields or number in review_lines or any(
            field in following and following[field] != value for field, value in fields.items()
        ):
            return {}, first_line, number
        following.update(fields)
    return following, first_line, None


def _comparison_fields(line: str) -> dict[str, str | None]:
    amounts = list(DOSE.finditer(line))
    if len(amounts) != 1:
        return {}
    dose = _single_dose(line)
    fields = {"dosage": dose.group() if dose else None}
    printed = line[amounts[0].end():]
    suffix = COMPARISON_SUFFIX.fullmatch(printed)
    if suffix:
        for field, pattern in (("instructions", TABLET_COUNT), ("frequency", FREQUENCY)):
            value = suffix[field]
            if value:
                fields[field] = value if re.fullmatch(pattern, value, re.IGNORECASE) else None
    else:
        parsed = _continuation_fields(printed)
        if parsed == {}:
            fields.update(dict.fromkeys(("frequency", "duration", "instructions")))
        elif parsed:
            fields.update(parsed)
    return fields


def _review_directions(line: str, alternate: str, directions: dict[str, str]):
    primary = _comparison_fields(line)
    secondary = _comparison_fields(alternate)
    retained = {}
    disputed = []
    for field in DIRECTION_FIELDS:
        if field not in primary and field not in secondary and field not in directions:
            continue
        if field in primary or field in secondary:
            value, other = primary.get(field), secondary.get(field)
            if field == "dosage" and value and other:
                other = _literal_dose(alternate, value)
                if other and "".join(other.split()) == "".join(value.split()):
                    other = value
        else:
            value = directions[field]
            other = value if _is_supported(line, field, value) and _is_supported(
                alternate, field, value,
            ) else None
        if value and value == other:
            retained[field] = value
        else:
            disputed.append(field)
    return retained, disputed


def _is_supported(line: str, field: str, value: str) -> bool:
    if field == "dosage":
        return _literal_dose(line, value) is not None
    directions = _direction_text(line)
    spans = list(DIRECTION_SPANS.finditer(directions))
    if field in ("frequency", "duration"):
        return any(
            match[field] is not None and value in (match.group(), match[field])
            for match in spans
        )
    reserved = [*DOSE.finditer(directions), *spans]
    return any(
        all(span.end() <= match.start() or match.end() <= span.start() for match in reserved)
        for span in re.finditer(rf"(?<![\w.,]){re.escape(value)}(?!\w|[.,]\d)", directions)
    )


def _matches_continuation(field: str, printed: str | None, value: str) -> bool:
    if printed is None:
        return False
    if printed == value:
        return True
    if field == "instructions" and "; " in printed:
        return value in printed.split("; ") or value == printed.replace("; ", " ")
    if field == "duration" and (span := DIRECTION_SPANS.fullmatch(printed)):
        return span["duration"] == value
    return False


def _flag_directions(
    grounded: dict, line: str, requested_dose: str | None, review_line: int,
) -> dict:
    dose = _single_dose(line)
    dosage = _literal_dose(line, requested_dose) if requested_dose else dose.group() if dose else None
    review_fields = [field for field in DIRECTION_FIELDS if field != "dosage" or dosage is None]
    grounded.update(dict.fromkeys(review_fields))
    grounded.update(
        dosage=dosage, uncertain=True, review_source_line=review_line, review_fields=review_fields,
    )
    return grounded


def ground_directions(
    medicine: dict, raw_text: str, review_lines: frozenset[int] = frozenset(),
    alternate_lines: dict[int, str] | None = None,
    line_bounds: dict[int, tuple[int, int, int, int]] | None = None,
) -> dict:
    """Link a medicine to its OCR line and verify its printed directions."""
    grounded = medicine.copy()
    grounded.pop("plain_english", None)
    name = medicine_name_prefix(medicine["name"])
    if not is_medicine_name(name):
        name = "Unresolved medicine"
    grounded["name"] = name
    requested_line = grounded.pop("source_line", None)
    lines = raw_text.splitlines()
    candidates = [
        (number, line) for number, line in enumerate(lines, 1)
        if _name_key(medicine_name_prefix(line)) == _name_key(name)
    ]
    directions = {
        field: medicine[field].strip()
        for field in DIRECTION_FIELDS
        if medicine.get(field) and medicine[field].strip()
    }

    if requested_line is not None:
        candidates = [candidate for candidate in candidates if candidate[0] == requested_line]
    if len(candidates) > 1:
        candidates = [
            (number, line) for number, line in candidates
            if all(_is_supported(line, field, value) for field, value in directions.items())
        ]
    source_number, line = candidates[0] if len(candidates) == 1 else (None, "")
    following, first_following, disputed_line = {}, None, None
    if source_number is not None:
        grounded["name"] = medicine_name_prefix(line)
        grounded["source_line"] = source_number
        following, first_following, disputed_line = _following_directions(
            lines, source_number, review_lines, line_bounds,
        )
    for field in ("generic_name", "form"):
        value = grounded.get(field)
        source = grounded["name"] if field == "generic_name" and source_number else line
        if value and (medicine_name_prefix(value) != value or not _has_literal(source, value)
                      or (field == "generic_name" and not is_medicine_name(value))):
            grounded[field] = None

    if source_number in review_lines:
        grounded["ocr_disagreement"] = True
        alternate = (alternate_lines or {}).get(source_number)
        if alternate and _name_key(medicine_name_prefix(alternate)) == _name_key(grounded["name"]):
            if not medicine.get("uncertain"):
                retained, disputed = _review_directions(line, alternate, directions)
                if first_following is not None:
                    retained = {field: value for field, value in retained.items() if field == "dosage"}
                    disputed = [field for field in DIRECTION_FIELDS if field not in retained]
                if grounded.get("generic_name") and not _has_literal(alternate, grounded["generic_name"]):
                    grounded["generic_name"] = None
                if grounded.get("form") and not _has_literal(alternate, grounded["form"]):
                    grounded["form"] = None
                grounded["uncertain"] = True
                grounded["review_fields"] = disputed or ["instructions"]
                for field in DIRECTION_FIELDS:
                    if field in grounded or field in retained:
                        grounded[field] = retained.get(field)
                return grounded
        elif alternate:
            grounded["review_fields"] = ["name"]
            for field in ("generic_name", "form"):
                if field in grounded:
                    grounded[field] = None
    dose = _single_dose(line)
    leading_text = line[dose.end():] if dose else _direction_text(line)
    leading = _continuation_fields(leading_text)
    suffix = leading_text.strip(" \t-–—:;,.")
    if leading == {} or (suffix and leading is None and directions.get("instructions") != suffix):
        disputed_line = source_number
    elif any(field in (leading or {}) and leading[field] != value for field, value in following.items()):
        disputed_line = first_following
    if dose is None and DOSE.search(line):
        disputed_line = source_number
    if disputed_line is not None and not medicine.get("uncertain") and not grounded.get("ocr_disagreement"):
        return _flag_directions(grounded, line, directions.get("dosage"), disputed_line)
    supported = source_number is not None and all(
        _is_supported(line, field, value)
        or _matches_continuation(field, (leading or {}).get(field), value)
        or _matches_continuation(field, following.get(field), value)
        for field, value in directions.items()
    )
    if medicine.get("uncertain") or grounded.get("ocr_disagreement") or not supported:
        grounded["uncertain"] = True
        if first_following is not None and not supported:
            grounded["review_source_line"] = first_following
        for field in DIRECTION_FIELDS:
            if field in grounded:
                grounded[field] = None
        return grounded

    grounded_fields = {**directions, **(leading or {}), **following}
    if dose:
        grounded_fields["dosage"] = dose.group()
    directions = {
        field: grounded_fields[field] for field in ("dosage", "instructions", "frequency", "duration")
        if field in grounded_fields
    }
    if "dosage" in directions:
        directions["dosage"] = _literal_dose(line, directions["dosage"])
    grounded.update(directions)
    if directions:
        grounded["plain_english"] = "; ".join(directions.values())
    return grounded
