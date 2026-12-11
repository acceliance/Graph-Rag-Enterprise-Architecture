# Prepare your first launch

Before the onboarding session with Acceliance, check your own Windows environment with the commands below. In that session, Acceliance helps you load the **model** and the **documents**, and shows you how model-based RAG answers questions from them. That session goes faster when every check below already passes.

Run each command in **Windows PowerShell**, one at a time. Under each command, *Expected* says what a correct result looks like. If a result differs, the *If not* line says what to do. Labels may appear in your Windows language (for example `Version WSL :` in French).

Time needed: about 15 minutes, plus the first image download.

## 1. Machine

Check the memory available to the application.

```powershell
# Total memory of this computer, in GB
[math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB)
```

*Expected:* `16` or more. 8 GB is enough for a small pilot (about 1 000 documents).

## 2. WSL 3 (runs the containers)

The application runs in WSL containers, started with the `wslc` command. `wslc` ships with WSL 3.

```powershell
# WSL version: the first line must start with 3
wsl --version
```

*Expected:* a first line such as `WSL version: 3.0.5.0`. Any version 3.0.1 or later works.
*If not:* run `wsl --update`, then `wsl --shutdown`, and check again. If `wsl` is not found, run `wsl --install` and restart Windows.

```powershell
# The container command that ships with WSL 3
wslc --version
```

*Expected:* `wslc 3.0.5.0` or similar.
*If not:* run `wsl --shutdown`, then try again.

```powershell
# The container engine answers
wslc container list
```

*Expected:* a header line (`CONTAINER ID   IMAGE   ...`) and no error. The list can be empty.

## 3. Git

```powershell
# Git for Windows is installed
git --version
```

*Expected:* `git version 2.45` or later.
*If not:* install it, then open a **new** PowerShell window:

```powershell
winget install --id Git.Git -e --source winget
```

## 4. Get the application

Pick the folder that will hold the application, then clone it. The `core.longpaths` option is required: some model files have very long paths.

```powershell
# Clone the repository (first time only)
git clone -c core.longpaths=true https://github.com/acceliance/Graph-Rag-Enterprise-Architecture
cd Graph-Rag-Enterprise-Architecture
```

*Expected:* `Cloning into 'Graph-Rag-Enterprise-Architecture'...` and no `Filename too long` error.
*Already cloned?* Go into the folder and run `git pull` instead.

```powershell
# You are in the right folder
Test-Path .\.env.example, .\wslc-up.ps1, .\model\enterprise-architecture-model.json
```

*Expected:* `True` three times.

## 5. Settings file (`.env`)

`.env` holds your settings and the two database secrets. Create it once; never share or commit it.

```powershell
# Create .env from .env.example with two random secrets (skip if .env already exists)
if (-not (Test-Path .env)) {
  (Get-Content .env.example -Raw -Encoding UTF8) `
    -replace '(?m)^NEO4J_PASSWORD=.*$', "NEO4J_PASSWORD=$([guid]::NewGuid().ToString('N'))" `
    -replace '(?m)^QDRANT_API_KEY=.*$', "QDRANT_API_KEY=$([guid]::NewGuid().ToString('N'))" |
    Set-Content .env -Encoding UTF8 -NoNewline
}
```

```powershell
# Both secrets are filled in (shows the length only, not the value)
Select-String .env -Pattern '^(NEO4J_PASSWORD|QDRANT_API_KEY)=(.*)$' | ForEach-Object { "$($_.Matches.Groups[1].Value): $($_.Matches.Groups[2].Value.Length) characters" }
```

*Expected:* `NEO4J_PASSWORD: 32 characters` and `QDRANT_API_KEY: 32 characters`.

## 6. Network and port

```powershell
# The application images can be downloaded (public, no login)
Test-NetConnection registry-1.docker.io -Port 443 -InformationLevel Quiet
```

*Expected:* `True`.
*If not:* your network or proxy blocks Docker Hub. `wslc` does not use the Windows proxy settings, so tell Acceliance before the session.

```powershell
# Port 8080 is free for the web page
Get-NetTCPConnection -LocalPort 8080 -State Listen -ErrorAction SilentlyContinue
```

*Expected:* no output.
*If not:* another program uses port 8080 (often a Docker Desktop stack). Stop it, or start the application on another port in step 7 with `.\wslc-up.ps1 -Port 8090`.

