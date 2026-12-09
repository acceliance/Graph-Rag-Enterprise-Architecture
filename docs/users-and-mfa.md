# Users and MFA

How people get access to Graph-RAG and how multi-factor authentication (MFA) is handled with
each sign-in mode (`AUTH_MODE` in `.env`). Setting the modes up: [DEPLOY.md](../DEPLOY.md), *Signing in with your
organisation*.

## Two places, two jobs

| | Identity provider (Keycloak, Microsoft, Google) | Graph-RAG, *Administration ▸ Accounts* |
|---|---|---|
| Answers | *Who is this person?* Password, MFA, locking | *What may they do?* Role (admin, contributor, analyst), active or not |
| Matched by | E-mail address | The same e-mail address |

Someone needs both: an account at the provider and an active account in *Administration ▸
Accounts* with the same e-mail. Someone the provider lets in without a Graph-RAG account sees
"account not provisioned". On an empty account store, the first person to sign in becomes
administrator.

In `standalone` mode (no provider) Graph-RAG does both: *Administration ▸ Accounts* creates the
account and its password, *Administration ▸ MFA* makes MFA mandatory, and each person sets it up
in *My security* (click your name).

## Adding and removing people

| | Keycloak | Microsoft (`office365`, `azure`) | Google (`google`) |
|---|---|---|---|
| Add | Keycloak console ▸ realm *graphrag* ▸ *Users* ▸ *Add user* (e-mail, *Email verified*), then *Credentials ▸ Set password* (temporary), **and** *Administration ▸ Accounts* | The person already exists in your Entra ID tenant: add them in *Administration ▸ Accounts* | The person already exists in Google Workspace: add them in *Administration ▸ Accounts* |
| Remove | Keycloak ▸ *Users* ▸ disable or delete, and deactivate in *Administration ▸ Accounts* | Deactivate in *Administration ▸ Accounts* (or block in Entra ID) | Deactivate in *Administration ▸ Accounts* (or suspend in Google) |
| Forgotten password | Keycloak ▸ *Users* ▸ *Credentials* ▸ *Reset password* | Your Microsoft 365 administrator | Your Google Workspace administrator |

**The Keycloak console** is only served on the server itself, on
`http://127.0.0.1:<KEYCLOAK_ADMIN_PORT>/auth/admin` (port `8180` by default). Sign in with the
Keycloak administrator account (`KEYCLOAK_ADMIN`), not your own account.
*Administration ▸ Users ▸ Open Keycloak* opens it on the realm's users.

### Opening the console from your workstation (SSH tunnel)

The console is never published on the public address: reach it through an SSH tunnel that
carries a port of your workstation to the same port on the server. With
`KEYCLOAK_ADMIN_PORT=8181` in the server's `.env`:

```bash
ssh -N -L 8181:127.0.0.1:8181 root@<your-server>
```

- `<your-server>`: the server's DNS name or IP address; `root` any account allowed to SSH in.
- `-N` opens the tunnel only (no remote shell): leave the window open while you work, close it
  with Ctrl+C.
- Then browse to `http://127.0.0.1:8181/auth/admin`, realm *graphrag* ▸ *Users*.
- **Use the same port on both sides.** Keycloak redirects the browser to
  `http://127.0.0.1:<KEYCLOAK_ADMIN_PORT>/auth`, so the local port must equal
  `KEYCLOAK_ADMIN_PORT` (with the default: `ssh -N -L 8180:127.0.0.1:8180 root@<your-server>`).
- **Local port already in use** (`bind [127.0.0.1]:8180: Permission denied` or `Address already
  in use`, typically a Graph-RAG with Keycloak running on your own machine): pick a free port
  for the server instead. In the server's `.env` set `KEYCLOAK_ADMIN_PORT=8181`, then
  `docker compose up -d keycloak graphrag-api`, and tunnel that port as above.
  On Windows, `Get-NetTCPConnection -LocalPort 8180` shows who holds the port.

## MFA

Graph-RAG never asks for the code itself when a provider signs people in: the provider does.

### Keycloak: decided in Graph-RAG, enforced by Keycloak

With `AUTH_MODE=keycloak` and `KEYCLOAK_SERVICE_SECRET` set, MFA is administered **in Graph-RAG**
and Keycloak applies it through its admin API (service account `graphrag-admin`, created by the
Keycloak start-up script). Keycloak keeps the people, their passwords and their authenticators;
Graph-RAG keeps the decisions:

| | Where | What Keycloak does |
|---|---|---|
| Mandatory for everyone | *Administration ▸ MFA* ▸ *Require MFA for every account* | Binds the *browser-mfa* flow (password, then a code); people without an authenticator set one up at their next sign-in. Unticked: back to the *browser* flow, and MFA is removed from the accounts for which it is not otherwise required or chosen |
| Mandatory for some roles | *Administration ▸ MFA* ▸ *Require MFA for these roles* | Required action *Configure OTP* on those accounts (set-up at the next sign-in); the *browser* flow then asks them for their code |
| Mandatory for one person | *Administration ▸ MFA* ▸ *Force for this account* | Same; the person cannot turn it off |
| A person turns it on or off | *My security* ▸ *Turn on MFA* / *Turn off MFA* (refused while an administrator requires it) | On: set-up at the next sign-in (a link signs them out so that it happens now). Off: their authenticators are deleted |
| New phone | *My security* ▸ *Change device* | Authenticators deleted, a new one set up at the next sign-in |
| Lost phone (administrator) | *Administration ▸ MFA* ▸ *Reset* | Same, for that account |

- If Keycloak refuses (unreachable, or the *browser-mfa* flow missing), *Require MFA for every
  account* is not saved and an error says so.
