"""Score facts Voxel already saved, using IBM watsonx.governance.

  python run_check.py --dry-run   show exactly what would be sent, call nothing
  python run_check.py             score once and save the result

Reads the saved facts and server/.env.local but never changes them.
Every run is saved as a new file in results/, so no run can be hidden.
"""
import argparse
import datetime
import html
import json
import os
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
SERVER = HERE.parent / "server"
LOCAL_SERVICE = "Local dummy server"
REAL_SERVICE = "IBM watsonx.governance"


def squash(text):
    return re.sub(r"\s+", " ", text).strip()


def curriculum_unit(name, unit):
    """The title and paragraphs of one unit of the curriculum, the answer key."""
    page = (HERE / name).read_text(encoding="utf-8")
    section = re.search(rf'(?s)<section id="{re.escape(unit)}">(.*?)</section>', page)
    if section is None:
        sys.exit(f"{name} has no unit called {unit}.")

    def words(markup):
        return squash(html.unescape(re.sub(r"<[^>]+>", "", markup)))

    title = words(re.search(r"(?s)<h2>(.*?)</h2>", section[1])[1])
    return title, [words(p) for p in re.findall(r"(?s)<p>(.*?)</p>", section[1])]


def saved_facts(check):
    """The topic, the facts and who wrote them, for one entry in check_setup.json."""
    if "facts_file" in check:
        saved = json.loads((HERE.parent / check["facts_file"]).read_text(encoding="utf-8"))
        if "facts_topic" in check:
            saved = next(s for s in saved if s["topic"] == check["facts_topic"])
        return saved["topic"], saved["facts"], saved["source"]
    models = json.loads((SERVER / "models" / "index.json").read_text(encoding="utf-8"))
    model = next(model for model in models if model["id"] == check["model_id"])
    return model["prompt"], model["facts"], model["factsSource"]


def checked_review(check, number, context):
    """Why a fact needs review and what the curriculum says.

    "curriculum_says" must be in the scored paragraphs word for word.
    """
    review = check.get("reviews", {}).get(str(number))
    if review and not any(review["curriculum_says"] in paragraph for paragraph in context):
        sys.exit(f"The review of {check['id']}-{number} quotes words that are not in the curriculum.")
    return review


def build_rows(setup):
    """Every saved fact of every check, with the unit it is checked against."""
    curriculum = setup["curriculum"]
    rows = []
    for check in setup["checks"]:
        topic, facts, written_by = saved_facts(check)
        title, context = curriculum_unit(curriculum["file"], check["unit"])
        for number, fact in enumerate(facts, 1):
            rows.append({
                "record_id": f"{check['id']}-{number}",
                "input_text": f"Write facts about: {topic}",
                "generated_text": fact,
                "context": context,
                "topic": topic,
                "written_by": written_by,
                "source_title": f"{curriculum['name']}, {title}",
                "source_url": f"{curriculum['file']}#{check['unit']}",
                "why": check["why"],
                "review": checked_review(check, number, context),
            })
    return rows


def read_env():
    env = {}
    for line in (SERVER / ".env.local").read_text(encoding="utf-8-sig").splitlines():
        if "=" in line and not line.lstrip().startswith("#"):
            key, value = line.split("=", 1)
            env[key.strip()] = value.strip().strip("\"'")
    return env


def find_instance(api_key):
    """The watsonx.governance instance this key can see."""
    import requests
    token = requests.post("https://iam.cloud.ibm.com/identity/token", timeout=30, data={
        "grant_type": "urn:ibm:params:oauth:grant-type:apikey", "apikey": api_key})
    if token.status_code != 200:
        sys.exit(f"IBM Cloud did not accept the key (HTTP {token.status_code}).")
    listing = requests.get("https://resource-controller.cloud.ibm.com/v2/resource_instances",
                           params={"limit": 100}, timeout=30,
                           headers={"Authorization": "Bearer " + token.json()["access_token"]})
    listing.raise_for_status()
    found = [r for r in listing.json()["resources"] if ":aiopenscale:" in r["crn"]]
    if not found:
        sys.exit("This key cannot see a watsonx.governance instance.")
    # An account can also hold an instance that is still being set up.
    found.sort(key=lambda r: r["state"] != "active")
    if found[0]["state"] != "active":
        sys.exit(f"watsonx.governance is not ready yet (state: {found[0]['state']}).")
    return found[0]["guid"], found[0]["region_id"]


