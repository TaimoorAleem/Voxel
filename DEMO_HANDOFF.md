# Handoff: Voxel IBM demo build (branch `demo-ibm`)

Context for continuing this work in Claude Code. Written at the end of a claude.ai session on Sat Nov 28, 2026.

## Goal

Taimoor demos Voxel live at his in person IBM Technical Engineering Seller (entry level) round 2 interview: **Mon Nov 30, 2026, 3 pm ET, 16 York Street, Toronto, 7th floor**. Format: a 5 to 10 minute live sales demo ("show, don't tell"), presenting as an employee of the company behind the product, pitching a prospective customer. IBM technology must be visible in the demo.

## Decisions already made

* IBM tech in the live path: **Langflow flow running IBM watsonx.ai (Granite)**, called by the Dart server through Langflow's `/api/v1/run/{flow}` API. If Langflow fails or is closed, the server falls back to **watsonx.ai directly**. Claude Code sets up the flow (see "Langflow setup by Claude Code" below), following the spec in `docs/LANGFLOW_SETUP.md`. (The old "Voxel" flow used Gemini and had never run successfully.)
* Demo networking: **Android wireless debugging**, phone joined to the laptop's **Windows Mobile Hotspot**, app built with `--release --dart-define=MESHY_PROXY_BASE_URL=http://192.168.137.1:8080`. Fallback: default `http://localhost:8080` with `adb reverse tcp:8080 tcp:8080`. Windows Firewall must allow `dart.exe`.
* Git commits: author must be **Taimoor Aleem <taimooraleem01@gmail.com>**, never Claude.
* Credentials stay in `server/.env.local` (gitignored). Never ask for keys in chat.
* Writing style preference for anything user facing that Taimoor reads: no dashes used as punctuation.

## What changed on `demo-ibm`

Server (`server/`):
* `lib/src/lesson_facts.dart`: `LangflowFactsProvider` (`POST /api/v1/run/{flow}?stream=false`, `x-api-key`, finds the JSON in the nested response), `WatsonxFactsProvider` (IBM Cloud IAM token, `POST /ml/v1/text/chat?version=2025-10-25`, default model `ibm/granite-4-h-small`), `FallbackFactsProvider`, `CachingFactsProvider`, robust JSON parsing.
* `lib/src/meshy_proxy_app.dart`: facts run in parallel with each Meshy job (`factsStatus`, `facts`, `factsSource`, `factsError` on the job; separate `_updateFacts` so facts never wipe Meshy fields). New `POST /api/facts`, `GET /api/models`, `GET /models/<id>.glb`; `/healthz` reports the facts provider.
* `lib/src/model_library.dart`: completed models are downloaded to `server/models/` with an `index.json` (Meshy URLs expire).
* `bin/server.dart`: env config (`LANGFLOW_URL`, `LANGFLOW_FLOW_ID`, `LANGFLOW_API_KEY`, `WATSONX_API_KEY`, `WATSONX_PROJECT_ID`, `WATSONX_URL`, `WATSONX_MODEL_ID`, `WATSONX_WARM_TOPICS`, `VOXEL_MODELS_DIR`); Langflow first, watsonx direct second; logs at startup whether Langflow is reachable.
* `run_demo.ps1` + `.env.local.example` for Windows.
* Tests: `test/lesson_facts_test.dart`.

App (`mobile/`):
* `lib/src/voxel_ui.dart`: shared theme, `VoxelStatusPill`, `WatsonxBadge`, `FactsPanel`.
* `lib/src/ar_meshy_page.dart`: rewritten. Landscape safe layout, suggestion chips, saved model gallery, watsonx facts panel, control bar after placement, drag and rotate, `GenerationSession` so a job survives leaving the screen, new model replaces the placed one only when ready.
* `lib/src/meshy_proxy_client.dart`: facts fields, `getFacts`, `listSavedModels`, timeouts.
* `lib/src/ar_rocket_page.dart`: manual LAUNCH / RELAUNCH, persistent controls, countdown fallback timer, `_platformScale` (iOS only 100x compensation; flames and clouds were 100x too big on Android), "Ask watsonx for more" in `PartDetailSheet`.
* `lib/rocket_parts.dart`: rewritten with accurate Saturn V parts, including the IBM built Instrument Unit (highlighted).
* `lib/src/ar_diagram_page.dart`: Instrument Unit card and pointer, controls after placement, pose polling at ~15 Hz with an in flight guard.
* Assets: countdown audio converted AIFF to WAV (Android cannot play AIFF); new `flashcards/instrument_unit.*`; corrected `third_stage.png`.
* Android network config allows cleartext; iOS ATS and local network keys added.

