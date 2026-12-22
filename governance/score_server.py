"""A local page that scores Voxel's saved facts when you press a button.

  python score_server.py dummy        made-up scores, for practice
  python score_server.py governance   real scores from IBM watsonx.governance

Then open http://localhost:8090

Both modes return the same JSON from POST /api/score. Dummy replies carry
"dummy": true, and the page labels anything not marked "dummy": false.
A fact below the pass mark also carries its "review": why, and what the
curriculum says instead. These are kept in check_setup.json. They are not scores.
GET /api/plan opens the facts and the curriculum and says what a check will do, so
the app can show each step.
In governance mode the first complete run is saved and reused, so pressing the
button again shows the same result and works without internet.
"""
import json
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import make_report
import run_check

PORT = 8090
DUMMY_BANNER = ("DUMMY SCORES from a local test server. watsonx.governance has not "
                "scored these facts.")
SCORE = '<form method="post" action="/score"><button>Score these facts</button></form>'
RESET = '<form method="post" action="/reset"><button class="quiet">Start over</button></form>'


def dummy_scores(setup, rows):
    return run_check.make_record(setup, rows, make_report.sample_scores(rows),
                                 run_check.LOCAL_SERVICE, "none", dummy=True)


def governance_scores(setup, rows):
    saved = make_report.first_complete(make_report.load_runs())
    if saved:
        return saved
    record = run_check.score_with_governance(setup, rows)
    failed = [f["errors"] for f in record["facts"] if f["score"] is None]
    if failed:
        raise RuntimeError(f"{len(failed)} facts were not scored: {failed[0]}")
    return record


MODES = {"dummy": dummy_scores, "governance": governance_scores}


class Scorer:
    def __init__(self, mode):
        self.mode = mode
        self.setup = json.loads((run_check.HERE / "check_setup.json").read_text(encoding="utf-8"))
        self.rows = run_check.build_rows(self.setup)
        self.lock = threading.Lock()
        self.record = None
        self.error = ""

    def plan(self):
        """What a check will do. Opens the saved facts and the curriculum again."""
        dummy = self.mode == "dummy"
        saved = None if dummy else make_report.first_complete(make_report.load_runs())
        return {
            "dummy": dummy,
            "service": run_check.LOCAL_SERVICE if dummy else run_check.REAL_SERVICE,
            "pass_mark": self.setup["pass_mark"],
            "saved_run_at": saved["ran_at"] if saved else None,
            "facts": [{"fact": row["generated_text"], "source_title": row["source_title"]}
                      for row in run_check.build_rows(self.setup)],
        }

    def score(self):
        with self.lock:
            self.record, self.error = None, ""
            try:
                self.record = run_check.add_reviews(
                    MODES[self.mode](self.setup, self.rows), self.rows)
                if self.mode == "governance":
                    # The app's label has no room for the region. The report shows it.
                    self.record["service"] = run_check.REAL_SERVICE
            except (Exception, SystemExit) as error:
                self.error = str(error) or type(error).__name__
            return self.record

    def page(self):
        if self.record and self.record.get("dummy") is False:
            return make_report.render(make_report.load_runs(), controls=RESET)
        if self.record:
            return make_report.page(
                self.record, "Made-up numbers that show how this page will work.",
                "No real run is shown here.", banner=DUMMY_BANNER, controls=RESET)
        blank = run_check.make_record(self.setup, self.rows, {}, "", "", dummy=True)
        intro = f"Scoring did not work: {self.error}" if self.error else "Not scored yet."
        return make_report.page(
            blank, intro, "", controls=SCORE, pending=True,
            banner=DUMMY_BANNER.replace("SCORES", "MODE") if self.mode == "dummy" else "")


def handler(scorer):
    class Handler(BaseHTTPRequestHandler):
        def reply(self, status, body, kind):
            data = body.encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", f"{kind}; charset=utf-8")
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(data)

        def do_GET(self):
            if self.path == "/":
                self.reply(200, scorer.page(), "text/html")
            elif self.path == "/" + scorer.setup["curriculum"]["file"]:
                page = run_check.HERE / scorer.setup["curriculum"]["file"]
                self.reply(200, page.read_text(encoding="utf-8"), "text/html")
            elif self.path == "/api/plan":
                try:
                    status, body = 200, scorer.plan()
                except (Exception, SystemExit) as error:
                    status, body = 502, {"error": str(error) or type(error).__name__}
                self.reply(status, json.dumps(body, ensure_ascii=False), "application/json")
            else:
                self.reply(404, "Not found", "text/plain")

        def do_POST(self):
            if self.path == "/api/score":
                record = scorer.score()
                self.reply(200 if record else 502, json.dumps(
                    record or {"error": scorer.error}, ensure_ascii=False), "application/json")
                return
            if self.path == "/score":
                scorer.score()
            elif self.path == "/reset":
                scorer.record, scorer.error = None, ""
            else:
                self.reply(404, "Not found", "text/plain")
                return
            self.send_response(303)
            self.send_header("Location", "/")
            self.send_header("Content-Length", "0")
            self.end_headers()

    return Handler


class Server(ThreadingHTTPServer):
    # With reuse on, Windows lets two servers share a port, so the app could
    # get dummy scores while a governance server is also running.
    allow_reuse_address = False


def main():
    if len(sys.argv) != 2 or sys.argv[1] not in MODES:
        sys.exit("Use: python score_server.py dummy   or   python score_server.py governance")
    scorer = Scorer(sys.argv[1])
    try:
        server = Server(("127.0.0.1", PORT), handler(scorer))
    except OSError:
        sys.exit(f"Port {PORT} is in use. Is a scoring server already running?")
    print(f"{sys.argv[1].upper()} mode. Open http://localhost:{PORT}  (Ctrl+C to stop)", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
