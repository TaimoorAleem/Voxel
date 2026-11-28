# Voxel

Learn anything in augmented reality. Voxel is a Flutter AR app with three modes:

* **AI Model Generator**: describe any object, Meshy turns it into a 3D model, and you place it on a real table. IBM watsonx.ai (Granite) writes six lesson facts about it, shown next to the model.
* **Saturn V Launch**: place the Saturn V, explore its parts, and launch it with a countdown, engine sound and exhaust.
* **Saturn V Diagram**: a labelled AR diagram of every stage, including the Instrument Unit that IBM built.

The repo has two parts:

* `mobile/`: the Flutter app (Android with ARCore, or iOS with ARKit)
* `server/`: a small Dart server that keeps API keys off the phone, runs the Meshy preview and refine workflow, asks watsonx.ai for lesson facts, and saves finished models so they can be shown again instantly

## Run the server (Windows)

```powershell
cd server
copy .env.local.example .env.local   # then fill in your keys
powershell -ExecutionPolicy Bypass -File .\run_demo.ps1
```

On macOS or Linux, export the same variables from `.env.local.example` and run `dart run bin/server.dart`.

Check it at `http://localhost:8080/healthz`. `"facts": "watsonx"` means watsonx.ai is on.

Endpoints:

* `POST /api/meshy/generate` and `GET /api/meshy/generate/:jobId` (job includes `facts`)
* `POST /api/facts` with `{"topic": "..."}` returns six watsonx.ai facts
* `GET /api/models` lists saved models, served from `GET /models/<id>.glb`

## Run the app on an Android phone

Plug the phone in over USB, then:

```powershell
adb reverse tcp:8080 tcp:8080
cd mobile
flutter pub get
flutter run
```

`adb reverse` lets the phone reach the laptop at `http://localhost:8080` over the cable, so venue Wi‑Fi does not matter. To go wireless, run with `--dart-define=MESHY_PROXY_BASE_URL=http://<laptop-ip>:8080` (same hotspot) or a Tailscale name.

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