- Graph-RAG reads only "an authenticator is set up" from Keycloak. MFA changes made in the
  Keycloak console on accounts known to Graph-RAG (a required action removed, an authenticator
  added or deleted, another browser flow bound) are undone within 5 minutes. Keycloak accounts
  without a Graph-RAG account, and deactivated accounts, are left alone.
- **Upgrading** a deployment that used `KEYCLOAK_MFA` (removed): set `KEYCLOAK_SERVICE_SECRET`
  (`scripts/up.ps1` / `up.sh` generate it) and `KEYCLOAK_ADMIN_PASSWORD` for one start so that
  the service account is created, then empty the password again. On its first contact Graph-RAG
  takes the existing state over: a realm bound to *browser-mfa* becomes *Require MFA for every
  account*, and everyone who already has an authenticator keeps MFA as their own choice.
- Without `KEYCLOAK_SERVICE_SECRET`, MFA stays managed in Keycloak as before: each person on
  their Keycloak account page (*My security ▸ Manage my authenticator*), the administrator in
  the console (*Authentication ▸ Flows*, *Users ▸ Credentials*).

### Setting `KEYCLOAK_SERVICE_SECRET`

The secret of the Keycloak service account `graphrag-admin`, which Graph-RAG (API) uses to apply
MFA decisions through Keycloak's admin API. It is known only to `.env`, the API and Keycloak:
protect it like the other secrets (the account can change the realm's sign-in flow).

| | |
|---|---|
| New installation | `scripts/up.ps1` / `up.sh` generate it in `.env` with the other secrets. Nothing to do |
| Existing installation (upgrade) | 1. Add it to `.env`: `KEYCLOAK_SERVICE_SECRET=<random>`, e.g. `python -c "import secrets;print(secrets.token_urlsafe(32))"` or `openssl rand -hex 32`.<br>2. Set `KEYCLOAK_ADMIN_PASSWORD` (the master realm administrator's password) for **this one start**: Keycloak's start-up script needs it to create the account.<br>3. `docker compose up -d keycloak graphrag-api` (or `scripts/up.sh`).<br>4. Empty `KEYCLOAK_ADMIN_PASSWORD` again |
| Changing it | Same as an upgrade: the script realigns the account's secret on every start where `KEYCLOAK_ADMIN_PASSWORD` is set (`.env` is authoritative); restart the API too |

**Check.** The Keycloak log shows
`[graphrag] realm graphrag: service account graphrag-admin ready (MFA administered in Graph-RAG)`
(`docker logs graphrag-keycloak 2>&1 | grep '\[graphrag\]'`), and *Administration ▸ MFA* shows
*Require MFA for every account*, the roles and the per-account table.

**Troubleshooting**

- *Administration ▸ MFA* shows only a sentence saying MFA is handled by the identity provider, no
  switch: the API has no `KEYCLOAK_SERVICE_SECRET` (`docker exec graphrag-api printenv
  KEYCLOAK_SERVICE_SECRET` is empty). Set it in `.env` and run `docker compose up -d keycloak graphrag-api`.
- Keycloak log: `KEYCLOAK_SERVICE_SECRET empty - MFA stays managed in Keycloak`: same cause, on
  the Keycloak side.
- No `service account graphrag-admin ready` line: Keycloak started without `KEYCLOAK_ADMIN_PASSWORD`,
  so the account was not created (or not realigned). Set it for one start.
- API log `MFA: reconciliation with Keycloak failed (IDP_UNAVAILABLE)` once at start-up: the API
  was up before Keycloak; harmless, it retries every 5 minutes. Repeated: Keycloak unreachable
  from the API (`KEYCLOAK_URL`, default `http://graphrag-keycloak:8080/auth`) or the secret differs
  from Keycloak's (restart Keycloak with `KEYCLOAK_ADMIN_PASSWORD` to realign it).

### Microsoft and Google

| | Microsoft Entra ID | Google Workspace |
|---|---|---|
| Default | Your tenant's rules | Your domain's rules |
| Make it mandatory for everyone | entra.microsoft.com ▸ *Protection ▸ Conditional Access*: a policy *Require multifactor authentication* for all users (Entra ID P1), or *Security defaults* (free, all or nothing) | admin.google.com ▸ *Security ▸ 2-Step Verification* ▸ *Enforcement: On* |
| Make it optional | Exclude users or groups in the policy, or turn it off | *Enforcement: Off* (people may still turn it on) |
| Exempt one person | Conditional Access ▸ *Exclude* | Put them in an organisational unit or group where it is not enforced |
| A person sets up or replaces their authenticator | *My security ▸ Manage my authenticator* (opens mysignins.microsoft.com/security-info) | *My security ▸ Manage my authenticator* (opens myaccount.google.com, *2-Step Verification*) |
| Lost phone (administrator) | Entra admin center ▸ *Users* ▸ (person) ▸ *Authentication methods* ▸ *Require re-register multifactor authentication* | Admin console ▸ *Users* ▸ (person) ▸ *Security* ▸ *Get backup verification codes* |

Changes apply at the next sign-in: people already signed in keep their session (12 h at most).

## Good to know

- **Authenticator apps**: Microsoft Authenticator, Google Authenticator, FreeOTP or any TOTP app
  work with Keycloak and with Graph-RAG's own MFA (`standalone`).
- **MCP clients** (Claude, VS Code…) that connect with OAuth sign in through the same provider,
  so the same MFA rules apply. **API keys** never go through a sign-in page: keep them for
  machines and revoke unused ones in *Administration ▸ API keys*.
- **Keycloak in front of Microsoft or Google** (Keycloak *Identity providers*) is possible, to
  mix company accounts with local ones. MFA then comes from Microsoft or Google, Keycloak, or
  both (asked twice): unless you need local accounts, use `office365` or `google` directly.
