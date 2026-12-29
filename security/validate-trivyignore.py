import re
import sys
from datetime import date
from pathlib import Path


def validate(text):
    lines = text.splitlines()
    seen = set()

    for index, raw in enumerate(lines):
        entry = raw.strip()

        if not entry or entry.startswith("#"):
            continue

        if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_.:+-]*", entry):
            raise ValueError(f"Line {index + 1}: invalid vulnerability ID")

        if entry in seen:
            raise ValueError(f"Line {index + 1}: duplicate exception")

        previous = lines[index - 1].strip() if index else ""

        match = re.fullmatch(
            r"# date: ([0-9]{4}-[0-9]{2}-[0-9]{2}) [|] reason: (.+)",
            previous,
        )

        if not match or not match.group(2).strip():
            raise ValueError(
                f"Line {index + 1}: exception requires date and reason"
            )

        approved_date = date.fromisoformat(match.group(1))

        if approved_date > date.today():
            raise ValueError(f"Line {index + 1}: future exception date")

        seen.add(entry)

    return len(seen)


if __name__ == "__main__":
    try:
        count = validate(Path(sys.argv[1]).read_text())
        print(f"Exception policy validation passed: {count} entries")
    except Exception as exc:
        sys.exit(f"Exception policy validation failed: {exc}")