def make_record(setup, rows, scores, service, package, dummy, errors=None):
    """One scoring result. Dummy and real results share this exact shape."""
    return {
        "dummy": dummy,
        "ran_at": datetime.datetime.now().astimezone().isoformat(timespec="seconds"),
        "service": service, "package": package,
        "metric": setup["metric"], "method": setup["method"],
        "pass_mark": setup["pass_mark"],
        "facts": [{
            **{k: row[k] for k in ("record_id", "topic", "written_by", "source_title",
                                   "source_url", "why")},
            "fact": row["generated_text"],
            "score": scores.get(row["record_id"]),
            "errors": (errors or {}).get(row["record_id"]),
        } for row in rows],
    }


def add_reviews(record, rows):
    """Adds the written review to each fact that scored below the pass mark."""
    reviews = {row["record_id"]: row["review"] for row in rows}
    for fact in record["facts"]:
        if fact["score"] is not None and fact["score"] < record["pass_mark"]:
            fact["review"] = reviews.get(fact["record_id"])
    return record


def score_with_governance(setup, rows):
    """Score once with IBM watsonx.governance and save the result."""
    api_key = read_env()["WATSONX_API_KEY"]
    guid, region = find_instance(api_key)
    print(f"watsonx.governance is active in {region}. Scoring {len(rows)} facts...")

    os.environ.setdefault("LITELLM_LOCAL_MODEL_COST_MAP", "True")
    import pandas as pd
    from importlib.metadata import version
    from ibm_watsonx_gov.clients.api_client import APIClient
    from ibm_watsonx_gov.config import GenAIConfiguration
    from ibm_watsonx_gov.entities.credentials import Credentials
    from ibm_watsonx_gov.entities.metric_threshold import MetricThreshold
    from ibm_watsonx_gov.evaluators import MetricsEvaluator
    from ibm_watsonx_gov.metrics import FaithfulnessMetric

    client = APIClient(credentials=Credentials(
        api_key=api_key, region=region, service_instance_id=guid))
    evaluator = MetricsEvaluator(api_client=client, configuration=GenAIConfiguration(
        record_id_field="record_id", input_fields=["input_text"],
        context_fields=["context"], output_fields=["generated_text"]))
    metric = FaithfulnessMetric(method=setup["method"], thresholds=[
        MetricThreshold(type="lower_limit", value=setup["pass_mark"])])
    columns = ["record_id", "input_text", "context", "generated_text"]
    result = evaluator.evaluate(
        data=pd.DataFrame([{c: row[c] for c in columns} for row in rows]), metrics=[metric])
    by_id = {r["record_id"]: r for r in result.to_dict()}

    record = make_record(
        setup, rows, {k: r.get("value") for k, r in by_id.items()},
        f"{REAL_SERVICE} ({region})",
        "ibm-watsonx-gov " + version("ibm-watsonx-gov"), dummy=False,
        errors={k: r.get("errors") for k, r in by_id.items()})
    ran_at = datetime.datetime.fromisoformat(record["ran_at"])
    out = HERE / "results" / f"run-{ran_at:%Y%m%d-%H%M%S}.json"
    out.parent.mkdir(exist_ok=True)
    out.write_text(json.dumps(record, indent=2, ensure_ascii=False), encoding="utf-8")
    print("Saved", out.name)
    return record


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()
    sys.stdout.reconfigure(encoding="utf-8")

    setup = json.loads((HERE / "check_setup.json").read_text(encoding="utf-8"))
    rows = build_rows(setup)
    if args.dry_run:
        print(json.dumps(rows, indent=2, ensure_ascii=False))
        return
    for fact in score_with_governance(setup, rows)["facts"]:
        print(fact["score"], "|", fact["fact"], "|", fact["errors"] or "")


if __name__ == "__main__":
    main()
