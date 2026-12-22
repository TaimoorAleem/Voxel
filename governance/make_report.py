"""Turn saved watsonx.governance runs into one offline page: report.html.

The page shows the first completed run and says how many runs exist, so a
later, better looking run can never quietly replace it.

  python make_report.py            real scores -> report.html
  python make_report.py --sample   placeholder scores -> sample-report.html

Placeholder scores are made up. They are labelled on the page and are never
written to results/ or report.html.
"""
import argparse
import html
import json
import sys
from datetime import datetime
from pathlib import Path

HERE = Path(__file__).resolve().parent

# Made-up scores for the layout. Round numbers on purpose, so they look like
# placeholders. They are not a prediction of what governance will return.
SAMPLE_SCORES = {"lock": 0.1, "red-panda": 0.9}

PAGE = """<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Voxel fact check</title>
<style>
body{{margin:0;background:#fff;color:#161616;font:18px/1.45 "IBM Plex Sans","Segoe UI",Arial,sans-serif}}
main{{max-width:1080px;margin:0 auto;padding:36px 28px}}
h1{{font-size:34px;font-weight:600;margin:0 0 6px}}
p{{margin:0 0 8px}} .meta{{color:#525252;font-size:16px}}
table{{width:100%;border-collapse:collapse;margin:24px 0}}
th{{text-align:left;font-size:15px;color:#525252;border-bottom:2px solid #161616;padding:8px 12px}}
td{{border-bottom:1px solid #c6c6c6;padding:12px;vertical-align:top}}
td.score{{font-size:26px;font-weight:600;font-variant-numeric:tabular-nums;white-space:nowrap}}
td.result{{font-weight:600;white-space:nowrap}}
.below{{color:#a2191f}} .above{{color:#0e6027}}
.src{{color:#525252;font-size:15px;margin-top:4px}} a{{color:#0f62fe}}
.sample{{position:sticky;top:0;background:#f1c21b;color:#161616;font-weight:600;text-align:center;padding:12px 20px}}
.tag{{font-size:13px;font-weight:600;color:#525252}}
button{{font:inherit;font-weight:600;color:#fff;background:#0f62fe;border:0;padding:12px 24px;margin:12px 12px 0 0;cursor:pointer}}
button.quiet{{color:#0f62fe;background:#e0e0e0}}
form{{display:inline}}
</style></head><body>{banner}<main>
<h1>Does a trusted source support what the AI said?</h1>
<p class="meta">{intro} Pass mark {pass_mark} ({pass_reason}).</p>
{controls}
<table><thead><tr><th>Fact shown in Voxel</th><th>Score</th><th>Result</th></tr></thead>
<tbody>{rows}</tbody></table>
<p class="meta">Score: faithfulness, from 0 to 1. It measures how well the listed source supports the fact.
It does not prove a fact true or false.</p>
<p class="meta">The lock fact was chosen because we already knew it was disputed. All six saved red panda facts are included.</p>
<p class="meta">This page was made for the demo. It is not the watsonx.governance product screen. {runs}</p>
</main></body></html>
"""


def row(fact, pass_mark, sample, pending):
    esc = html.escape
    if pending:
        score, css, label = "–", "", "Not scored yet"
    elif fact["score"] is None:
        score, css, label = "n/a", "", "Not scored (error)"
    elif fact["score"] >= pass_mark:
        score, css, label = f"{fact['score']:.2f}", "above", "✓ Supported by source"
    else:
        score, css, label = f"{fact['score']:.2f}", "below", "⚑ Needs review"
    if sample and not pending:
        score += '<div class="tag">SAMPLE</div>'
    return (f'<tr><td>{esc(fact["fact"])}<div class="src">{"To be checked" if sample or pending else "Checked"} against '
            f'<a href="{esc(fact["source_url"])}">{esc(fact["source_title"])}</a></div></td>'
            f'<td class="score">{score}</td><td class="result {css}">{label}</td></tr>')


SAMPLE_BANNER = ("MOCKUP WITH SAMPLE NUMBERS. watsonx.governance has not scored "
                 "these facts yet.")


def page(run, intro, note, banner="", controls="", pending=False):
    """The report page. A banner means the scores are not real."""
    sample = bool(banner)
    banner = f'<div class="sample">{html.escape(banner)}</div>' if banner else ""
    return PAGE.format(
        banner=banner, controls=controls, intro=html.escape(intro), pass_mark=run["pass_mark"],
        pass_reason="IBM's default", runs=note,
        rows="".join(row(f, run["pass_mark"], sample, pending) for f in run["facts"]))


def load_runs():
    """Real saved runs, oldest first."""
    runs = [json.loads(p.read_text(encoding="utf-8"))
            for p in sorted((HERE / "results").glob("run-*.json"))]
    return [run for run in runs if run["dummy"] is False]


def first_complete(runs):
    return next((r for r in runs if all(f["score"] is not None for f in r["facts"])), None)


def render(runs, controls=""):
    run = first_complete(runs)
    if run is None:
        sys.exit("No completed run yet. Run run_check.py first.")
    when = datetime.fromisoformat(run["ran_at"])
    count = len(runs)
    note = "This is the only run." if count == 1 else (
        f"{count} runs are saved; this is the first complete one.")
    return page(run, f"Real scores from {run['service']}, run {when:%B} {when.day}, "
                     f"{when.year} at {when:%H:%M}.", note, controls=controls)


def render_sample():
    setup = json.loads((HERE / "check_setup.json").read_text(encoding="utf-8"))
    saved = json.loads((HERE.parent / "server" / "models" / "index.json")
                       .read_text(encoding="utf-8"))
    models = {model["id"]: model for model in saved}
    facts = [{"fact": models[check["model_id"]]["facts"][number - 1],
              "score": SAMPLE_SCORES[check["id"]],
              "source_title": check["source"]["title"],
              "source_url": check["source"]["url"]}
             for check in setup["checks"] for number in check["fact_numbers"]]
    return page({"pass_mark": setup["pass_mark"], "facts": facts},
                "Made-up numbers that show how this page will work.",
                "No real run is shown here.", banner=SAMPLE_BANNER)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--sample", action="store_true")
    if parser.parse_args().sample:
        name, text = "sample-report.html", render_sample()
    else:
        name, text = "report.html", render(load_runs())
    (HERE / name).write_text(text, encoding="utf-8")
    print("Wrote", name)


if __name__ == "__main__":
    main()