## 7. Start and stop

```powershell
# Start the four containers (the first start downloads the images: a few minutes)
.\wslc-up.ps1
```

*Expected:* the last lines read `Graph-RAG is up:  http://localhost:8080` and `Started: graphrag-qdrant, graphrag-neo4j, graphrag-api, graphrag-web`.
*If not:* the red message says what failed and which `wslc container logs ...` command shows the details.

```powershell
# All four containers are running
wslc container list
```

*Expected:* `graphrag-qdrant`, `graphrag-neo4j`, `graphrag-api` and `graphrag-web`, all running.

Then **open your browser on http://localhost:8080** (or the port you chose). The first visit shows the screen to create the administrator account: you can create it now, or keep it for the session with Acceliance.

```powershell
# Stop the application when you are done (your data is kept)
.\wslc-down.ps1
```

*Expected:* `==> Stopped: graphrag-web, graphrag-api, ...` with the four containers. Start again later with `.\wslc-up.ps1`.

## Ready for the session

Your environment is ready when:

- [ ] WSL is version 3 and `wslc container list` answers
- [ ] Git works and the repository is cloned
- [ ] `.env` exists with both secrets filled in
- [ ] `.\wslc-up.ps1` ends with `Graph-RAG is up` and http://localhost:8080 opens in your browser

During the session, Acceliance loads the model (`model\enterprise-architecture-model.json`) and the sample documents (`samples\source-docs\`) with you, then shows how the answers come from the model and cite the documents.

## Note: set your AI API keys

The application calls AI models with **your own API keys**. Set them before the session, otherwise nothing can be extracted from the documents or answered. For sensitive documents, you can use self-hosted models instead of API keys: see *Option: a self-hosted AI model for full sovereignty* below.

1. Sign in on http://localhost:8080, then open **Administration ▸ AI settings**.
2. Under **Connections (API keys)**, add one connection per key: pick the **Provider**, give it a **Name**, paste the **API key**, click **Test**, then **Add**.
3. Under **Slots**, choose a connection and a model for each of the three slots: **Chat (agent)**, **Extraction** and **Embeddings**. Each slot must show **ready**.

> **Anthropic has no embeddings model.** An Anthropic key can serve the **Chat** and **Extraction** slots, but not **Embeddings**. For the Embeddings slot you also need an **OpenAI** or a **Voyage AI** key.

In the example below, an OpenAI connection serves Chat and Embeddings, and an Anthropic connection serves Extraction.

![Administration ▸ AI settings: two connections (OpenAI and Anthropic) and the three slots](docs/images/ai-settings.png)

## Option: a self-hosted AI model for full sovereignty

With a cloud provider (OpenAI, Anthropic, Voyage AI), the text of your PDFs and the questions you ask are sent to that provider to be read, indexed and answered. For **sensitive documents**, you can run the AI models yourself instead, on a server you control or on this computer. Then **no document, question or answer leaves your network**: the PDFs, the graph (Neo4j), the vectors (Qdrant) and the AI models all stay on your infrastructure.

The application works with any **OpenAI-compatible server**, such as Ollama, vLLM or Open WebUI.

1. Install the server and load one model for each slot, for example:

   | Slot | Example model |
   |---|---|
   | Chat (agent) | `qwen3.5:9b` |
   | Extraction | `qwen2.5:7b-instruct` |
   | Embeddings | `bge-m3` |

2. In **Administration ▸ AI settings**, add an **on-premises** connection: enter the server's address instead of an API key, and the **context window** the model was loaded with. Click **Test**, then **Add**.
3. Under **Slots**, choose that connection for **all three slots**: Chat, Extraction **and** Embeddings. Full sovereignty holds only if no slot uses a cloud provider.

> **Server on this same computer?** The application runs inside containers, where `localhost` is the container itself, not Windows. Use the address `host.wslc.internal` instead, for example `http://host.wslc.internal:11434/v1` for Ollama. If **Test** fails, make the server listen on all addresses (for Ollama: set `OLLAMA_HOST=0.0.0.0`, then restart Ollama).

A self-hosted model needs a GPU to run at a useful speed, and extracting a large corpus takes longer than with a cloud provider. Choose the embedding model before the session: the model you load in the session is bound to it, and changing it later means indexing every document again. Tell Acceliance before the session if you plan to use a self-hosted model.
