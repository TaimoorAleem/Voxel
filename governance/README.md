# watsonx.governance check

Scores facts Voxel already saved against a written curriculum, using the real IBM
watsonx.governance faithfulness metric. It only reads `server/models/index.json`,
`server/saved_facts.json`, `mobile/assets/saturn_v_facts.json` and `server/.env.local`.

`server/saved_facts.json` holds Gemini's first answer for each planet and Pluto, unedited. The
Voxel server gives these when someone asks for a planet, so the app can check them:
a check finds facts by their exact words.

- `curriculum.html`: the source of truth, a short sample written for the demo. To use
  another one, keep one `<section id="...">` per unit with an `<h2>` and plain `<p>` paragraphs
- `check_setup.json`: facts, curriculum units, method and pass mark, committed before the first run
- `run_check.py`: scores once and saves a new file in `results/` (`--dry-run` calls nothing)
- `make_report.py`: builds `report.html` from real runs, which opens offline
- `make_report.py --sample`: builds `sample-report.html`, a labelled mockup with made-up scores
- `score_server.py dummy`: page at http://localhost:8090 with a button, using made-up scores from a local server
- `score_server.py governance`: the same page and JSON, scored by the real service (first complete run is saved and reused)

The last lock fact is a known disputed claim, chosen on purpose. A low score means
the curriculum does not support the fact. It does not prove the fact false.

Governance returns a score without a reason. `reviews` in `check_setup.json` says
why a fact needs review and what the curriculum says instead. The second part must
be in the curriculum word for word. A person should read both before they are shown.
Granite is not used for this: when we tried it, it changed what the source said.

The first run was on 2026-12-22, with every fact scored once. It scored 8 of 72 facts
below the pass mark. Of the 12 mistakes written in `reviews` before the run, it caught 4
and passed 8, so a pass does not prove a fact is right. The reviews of `saturn-v` 4 and
6, `mercury` 2 and `saturn` 2 were written after the run.

Setup: `python -m venv .venv`, then
`.venv\Scripts\python -m pip install "ibm-watsonx-gov[metrics]==1.5.2"`.
