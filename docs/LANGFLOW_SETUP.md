# Langflow setup for Voxel lesson facts

Without a Gemini key, or when Gemini is down, Voxel's lesson facts go: phone → Voxel server → **Langflow flow** → **IBM watsonx.ai (Granite)**.
If Langflow is closed or fails, the server calls watsonx.ai directly, so facts still appear.

Claude Code can do most of this through Langflow's local API (see "Langflow setup by Claude Code" in `DEMO_HANDOFF.md`). The steps below are the spec for the flow and also work by hand in about 15 minutes. Either way, the watsonx API key and Project ID are entered by Taimoor, never through chat.

## 1. Build the flow

Open Langflow Desktop and open the existing **Voxel** flow (or duplicate it and work on the copy).

1. **Delete** the Agent, the first Prompt Template (the "expert prompt engineer" one) and its Language Model, and the SQL Database component. One model call is faster and more reliable for a live demo.
2. Keep **Chat Input**, one **Prompt Template**, one **Language Model** and **Chat Output**, wired in that order.
3. Put this in the Prompt Template. The double braces are literal JSON; `{topic}` is the variable.

   ```
   You are an educational research assistant for a classroom AR app.
   Write exactly six facts about the topic below.

   Rules:
   - Every fact must be accurate. Do not invent information.
   - Every fact must be different and cover a different aspect of the topic.
   - Each fact is one or two short sentences a high school student understands.
   - Include one surprising or memorable fact.

   Return ONLY valid JSON, with no Markdown and no code fences, using exactly this schema:
   {{"topic": "", "fact1": "", "fact2": "", "fact3": "", "fact4": "", "fact5": "", "fact6": ""}}

   Topic: {topic}
   ```

4. Connect **Chat Input → Prompt Template (topic)** and **Prompt Template → Language Model (input)** and **Language Model → Chat Output**.
5. In Langflow **Settings → Model Providers → IBM WatsonX** (Langflow 1.14 keeps provider credentials here, not in the node), fill in and enable:
   * your watsonx.ai **API key** and **Project ID**
   * the **Endpoint URL** for your project's region (Dallas is `https://us-south.ml.cloud.ibm.com`)

   Then in the flow's **Language Model** node pick a **Granite** model, ideally the same one as `WATSONX_MODEL_ID` in `server/.env.local` (default `ibm/granite-4-h-small`), with temperature around 0.2.

   If Langflow reports a missing package for IBM watsonx.ai, install the one it names (it did the same for Gemini before).
6. Open the **Playground**, type `red panda`, and check that you get the JSON with six facts.

## 2. Make it callable from the server

1. Open the flow's **API access** pane and copy the **flow ID** (or set an endpoint name such as `voxel-facts` in the flow settings and use that).
2. In Langflow **Settings → Langflow API Keys**, create a key for Voxel.
3. In `server/.env.local` set:

   ```
   LANGFLOW_URL=http://127.0.0.1:7860
   LANGFLOW_FLOW_ID=<flow id or endpoint name>
   LANGFLOW_API_KEY=<the key you created>
   ```

   Keep `WATSONX_API_KEY` and `WATSONX_PROJECT_ID` filled in too: that is the fallback.

## 3. Check it

Start the server with `run_demo.ps1`. You should see:

* `Langflow facts enabled ...` and `Langflow is reachable ...`
* `watsonx.ai direct facts enabled ...`

Then open `http://localhost:8080/healthz`. It should show `"facts": "langflow>watsonx"`.
In the app, the facts badge reads **Langflow + IBM watsonx.ai · granite...** when facts came through Langflow, or **IBM watsonx.ai · granite...** when the fallback answered.

## During the demo

Keep Langflow Desktop open with the Voxel flow on screen. After the facts appear in AR, switch to the canvas: "This is the AI pipeline behind those facts, built in Langflow and running on watsonx.ai Granite. A teacher's team could change this prompt, for example to set a reading level, without an app update."
