# Acceliance Graph-RAG — deployment kit

[![Maintained by Acceliance](https://img.shields.io/badge/maintained%20by-Acceliance-0072C6)](https://github.com/acceliance)
[![License: Apache-2.0](https://img.shields.io/badge/license-Apache--2.0-success)](LICENSE)
[![Last commit](https://img.shields.io/github/last-commit/acceliance/Graph-Rag-Deploy?label=last%20commit)](https://github.com/acceliance/Graph-Rag-Deploy/commits/main)
[![Docker Hub](https://img.shields.io/badge/images-Docker%20Hub-2496ED?logo=docker&logoColor=white)](https://hub.docker.com/u/acceliance)

Turn a folder of PDFs into a **typed knowledge graph** you can question. You declare a data
model once (classes, attributes, relations, enumerations); the product extracts matching data
from every PDF into **Neo4j**, keeps the evidence (chunks and pages) in **Qdrant**, and answers
questions with both — through a web agent, a REST API and an **MCP** endpoint for external AI
hosts. Works with Claude, OpenAI, or an **on-premises** OpenAI-compatible server (Ollama,
vLLM, Open WebUI…).

This repository is the **deployment kit only**: a Compose file, an environment template, start
and backup scripts, reverse-proxy examples and samples. It builds nothing; it pulls the
published images. **Free to deploy**: the kit is open source (Apache 2.0) and the product
images are **free of use and free of charge** under their own licence — see *Licence* at the
end, and *Licensing* (§9a) for how to let Acceliance know you're a customer.

> **Status.** The product images referenced in `.env.example` (`acceliance/graphrag-api`,
> `acceliance/graphrag-web`) are published with the first release, on the Acceliance Docker Hub
> organisation: [hub.docker.com/u/acceliance](https://hub.docker.com/u/acceliance). Until that
> release is published, `docker compose pull` will fail on those two images — the kit itself is
> final.

---

## 1. Prerequisites

- Docker Engine 24+ with the Compose v2 plugin (Linux), or Docker Desktop (Windows, macOS).
- 4 vCPU / 16 GB RAM for the v1 target corpus (10 000 documents); 2 vCPU / 8 GB is enough
  to try it. See *Sizing*.
- Network access to Docker Hub (the four images) and to your AI provider — or none at all if
  every model runs on-premises.
- An AI provider for three roles: **chat** (agent), **extraction** (structured output) and
  **embeddings**. Anthropic serves no embedding model, so embeddings come from OpenAI or an
  on-premises server. Keys are entered in the application after start-up, never in a file.

## 2. Quick start

```bash
git clone https://github.com/acceliance/Graph-Rag-Deploy.git
cd Graph-Rag-Deploy
scripts/up.sh
```

```powershell
git clone https://github.com/acceliance/Graph-Rag-Deploy.git
cd Graph-Rag-Deploy
.\scripts\up.ps1
```

The script checks Docker, creates `.env` from `.env.example` with **generated secrets**,
creates `./data`, pulls the pinned images, starts the stack and waits until the web edge is
healthy. Then open **http://localhost:8080**.

Doing it by hand instead:

```bash
cp .env.example .env        # set NEO4J_PASSWORD and QDRANT_API_KEY (both required)
docker compose pull
docker compose up -d
docker compose ps
```

Never run `docker compose up --build` here: there is no source tree and no `build:` section.

## 2a. Windows without Docker Desktop: WSL containers (`wslc`)

Since **WSL 3.0.1** (September 2026), Windows runs Linux containers natively through **`wslc.exe`**,
the WSL container CLI. It ships with WSL itself, so you don't need Docker Desktop or any other
container engine. Its syntax follows Docker's (`wslc run`, `wslc image pull`,
`wslc container list`…), and `container.exe` is an alias for it.

`wslc` has **no Compose support yet**, so `docker compose up` has no `wslc` equivalent.
[`scripts/wslc.ps1`](scripts/wslc.ps1) does what the Compose file does: it creates the
network and starts the four containers in dependency order with the same images, variables and
volumes. It also stops, updates and inspects the stack.

### Install WSL 3.0.1 or later

Prerequisites: Windows 11, or Windows 10 version 2004 (build 19041) or later, with hardware
virtualization enabled in the BIOS/UEFI. Open PowerShell **as administrator**.

1. **WSL not installed yet.** Install WSL without a Linux distribution (`wslc` doesn't need
   one), then restart Windows:

   ```powershell
   wsl --install --no-distribution
   ```

2. **Update to the latest WSL** (3.0.1 or later, from the Microsoft Store), then restart WSL:

   ```powershell
   wsl --update
   wsl --shutdown
   ```

   Behind a corporate proxy or without Store access, `wsl --update` can fail (error
   `Wsl/UpdatePackage/0x80190197`). Install the MSI from the
   [WSL releases page](https://github.com/microsoft/WSL/releases) instead
   (`wsl.<version>.x64.msi`, or `arm64`).

3. **Check the versions.** `wsl --version` must show `3.0.1.0` or later on its first line
   (the line is in your Windows language). Then check the container CLI and run a test
   container:

   ```powershell
   wsl --version
   wslc version
   wslc run --rm hello-world
   ```

4. **Give the container VM enough memory.** Neo4j alone takes `NEO4J_HEAP_MAX` +
   `NEO4J_PAGECACHE` (3 GB by default). `wslc settings` opens
   `%USERPROFILE%\AppData\Local\wslc\settings.yaml`; set `session.memorySize` (for example
   `8GB`) and `session.cpuCount` to match *Sizing*, then run `wsl --shutdown` to apply them.

**About Docker containers.** `wslc` runs standard OCI images from Docker Hub, the same ones
the Compose file uses (`neo4j`, `qdrant/qdrant`, `acceliance/graphrag-*`). It runs its own
engine in its own VM, so images and containers are **not shared** with Docker Desktop or with
a Docker Engine installed inside a WSL distribution. Use one or the other for this stack: if
both run it, they fight over port `8080`. Docker Hub limits still apply; `wslc login` signs in
to Docker Hub just as `docker login` does.

### Start the server with `wslc`

From the repository folder, in a normal (non-administrator) PowerShell:

```powershell
.\scripts\wslc.ps1
```

If scripts are blocked by the execution policy:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\wslc.ps1
```

The script behaves like `up.ps1`. It creates `.env` with **generated secrets** when it is
missing and creates `./data`. It then creates the `graphrag-net` network and starts Qdrant and
Neo4j. Once Neo4j has started it starts `graphrag-api`, then `graphrag-web`, waits for the web
edge to answer and prints the URL: **http://localhost:8080** by default. It is idempotent:
run it again after editing `.env`. The containers are recreated and `./data` is kept.

| Task | Command |
|---|---|
| Start the stack (or apply an edited `.env`) | `.\scripts\wslc.ps1` |
| Stop the containers (`./data` is kept) | `.\scripts\wslc.ps1 Stop` |
| Pull the images named in `.env`, then recreate the containers | `.\scripts\wslc.ps1 Update` |
| Status | `.\scripts\wslc.ps1 Status` |
| Logs | `.\scripts\wslc.ps1 Logs -Service api` (or `web`, `neo4j`, `qdrant`) |
| Shell in a container | `wslc container exec -it graphrag-api sh` |

<details>
<summary>The same start-up as individual <code>wslc</code> commands</summary>

What the script runs, with the variables of `.env` shown as PowerShell variables
(`$NEO4J_PASSWORD`, `$QDRANT_API_KEY`, `$API_IMAGE`, `$WEB_IMAGE`) and the default values for
the rest. Start each container only after the previous ones report `healthy` in
`wslc container list`.

```powershell
$D = "$PWD\data"
wslc network create graphrag-net

wslc container run -d --name graphrag-qdrant --network graphrag-net --network-alias qdrant `
  -v "$D\qdrant:/qdrant/storage" `
  -e "QDRANT__SERVICE__API_KEY=$QDRANT_API_KEY" -e "QDRANT__TELEMETRY_DISABLED=true" `
  --health-cmd "bash -c ':> /dev/tcp/127.0.0.1/6333' || exit 1" --health-interval 15s `
  qdrant/qdrant:v1.15.5

wslc container run -d --name graphrag-neo4j --network graphrag-net --network-alias neo4j `
  -v "$D\neo4j\data:/data" -v "$D\neo4j\logs:/logs" -v "$D\neo4j\import:/var/lib/neo4j/import" `
  -e "NEO4J_AUTH=neo4j/$NEO4J_PASSWORD" `
  -e "NEO4J_server_memory_heap_initial__size=1G" -e "NEO4J_server_memory_heap_max__size=2G" `
  -e "NEO4J_server_memory_pagecache_size=1G" `
  -e "NEO4J_server_config_strict__validation_enabled=false" -e "NEO4J_dbms_usage__report_enabled=false" `
  --health-cmd "wget -q --spider http://localhost:7474" --health-interval 15s --health-start-period 60s `
  neo4j:5.26.30-community

wslc container run -d --name graphrag-api --network graphrag-net --network-alias graphrag-api `
  -v "$D\api:/data" `
  -e "NEO4J_URI=bolt://neo4j:7687" -e "NEO4J_USER=neo4j" -e "NEO4J_PASSWORD=$NEO4J_PASSWORD" `
  -e "QDRANT_URL=http://qdrant:6333" -e "QDRANT_API_KEY=$QDRANT_API_KEY" `
  -e "GRAPHRAG_DATA_DIR=/data" -e "AUTH_COOKIE_SECURE=false" -e "TZ=Europe/Paris" `
  --health-cmd "python -c 'import sys, urllib.request as r; r.urlopen(sys.argv[1])' http://localhost:8000/health" `
  --health-interval 30s --health-start-period 40s `
  $API_IMAGE

wslc container run -d --name graphrag-web --network graphrag-net `
  -p 0.0.0.0:8080:80 `
  -e "GRAPHRAG_API_UPSTREAM=http://graphrag-api:8000" -e "AUTH_MODE=standalone" `
  --health-cmd "curl -fsS -o /dev/null http://localhost:80/" --health-interval 30s `
  $WEB_IMAGE
```

`AUTH_COOKIE_SECURE=false` here is for a plain-HTTP pilot. Keep `true` behind HTTPS (§5).

</details>

### Differences from Docker Compose

- **No restart policy.** `wslc` has no `--restart` option: after a Windows restart, run
  `.\scripts\wslc.ps1` again (or register it as a scheduled task at logon).
- **No `no-new-privileges` and no log rotation.** These Compose settings have no `wslc`
  equivalent.
- **Backup.** `scripts/backup.ps1` drives `docker compose`. With `wslc`, run
  `.\scripts\wslc.ps1 Stop`, archive `data\` and `.env`, then start again.
- **Port binding.** `wslc` binds published ports to `127.0.0.1` unless told otherwise
  (`session.defaultBindingAddress`). The script publishes on `GRAPHRAG_HTTP_BIND` explicitly.
  If other machines still cannot reach the port, check that setting and the Windows firewall.
- **Compose.** Microsoft has announced Compose support as the next step for WSL containers.
  Until it ships, use `wslc.ps1`; `docker-compose.yaml` stays the reference definition of
  the stack.

## 3. First start, step by step

1. **Administrator.** The first visit shows the bootstrap screen: create the first account.
   There is no seeded account and nothing is reachable anonymously.
2. **AI settings** (*Admin ▸ AI settings*). Choose a provider and a model for each of the
   three slots, enter the key or the on-premises URL, press *Test*. For an on-premises server
   also set the context window the model was loaded with. Keys are stored under `./data/api`
   and re-read on every request — no restart.
3. **Model** (*Model*). Upload a model JSON, or click *Load the sample* (billing model). Check
   its Graph-RAG settings: which attributes identify an instance of each class, how to
   normalise them, which classes drive the relevance gate. They are GraphRag stereotypes inside
   the model, so a ModelioUtils export annotated with the GraphRag module arrives filled in;
   what you change in the editor is written back into the model. *Initialise*. The model is
   projected into Neo4j as a metamodel and rendered as a Mermaid diagram. No model yet? Design
   it in Modelio and export it with its stereotypes ([§3a](#3a-designing-the-model-in-modelio)),
   or draft one with an AI assistant from the schema and the sample
   ([`schemas/README.md`](schemas/README.md)). Relevance-gate thresholds are set per model version afterwards
   (*AI settings*).
4. **Documents.** Drop PDFs. Each one is parsed (OCR for scanned pages), checked for relevance
   against the model (a cooking recipe against a billing model is rejected with a reason),
   extracted, written to the graph and indexed. Try `samples/source-docs/` — see
   [`samples/README.md`](samples/README.md) for what to expect.
5. **Agent.** Ask. Every factual sentence carries a citation `[document p.N]` that opens the
   page. Pick a **profile** (*Enterprise Architect*, or your own) to change
   the agent's role and persona; import
   [`samples/profiles/enterprise-architect.md`](samples/profiles/enterprise-architect.md) from *Admin ▸ Profiles*. To write your
   own profile, draft its prompt with the Acceliance prompt generator at
   <https://masterprompter.acceliance.fr>, then transcribe the generated fields into the
   profile's front-matter (see [`schemas/README.md`](schemas/README.md)).

## 3a. Designing the model in Modelio

Instead of writing the model JSON by hand, design it as a UML class model in
[Modelio](https://www.modelio.org/) 5.4 and let two Modelio modules generate the file: the
**GraphRag** module declares the Graph-RAG stereotypes, and **ModelioUtils** exports the model,
stereotypes included, in the exact format the *Model* screen uploads
([`schemas/schema_uml_model.json`](schemas/schema_uml_model.json)).

**Once per Modelio installation**

1. Pull the public repository
   [acceliance/ModelioForDataGovernance](https://github.com/acceliance/ModelioForDataGovernance),
   which ships **ModelioUtils** 5.4.01 prebuilt (GraphRag requires it):

   ```bash
   git clone https://github.com/acceliance/ModelioForDataGovernance.git
   ```

   Add `ModelioForDataGovernance/modules/ModelioUtils_5.4.01.jmdac` to the catalog:
   *Configuration ▸ Modules catalog ▸ Add a module to the catalog…*.
2. Add [`modelio/GraphRag_5.4.01.jmdac`](modelio/) to the catalog the same way.

**Once per Modelio project**

3. In the **Modules** view, deploy ModelioUtils, then GraphRag.
4. Still in the **Modules** view, select ModelioUtils and set its parameter **Enable Model
   Export** to true (it is off by default, and also enables the import).

**Designing the model**

5. Model the domain in one package: classes (with a `domain`), attributes, relations and
   enumerations. Describe each of them: the descriptions are exported and help the extraction.
6. Apply the stereotypes and fill their tagged values in the element's properties:
   - `GraphRagIdentity` on each attribute that identifies an instance (with
     `graphRagNormalise`, and `graphRagIdentityOrder` for a composite key);
   - `GraphRagEntity` on a class for its matching, anchor, extraction hints and extraction
     group;
   - `GraphRagEmbed` on a long String attribute to index on its own (applied once on the class
     that declares it, subclasses inherit it).

   [`schemas/README.md`](schemas/README.md) lists every tagged value and its allowed values;
   [`model/enterprise-architecture-model.json`](model/enterprise-architecture-model.json)
   shows a complete example.

**Generating the model file**

7. Right-click the package ▸ **Export Model** (ModelioUtils), choose the output folder,
   *Export*. The JSON file holds the model and every GraphRag stereotype applied to it.
8. Upload that file on the *Model* screen. The settings editor opens already filled in from the
   stereotypes; *Validate*, then *Initialise* (or *Upgrade* for a new version of a model in use).

**The way back.** A setting changed in the Graph-RAG editor is written into the model as a
stereotype. *Model ▸ Settings ▸ Download the model* returns the file; right-click the package ▸
**Import Model** (ModelioUtils) brings the changes back into Modelio, so the Modelio project
stays the reference. The import needs the GraphRag module deployed in the project, since it
checks each stereotype property's name and type against it.

## 4. Configuration reference

All variables live in [`.env.example`](.env.example), with comments. The ones that matter:

| Variable | Required | Default | Purpose |
|---|---|---|---|
| `NEO4J_PASSWORD` | **yes** | none | Neo4j auth. No fallback: the stack refuses to start without it |
| `QDRANT_API_KEY` | **yes** | none | Qdrant auth on the internal network |
| `GRAPHRAG_API_IMAGE`, `GRAPHRAG_WEB_IMAGE` | yes | pinned `vX.Y.Z` | Product images; update both together |
| `GRAPHRAG_HTTP_BIND`, `GRAPHRAG_HTTP_PORT` | no | `0.0.0.0`, `8080` | The only published port; bind `127.0.0.1` behind a reverse proxy |
| `AUTH_COOKIE_SECURE` | no | `true` | Requires HTTPS; `false` only for an HTTP pilot |
| `NEO4J_HEAP_MAX`, `NEO4J_PAGECACHE`, `QDRANT_ON_DISK_VECTORS` | no | `2G`, `1G`, `false` | Sizing |
| `GRAPHRAG_MAX_UPLOAD_MB`, `GRAPHRAG_MAX_PAGES` | no | `50`, `500` | Upload limits |
| `GRAPHRAG_OCR_LANGS` | no | `fra+eng` | OCR languages (packs shipped: French, English) |
| `GRAPHRAG_RETENTION_DAYS` | no | `0` | Auto-purge documents older than N days |
| `MCP_ENABLED`, `MCP_ALLOWED_HOSTS` | when MCP is used | unset | See *MCP* |
| `AUTH_MODE` | no | `standalone` | `standalone`, `office365`, `google`, `keycloak` or `azure`; see *Signing in with your organisation* |
| `COMPOSE_PROFILES` | `office365`, `google`, `keycloak` | unset | `federated` starts the `oauth2-proxy` sign-in sidecar; `federated,keycloak` also starts Keycloak and its database |
| `OAUTH2_PROVIDER`, `OAUTH2_OIDC_ISSUER_URL`, `OAUTH2_CLIENT_ID`, `OAUTH2_CLIENT_SECRET`, `OAUTH2_COOKIE_SECRET`, `OAUTH2_REDIRECT_URL` | `office365`, `google`, `keycloak` | none | The identity provider and the web application registered on it |
| `GRAPHRAG_PUBLIC_URL` | `keycloak` | none | The address people type (`https://graphrag.example.com`): Keycloak's pages are under `/auth` |
| `KEYCLOAK_ADMIN`, `KEYCLOAK_ADMIN_PASSWORD`, `KEYCLOAK_DB_PASSWORD`, `KEYCLOAK_ADMIN_PORT` | `keycloak` | `admin`, generated, generated, `8180` | Keycloak's first administrator (first start only), its database password, its admin console port on 127.0.0.1 |
| `KEYCLOAK_AIA_MAX_AGE` | `keycloak` | `43200` | Seconds after signing in during which people set up or reset their own authenticator (*My security ▸ Manage my authenticator*) without signing in again (Keycloak's default: 300); set on the first start |
| `KEYCLOAK_SERVICE_SECRET` | `keycloak` | generated | Secret of Keycloak's service account `graphrag-admin` (created, and its secret realigned, on a start with `KEYCLOAK_ADMIN_PASSWORD`): MFA is then decided in Graph-RAG (*Administration ▸ MFA*, *My security*) and enforced by Keycloak. Empty: MFA stays managed in Keycloak. `KEYCLOAK_MFA` is removed: `up.ps1` / `up.sh` refuse it |
| `OAUTH2_SKIP_OIDC_DISCOVERY`, `OAUTH2_LOGIN_URL`, `OAUTH2_REDEEM_URL`, `OAUTH2_OIDC_JWKS_URL` | `keycloak` | `false`, empty | Sign-in at the public URL, token and keys inside the network; values in `.env.example` |
| `OAUTH2_EMAIL_DOMAIN`, `OAUTH2_COOKIE_DOMAIN`, `OAUTH2_COOKIE_EXPIRE`, `OAUTH2_SCOPE` | no | `*`, empty, `12h`, `openid email profile` | Allowed e-mail domain, cookie domain, sign-in lifetime, requested scopes |

**Not in `.env`, on purpose:** AI provider keys, on-premises URLs and model names. They are
entered from the application and stored under `./data/api`. The only secrets `.env` holds are the
two database secrets and, in `office365` / `google` / `keycloak` mode, the sign-in client secret
and cookie secret (plus, for `keycloak`, its database and first-administrator passwords;
`scripts/up.sh` / `up.ps1` generate them).

### Signing in with your organisation

The authentication modes and OAuth tokens need product images that include them (see the
release notes); an older `graphrag-web` image stops at start-up in any mode but `standalone`.

| `AUTH_MODE` | Who signs people in | What to set |
|---|---|---|
| `standalone` (default) | The application: e-mail and password | nothing |
| `office365` | Microsoft Entra ID | an Entra app registration (platform *Web*, redirect URI `https://<host>/oauth2/callback`), `COMPOSE_PROFILES=federated`, `OAUTH2_PROVIDER=oidc`, `OAUTH2_OIDC_ISSUER_URL`, `OAUTH2_CLIENT_ID`, `OAUTH2_CLIENT_SECRET`, `OAUTH2_COOKIE_SECRET`, `OAUTH2_REDIRECT_URL` |
| `google` | Google Workspace | an OAuth client *Web application* with the same redirect URI, `COMPOSE_PROFILES=federated`, `OAUTH2_PROVIDER=google`, the same `OAUTH2_*` lines without the issuer |
| `keycloak` | Keycloak, run by this stack: no Microsoft or Google tenant needed | the `keycloak` block of `.env.example` (`COMPOSE_PROFILES=federated,keycloak`, `GRAPHRAG_PUBLIC_URL`, the `OAUTH2_*` lines), then people created in Keycloak; see below |
| `azure` | Azure Container Apps *Easy Auth* in front of `graphrag-web` | Authentication on the Container App (Entra ID, *redirect to login*) with the machine paths listed in `.env.example` as excluded paths |

Accounts and roles still live in *Administration ▸ Accounts*: the identity provider says who signs in, the
application what they may do. A person the provider lets in but who has no active account sees
"account not provisioned" instead of the application. On an empty account store, the first
person to sign in becomes administrator. MCP, A2A and the public query API are never behind the
sign-in page. `scripts/wslc.ps1` runs `standalone` only; use `scripts/up.ps1` for the other
modes.

#### Keycloak (`AUTH_MODE=keycloak`)

For organisations without a Microsoft 365 or Google Workspace tenant. Keycloak and its Postgres
run next to Graph-RAG (`graphrag-keycloak`, `graphrag-keycloak-db`, state in
`./data/keycloak-db`, included in the backups); people sign in on Keycloak's pages, served by
the same site under `https://<host>/auth`.

1. In `.env`, uncomment the `keycloak` block of `.env.example` and replace
   `https://graphrag.example.com` with your address everywhere. `scripts/up.sh` (or `up.ps1`)
   generates the empty secrets and starts the stack.
2. Open the admin console from the server itself, `http://127.0.0.1:8180/auth/admin` (from your
   workstation, through an SSH tunnel on the same port: `ssh -N -L 8180:127.0.0.1:8180 root@<your-server>`;
   another port, e.g. when 8180 is busy on your machine: [docs/users-and-mfa.md](docs/users-and-mfa.md#opening-the-console-from-your-workstation-ssh-tunnel)), as `KEYCLOAK_ADMIN` with the generated
   `KEYCLOAK_ADMIN_PASSWORD`. Create a permanent administrator in the *master* realm, then empty
   `KEYCLOAK_ADMIN_PASSWORD` in `.env`. The admin console is never served on the public address.
3. Realm *graphrag* ▸ *Users*: create each person with the e-mail of their *Administration ▸ Accounts*
   account (tick *Email verified*, set a password under *Credentials*). On an empty account
   store the first person to sign in becomes the Graph-RAG administrator.
4. MFA is decided in Graph-RAG and enforced by Keycloak (`KEYCLOAK_SERVICE_SECRET`, generated by
   `up.ps1` / `up.sh`). Optional by default: each person turns it on in *My security* and Keycloak
   asks them to set up an authenticator app (Microsoft Authenticator, Google Authenticator…) at
   their next sign-in. *Administration ▸ MFA* makes it mandatory for everyone (Keycloak's
   *browser-mfa* flow), for some roles or for named accounts, and resets a lost phone. MFA changes
   made in the Keycloak console are undone within 5 minutes. Details:
   [docs/users-and-mfa.md](docs/users-and-mfa.md). **Upgrading** an installation that has no
   `KEYCLOAK_SERVICE_SECRET` yet: add it to `.env` and start Keycloak once with
   `KEYCLOAK_ADMIN_PASSWORD` set, otherwise *Administration ▸ MFA* shows no switch
   ([procedure and checks](docs/users-and-mfa.md#setting-keycloak_service_secret)).

The realm (`keycloak/realm-graphrag.json`) is imported on the first start only: it locks an
account for a while after 5 failed passwords, asks for 12 characters at least, and has two
clients, `graphrag-web` (this site) and `graphrag-mcp` (MCP clients, see *MCP*). Later changes
are made in the admin console. Signing out of Graph-RAG also ends the Keycloak session.

Adding people, resetting passwords and handling MFA with Keycloak, Microsoft or Google:
[docs/users-and-mfa.md](docs/users-and-mfa.md).

## 5. Network, TLS and reverse proxy

The stack publishes **one** plain-HTTP port. Neo4j and Qdrant are never reachable from the
network. For anything beyond a pilot on a trusted LAN:

1. Set `GRAPHRAG_HTTP_BIND=127.0.0.1` in `.env` and restart (`scripts/up.sh`).
2. Put a TLS-terminating reverse proxy in front: [`reverse-proxy/nginx.conf.example`](reverse-proxy/nginx.conf.example)
   or [`reverse-proxy/apache.conf.example`](reverse-proxy/apache.conf.example). Both keep the
   `Host` header with its port (needed by the MCP allow-list), forward `X-Forwarded-Proto`, allow
   uploads of at least `GRAPHRAG_MAX_UPLOAD_MB`, and wait 300 s for the agent.
3. Keep `AUTH_COOKIE_SECURE=true`.

## 6. MCP — connecting an external AI host

The graph and its evidence can be queried by Claude Desktop, Claude Code, Copilot Studio or
your own agents through the Model Context Protocol, **read-only**, **off by default**, and
**key-gated** (without a key, nothing is served).

1. *Admin ▸ MCP*: switch on, issue a key (shown once), set the result cap.
2. In `.env`, set `MCP_ALLOWED_HOSTS` to the host and port your clients use
   (`graphrag.example.com:*`) and restart. Without it, every non-localhost client gets `421`.
3. Endpoint `https://<host>/api/mcp`, transport *streamable HTTP*, header
   `Authorization: Bearer <key>`. Have the host read `graphrag://schema/model` first.
4. *Admin ▸ MCP ▸ Last connections* shows who called what.

`MCP_ENABLED=false` in `.env` locks the feature for the whole deployment.

## 7. Day-2 operations

### Updating the product

```bash
# edit GRAPHRAG_API_IMAGE / GRAPHRAG_WEB_IMAGE in .env to the new release tag, then
scripts/up.sh          # pulls and restarts; ./data is never touched by an image
```

The API migrates its own data layout at start-up when needed and refuses to start on data
written by a newer version (downgrade guard). A release that needs a re-index says so in its
notes and registers a job you start from *Jobs*.

### Upgrading the data model

*Model ▸ Upgrade* shows a diff (added, removed, renamed classes and attributes, identity-key
changes) and the cost of re-indexing before you apply. The previous version stays queryable
until the re-index completes; *Abandon* returns to it at any time. With Modelio
([§3a](#3a-designing-the-model-in-modelio)), change the model there, export it again and
upload the new file in *Model ▸ Upgrade*.

### Backup and restore

Cold backup, consistent by construction (stops the containers for the duration):

```bash
scripts/backup.sh            # → backups/graphrag-<UTC stamp>.tar.gz  (data/ + .env)
```

```powershell
.\scripts\backup.ps1         # → backups\graphrag-<UTC stamp>.zip
```

Restore: `docker compose down`, replace `./data` (and `.env`) from the archive, `scripts/up.sh`.
On start the API reconciles its ledgers against both stores and reports any orphan on *About*.

### Rebuild from originals

`./data/api` alone (PDFs, ledgers, model, prompts, users) is enough to rebuild both stores:
*About ▸ Rebuild* replays every document. With *reuse extraction* it costs no LLM call.

### Sizing

| Corpus (20-page PDFs) | Host | Notes |
|---|---|---|
| 1 000 documents | 2 vCPU / 8 GB | defaults are fine |
| 10 000 documents | 4 vCPU / 16 GB | set `QDRANT_ON_DISK_VECTORS=true` under 16 GB |
| OCR-heavy corpora | +1 vCPU during ingestion | OCR renditions double the size of originals |

Ingestion speed is bound by the extraction model, not by the stores.

## 8. Troubleshooting

| Symptom | Cause and fix |
|---|---|
| `required variable NEO4J_PASSWORD is missing a value` | `.env` missing or the line empty. Run `scripts/up.sh`, or set both secrets by hand |
| `graphrag-api` restarts, log says `/data` not writable | Linux bind-mount ownership: `sudo chown -R 10001:10001 data/api` |
| `docker compose pull` fails on `acceliance/graphrag-*` | The release is not published yet, or the tag in `.env` does not exist. Check the tag on [Docker Hub](https://hub.docker.com/u/acceliance) |
| `toomanyrequests` from Docker Hub | Anonymous limit (100 pulls / 6 h per IP). `docker login` with a free account raises it |
| Login page never appears, cookie warnings in the browser | Serving over plain HTTP with `AUTH_COOKIE_SECURE=true`. Use HTTPS, or set it to `false` for a pilot |
| MCP client gets `421` | `MCP_ALLOWED_HOSTS` does not include the host:port used by the client |
| MCP client gets `404` | MCP is off, or no key has been issued — by design indistinguishable |
| Port `8080` already in use | Change `GRAPHRAG_HTTP_PORT` in `.env` |
| `wslc` not recognised | WSL older than 3.0.1: `wsl --update`, then `wsl --shutdown` (§2a) |
| `wslc` stack gone after a Windows restart | No restart policy with `wslc`: run `.\scripts\wslc.ps1` again |
| `wslc image pull` fails behind a proxy | `wslc` does not pick up the Windows proxy settings; pull from a network without a proxy, or load the images with `wslc image load -i <file.tar>` |
| A document is `REJECTED` | The relevance gate found none of the model's anchor classes; read the reason on the row. An admin can *Force* it |

Logs: `docker compose logs -f graphrag-api graphrag-web`. Application logs are also in
*Admin ▸ Logs*.

## 9. Security notes

- One published port; databases on the internal network only; Qdrant behind an API key;
  Neo4j password required.
- Accounts managed by the application, first-administrator bootstrap, session cookie
  `HttpOnly` / `SameSite=Lax` / `Secure`.
- MCP off by default, key hashed at rest, host allow-list.
- The product images are compiled and constant-hidden; they contain no customer data and no
  secret. Everything mutable is under `./data`, which you own.
- Chunks and extracted values are sent to the AI providers you configure. For sensitive
  corpora, configure an on-premises provider for all three slots: nothing then leaves your
  network.

## 9a. Licensing

Graph-RAG is **free to use and free of charge**. There is no paid tier, no seat limit, no
feature you need to unlock. A licence, if you get one, does not change what the product does —
it only tells Acceliance that you are running it.

- **Request a free-of-charge licence by e-mail at contact@acceliance.fr.** Acceliance wants to
  keep track of which customers use its free-of-use tools; that is the only reason to ask.
- The licence file you receive contains **nothing but your organisation's name** — no
  expiry, no seat count, no limitation of use of any kind.
- **Without a licence, ingestion is capped at 50 PDF documents.** Drop the `.lic` file
  Acceliance sends you at `./data/api/licence.lic` — no restart needed — and the cap lifts.
- Check the current state any time: `curl http://localhost:8080/api/licence` reports whether a
  licence is installed and for whom.

## 10. Layout of this repository

```
docker-compose.yaml          the stack (pull only, no build)
.env.example                 every variable, commented
scripts/up.sh · up.ps1       preflight, secrets, pull, start, wait
scripts/wslc.ps1             start / stop / update with WSL containers, no Docker (§2a)
scripts/backup.sh · .ps1     cold backup of ./data + .env
reverse-proxy/               nginx and Apache TLS front-door examples
keycloak/                    realm and start-up script of the bundled Keycloak (AUTH_MODE=keycloak)
schemas/                     JSON Schema for the model, ledger and prompt files — see schemas/README.md
model/                       enterprise architecture model + its Modelio project — see model/README.md
samples/source-docs/         2 architecture PDFs of a fictive enterprise (SAP and Salesforce blocks) — see samples/README.md
samples/src/                 Markdown sources of the PDFs and the script that builds them
samples/profiles/            enterprise-architect.md, the agent profile for this corpus
modelio/                     GraphRag_<version>.jmdac, the Modelio module of the GraphRag stereotypes (§3a)
data/                        created at first start, never committed
```

Specifications of the product live in the private application repository. Issues and
questions: open an issue on this repository.

## 11. Licence

Two licences apply, on purpose, to two different things:

| What | Licence | In short |
|---|---|---|
| The files of this repository: Compose file, `.env.example`, scripts, reverse-proxy examples, model, profiles | [Apache License 2.0](LICENSE) | Use, modify, redistribute freely, including in your own deployment tooling |
| The product images `acceliance/graphrag-api` and `acceliance/graphrag-web` | [Acceliance Graph-RAG Image Licence](LICENSE-IMAGES.md) | Free of charge to pull, mirror privately and run, for internal or commercial use; no reverse-engineering, no redistribution, no derivative images. Your data under `./data` is yours |
| Neo4j Community, Qdrant and the open-source components inside the images | Their own licences (GPL v3, Apache 2.0, …) | Unchanged by either licence above |

A free `.lic` licence file (see *Licensing*, §9a) is provided upon asking by e-mail at
contact@acceliance.fr. Without it, ingestion is limited to 50 PDF documents; installing the
free licence unlocks the limit.
