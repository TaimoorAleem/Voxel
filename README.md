# Voxel

Learn anything in augmented reality. Voxel is a Flutter AR app with three modes:

* **3D Model Generator**: describe any object, Meshy turns it into a 3D model, and you place it on a real table. Google Gemini writes six lesson facts about it, shown next to the model. Without a Gemini key, or if Gemini is down, a Langflow flow running IBM watsonx.ai (Granite) writes them.
* **Saturn V Launch**: place the Saturn V, explore its parts, and launch it with a countdown, engine sound and exhaust.
* **Saturn V Diagram**: a labelled AR diagram of every stage, including the Instrument Unit that IBM built.

The repo has two parts:

* `mobile/`: the Flutter app (Android with ARCore, or iOS with ARKit)
* `server/`: a small Dart server that keeps API keys off the phone, runs the Meshy preview and refine workflow, gets lesson facts from Gemini (falling back to the Langflow flow, then to watsonx.ai directly), and saves finished models so they can be shown again instantly
* `docs/LANGFLOW_SETUP.md`: how to build the Langflow flow and connect it

## Run the server (Windows)

```powershell
cd server
copy .env.local.example .env.local   # then fill in your keys
powershell -ExecutionPolicy Bypass -File .\run_demo.ps1
```

On macOS or Linux, export the same variables from `.env.local.example` and run `dart run bin/server.dart`.

Check it at `http://localhost:8080/healthz`. `"facts": "gemini>langflow>watsonx"` is the order they are tried in. Gemini is only listed when `GEMINI_API_KEY` is set. Keep Langflow Desktop open while the server runs.

Endpoints:

* `POST /api/meshy/generate` and `GET /api/meshy/generate/:jobId` (job includes `facts`)
* `POST /api/facts` with `{"topic": "..."}` returns six facts and which model wrote them
* `POST /api/fact-check` scores saved facts against a written curriculum, for the app's CHECK FACTS button. `run_demo.ps1` uses real watsonx.governance scores, saved from the first complete run; add `-Scores dummy` for made-up scores labelled as dummy. See `governance/README.md`
* `GET /api/models` lists saved models, served from `GET /models/<id>.glb`. A model with `"hidden": true` in `server/models/index.json` is left out of the app's library list; typing its name loads the saved copy after a 10 second loading step, without calling the 3D generator

## Run the app on an Android phone (wireless)

The demo setup uses Android wireless debugging and the laptop's own hotspot, so venue Wi‑Fi cannot block the phone from reaching the server.

1. Turn on Windows Mobile Hotspot on the laptop and connect the phone to it. The laptop is usually `192.168.137.1` on its hotspot (check with `ipconfig`).
2. Pair the phone with wireless debugging.
3. Start the server. The first time, allow `dart.exe` through Windows Firewall on private and public networks.
4. Run a release build pointed at the laptop:

   ```powershell
   cd mobile
   flutter pub get
   flutter run --release --dart-define=MESHY_PROXY_BASE_URL=http://192.168.137.1:8080
   ```

   A release build keeps running if the wireless debugging connection drops.

Fallback: build without the define (the app then uses `http://localhost:8080`) and run `adb reverse tcp:8080 tcp:8080`, over USB or wireless debugging.

## Validation

```bash
cd server && dart test
cd mobile && flutter analyze && flutter test
```

## Team

Built by the Voxel team at Gen AI Genesis, where it won Best AI Hack by IBM.

## Credits

The Saturn V model is based on "Saturn V - NASA" (https://sketchfab.com/3d-models/saturn-v-nasa-7a2c9709ff8144c8b3b18ec84b5e112e) by Stanley Creative (https://sketchfab.com/Stanley_Creative), licensed under CC-BY-ND-4.0 (http://creativecommons.org/licenses/by-nd/4.0/).

Do not commit API keys. `server/.env.local` is ignored by git.