## Langflow setup by Claude Code

Do this after the server and app build and their tests pass. Langflow Desktop runs on Taimoor's laptop; its API is at `http://127.0.0.1:7860` and its interactive API docs are at `http://127.0.0.1:7860/docs` (use them to confirm endpoint paths for this Langflow version instead of guessing).

1. Check Langflow is running (`GET /health`). If not, ask Taimoor to open Langflow Desktop.
2. Authenticate to the local API (Langflow Desktop has auto login on; otherwise ask Taimoor to create a Langflow API key in Settings).
3. Do not modify or delete the existing "Voxel " flow. Export it to `docs/langflow/voxel-original.json` as a backup (scrub any API key values first).
4. Create a new flow named **Voxel Facts** matching `docs/LANGFLOW_SETUP.md`: Chat Input → Prompt Template (the exact prompt in that doc, variable `topic`) → Language Model → Chat Output. Easiest path: copy the needed nodes from the existing flow's JSON and rewire them. Set the flow's endpoint name to `voxel-facts`.
5. **Stop and ask Taimoor** to open Voxel Facts in Langflow and, in the Language Model node, choose the IBM watsonx.ai provider and a Granite model (same as `WATSONX_MODEL_ID`) and paste his watsonx API key and Project ID himself. Never ask for keys in chat and never print them.
6. Create a Langflow API key for the Voxel server and write it into `server/.env.local` as `LANGFLOW_API_KEY` without printing it. Set `LANGFLOW_FLOW_ID=voxel-facts` there too.
7. Test the flow through the API with the topic `red panda` and confirm six facts in valid JSON. Then have Taimoor restart the server and check `/healthz` shows `"facts": "langflow>watsonx"`.
8. Export the finished flow to `docs/langflow/voxel-facts.json` (keys scrubbed) and commit it.

## Not verified yet (most important)

**Nothing was compiled or run.** The previous session had no Flutter or Dart SDK. First steps:

1. `cd server && dart pub get && dart analyze && dart test`
2. `cd mobile && flutter pub get && flutter analyze && flutter test`
3. Fix whatever fails. Likely suspects: record syntax in `_status` (ar_meshy_page), switch expressions, `clamp(...).toDouble()` typing, `find.byWidgetPredicate` in `test/widget_test.dart`.
4. On device: Instrument Unit pointer height in Diagram (`cardOffset` / `pointerTarget` y values are estimates), flame and cloud scale on Android, drag and rotate behaviour with `handlePans` / `handleRotation`.

## Still open

* Confirm demo phone is Android (laptop is Windows, so iOS builds are not possible locally) and ARCore capable.
* Taimoor needs a watsonx.ai API key and project ID. Claude Code sets up the Langflow flow (section above); Taimoor enters the watsonx credentials in Langflow and `server/.env.local` himself. Check `/healthz` shows `"facts": "langflow>watsonx"` and that the Granite model ID is available in the project's region.
* The first commit on this branch (the big demo build) was authored as "Claude"; Taimoor may want it re-authored (needs a force push, only if he asks).
* Pre-generate 3 or 4 models before Monday so the saved gallery is populated.
* Optional: README team names (currently "the Voxel team"), remove committed `mobile/android/build/reports/`, `applicationId` is still `com.example.genai`.

## Demo outline agreed in chat

Persona: Voxel employee pitching a school board's Head of STEM. Start a live generation first and let it run. Diagram mode, land the IBM built Instrument Unit. Explorer, press Launch. Back to the generator, place the finished model with its facts, then switch to the Langflow canvas on the laptop to show the pipeline (Langflow + watsonx.ai Granite). Close on value (any lesson object in minutes, no 3D artist). Mirror the phone to the laptop (scrcpy works over wireless adb) and record a backup video.
