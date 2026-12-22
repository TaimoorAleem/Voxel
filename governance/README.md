# watsonx.governance check

Scores facts Voxel already saved against trusted sources, using the real IBM
watsonx.governance faithfulness metric. It only reads `server/models/index.json`,
`mobile/assets/saturn_v_facts.json` and `server/.env.local`.

- `check_setup.json`: facts, sources, method and pass mark, committed before the first run
- `run_check.py`: scores once and saves a new file in `results/` (`--dry-run` calls nothing)
- `make_report.py`: builds `report.html` from real runs, which opens offline
- `make_report.py --sample`: builds `sample-report.html`, a labelled mockup with made-up scores
- `score_server.py dummy`: page at http://localhost:8090 with a button, using made-up scores from a local server
- `score_server.py governance`: the same page and JSON, scored by the real service (first complete run is saved and reused)

The lock fact is a known disputed claim, chosen on purpose. A low score means
the source does not support the fact. It does not prove the fact false.

Governance returns a score without a reason. `reviews` in `check_setup.json`
says why a fact needs review and what its source says instead. Each one needs a
quote that is in the source word for word, but that does not prove the rest of
it, so a person should read them against the source before they are shown.
Granite is not used for this: when we tried it, it changed what the source said.

Setup: `python -m venv .venv`, then
`.venv\Scripts\python -m pip install "ibm-watsonx-gov[metrics]==1.5.2"`.
Save the sources named in `check_setup.json` in `sources/` (not committed).
Needs `pdftotext`, which comes with Git for Windows.
