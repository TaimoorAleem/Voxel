"""Turn saved watsonx.governance runs into one offline page: report.html.

The page shows the first completed run and says how many runs exist, so a
later, better looking run can never quietly replace it.
"""
import html
import json
import sys
from datetime import datetime
from pathlib import Path

HERE = Path(__file__).resolve().parent

PAGE = """<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Voxel facts, scored by watsonx.governance</title>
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
</style></head><body><main>
<h1>Does a trusted source support what the AI said?</h1>
<p class="meta">Real scores from {service}, run {ran_at}. Pass mark {pass_mark} ({pass_reason}).</p>
<table><thead><tr><th>Fact shown in Voxel</th><th>Score</th><th>Result</th></tr></thead>
<tbody>{rows}</tbody></table>
<p class="meta">Score: faithfulness, from 0 to 1. It measures how well the listed source supports the fact.
It does not prove a fact true or false.</p>
<p class="meta">The lock fact was chosen because we already knew it was disputed. All six saved red panda facts were scored.</p>
<p class="meta">This page was made for the demo. It is not the watsonx.governance product screen. {runs}</p>
</main></body></html>
"""


def row(fact, pass_mark):
    esc = html.escape
    if fact["score"] is None:
        score, css, label = "n/a", "", "Not scored (error)"
    elif fact["score"] >= pass_mark:
        score, css, label = f"{fact['score']:.2f}", "above", "✓ Supported by source"
    else:
        score, css, label = f"{fact['score']:.2f}", "below", "⚑ Needs review"
    return (f'<tr><td>{esc(fact["fact"])}<div class="src">Checked against '
            f'<a href="{esc(fact["source_url"])}">{esc(fact["source_title"])}</a></div></td>'
            f'<td class="score">{score}</td><td class="result {css}">{label}</td></tr>')


def render(runs):
    complete = [r for r in runs if all(f["score"] is not None for f in r["facts"])]
    if not complete:
        sys.exit("No completed run yet. Run run_check.py first.")
    run = complete[0]
    when = datetime.fromisoformat(run["ran_at"])
    count = len(runs)
    note = "This is the only run." if count == 1 else (
        f"{count} runs are saved; this is the first complete one.")
    return PAGE.format(
        service=html.escape(run["service"]),
        ran_at=f"{when:%B} {when.day}, {when.year} at {when:%H:%M}",
        pass_mark=run["pass_mark"], pass_reason="IBM's default",
        rows="".join(row(f, run["pass_mark"]) for f in run["facts"]), runs=note)


def main():
    runs = [json.loads(p.read_text(encoding="utf-8"))
            for p in sorted((HERE / "results").glob("run-*.json"))]
    (HERE / "report.html").write_text(render(runs), encoding="utf-8")
    print("Wrote report.html")


if __name__ == "__main__":
    main()
