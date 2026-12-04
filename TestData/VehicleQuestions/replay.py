"""Build the real record lookups and run Apple Foundation Models on the host Mac."""
import argparse
import collections
import contextlib
import json
import os
import platform
from pathlib import Path
import re
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
VEHICLES = ROOT / "commutr_v2/Features/Vehicles"
CORPUS = HERE / "benchmark.json"


def corpus_for(split):
    if split in ("audit", "rolling"):
        return json.loads((HERE / f"{split}.json").read_text())
    data = json.loads(CORPUS.read_text())
    if split in ("validation", "garage"):
        data["cases"] = json.loads((HERE / f"{split}.json").read_text())["cases"]
    return data


@contextlib.contextmanager
def input_for(split):
    # Supply only inputs from the requested split. The expectations stay with the scorer.
    data = corpus_for(split)
    data["cases"] = [{k: v for k, v in case.items() if k not in ("expect", "coverage")}
                     for case in data["cases"] if case["split"] == split]
    with tempfile.NamedTemporaryFile(mode="w", suffix=".json") as fixture:
        json.dump(data, fixture)
        fixture.flush()
        yield fixture.name


def build(executable, baseline=False):
    # These three shared types live in files with unrelated iOS views / backup code.
    # Compile their original declarations into the host executable alongside the app models.
    with tempfile.TemporaryDirectory() as folder:
        def app_source(path):
            if baseline:
                spec = "bc54866:" + str(path.relative_to(ROOT))
                return subprocess.check_output(["git", "-C", ROOT, "show", spec], text=True)
            return path.read_text()

        shared = Path(folder) / "SharedRecords.swift"
        sections = ["import Foundation"]
        for filename, start, end in [
            ("OwnershipCostView.swift", "struct OwnershipCosts", "struct OwnershipCostView:"),
            ("MarkerIconPicker.swift", "struct MarkerIcon:", "struct MarkerIconPicker:"),
            ("VehicleBackup.swift", "struct BackupProblem:", "struct VehicleBackup:"),
        ]:
            code = app_source(VEHICLES / filename)
            sections.append(code[code.index(start):code.index(end)])
        shared.write_text("\n".join(sections))
        sources = [shared, HERE / "Runner.swift"]
        records = [ROOT / "commutr_v2/Shared/MathUtils.swift", ROOT / "commutr_v2/Features/FillUps/FillUp.swift"]
        records += [VEHICLES / f for f in ("Vehicle.swift", "ServiceVisit.swift", "VehicleQuestions.swift")]
        for path in records:
            if baseline:
                code = app_source(path)
                if path.name == "VehicleQuestions.swift":
                    # Older builds read the wall clock directly. Only inject the fixture's date.
                    code = code.replace("vehicleName: String, hasPrevious: Bool) async",
                                        "vehicleName: String, hasPrevious: Bool, today: Date = .now) async")
                    code = code.replace("        let today = Date.now\n", "")
                path = Path(folder) / path.name
                path.write_text(code)
            sources.append(path)
        subprocess.run(["xcrun", "swiftc", "-parse-as-library", "-target",
                        platform.machine() + "-apple-macos26.0", *(["-D", "BASELINE"] if baseline else []), *sources, "-o", executable], check=True)


def normalize(text):
    return " ".join(re.sub(r"(?<=\d),(?=\d{3}\b)", "", text.casefold()).split())


def contains(text, fragment):
    needle = normalize(fragment)
    if re.fullmatch(r"\d+(?:\.\d+)?", needle):
        # Match a whole numeric value. Accept optional trailing decimal zeros.
        return bool(re.search(r"(?<![\d.])" + re.escape(needle) +
                              (r"0*" if "." in needle else r"(?:\.0+)?") + r"(?![\d]|\.\d)", text))
    return needle in text


def grade(row, expected):
    if "error" in row:
        return ["model error"]
    text = normalize(row["text"])
    lookup = row.get("lookup")
    if text.startswith("no ") and row["source"] == "none":
        outcome = "noData"
    elif lookup == "unsupported":
        outcome = "unsupported"
    elif lookup in ("unresolvedDates", "clarify") or (lookup is None and row.get("vehicles") == []):
        outcome = "clarify"
    else:
        outcome = "answer"
    reasons = []
    if expected["outcome"] != outcome:
        reasons.append(outcome + " vs " + expected["outcome"])
    for key in ("source", "category", "startDay", "endDay", "vehicles"):
        if key in expected and expected[key] != row.get(key):
            reasons.append(key)
    reasons.extend("missing " + f for f in expected.get("containsAll", []) if not contains(text, f))
    if "containsAny" in expected and not any(contains(text, f) for f in expected["containsAny"]):
        reasons.append("missing alternatives")
    reasons.extend("included " + f for f in expected.get("excludes", []) if contains(text, f))
    return reasons


def score(path, split):
    cases = {c["id"]: c for c in corpus_for(split)["cases"] if c["split"] == split}
    results = [json.loads(line) for line in path.read_text().splitlines()]
    if not cases or collections.Counter(cases.keys()) != collections.Counter(r["id"] for r in results):
        raise ValueError("Incomplete or duplicate run")
    passed = collections.Counter()
    for row in results:
        case = cases[row["id"]]
        reasons = grade(row, case["expect"])
        if not reasons:
            passed[case["coverage"]] += 1
        elif split == "development":
            print(row["id"], reasons, row.get("lookup"), row.get("topic"), row.get("text", row.get("error")))
    totals = collections.Counter(c["coverage"] for c in cases.values())
    print(split, f"{sum(passed.values())}/{len(results)}", {k: f"{passed[k]}/{n}" for k, n in totals.items()})


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)
    compile_command = commands.add_parser("build", help="compile the host replay executable")
    compile_command.add_argument("executable", type=Path)
    compile_command.add_argument("--baseline", action="store_true", help="compile the frozen build-27 baseline")
    run = commands.add_parser("run", help="ask the model, save the answers and score them")
    run.add_argument("executable", type=Path)
    grade_saved = commands.add_parser("score", help="score a saved run without loading the model")
    for command in (run, grade_saved):
        command.add_argument("split", choices=["development", "holdout", "validation", "audit", "rolling", "garage"])
        command.add_argument("results", type=Path)
    args = parser.parse_args()
    if args.action == "build":
        build(args.executable.resolve(), args.baseline)
    else:
        if args.action == "run":
            with args.results.open("w") as out, input_for(args.split) as fixture:
                subprocess.run([args.executable.resolve(), fixture, args.split], stdout=out, check=True,
                               env={**os.environ, "TZ": "America/Chicago", "AppleLocale": "en_US"})
        score(args.results, args.split)
