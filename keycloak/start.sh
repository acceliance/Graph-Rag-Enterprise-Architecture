#!/bin/bash
# Graph-RAG - Keycloak start-up (mounted read-only, run as the entrypoint).
#
#  - Without KC_BOOTSTRAP_ADMIN_PASSWORD (every start after the first one),
#    Keycloak refuses a bootstrap user name alone: both are dropped.
#  - With it, once Keycloak answers:
#     * the master realm's sign-in is moved to the admin address
#       (KC_HOSTNAME_ADMIN, 127.0.0.1 only): otherwise the administrator would
#       sign in on the PUBLIC address (KC_HOSTNAME), where the edge refuses
#       /auth/realms/master. Repeated while the password is set.
#     * MFA administered in Graph-RAG, enforced by Keycloak (DFS §18.1,
#       Specifications/functional-specification-graph-rag.md): the
#       "browser-mfa" flow - password, then an
#       authenticator code, set up at the first sign-in by whoever has none -
#       is created when missing, WITHOUT being bound. The application binds it
#       as the browser flow (Admin ▸ MFA ▸ "Require MFA for everyone") or goes
#       back to the built-in "browser" flow (a code only from people who set
#       up an authenticator). Per-person MFA (My security, Admin ▸ MFA) goes
#       through the application as well.
#     * Service account of the application (confidential client
#       graphrag-admin, secret GRAPHRAG_KEYCLOAK_SERVICE_SECRET): realm-management
#       roles view-users, manage-users, view-realm, manage-realm (to bind the
#       browser flow). Created when missing; its secret is realigned on the
#       variable at every such start (the variable is authoritative). Empty:
#       nothing is created and MFA stays managed in Keycloak (each person on
#       their Keycloak account page).
#     * No second sign-in to set up or delete an authenticator from the account
#       page (My security ▸ Manage my authenticator): Keycloak asks for one when
#       the last sign-in is older than 5 minutes; CONFIGURE_TOTP and
#       delete_credential accept GRAPHRAG_KEYCLOAK_AIA_MAX_AGE seconds instead
#       (default 43200 = the 12 h Graph-RAG session). Once per realm as well
#       (realm attribute graphragAiaMaxAge).
#     * The MCP client (graphrag-mcp) gets the redirect URIs of
#       GRAPHRAG_KEYCLOAK_MCP_REDIRECT_URIS (default: ChatGPT's callback) it
#       lacks - realms imported before they were added to realm-graphrag.json.
#       Repeated while the password is set; only adds, never removes.
#     * Dynamic client registration (RFC 7591) for MCP clients that insist on
#       it (ChatGPT), when GRAPHRAG_KEYCLOAK_DCR_TRUSTED_HOSTS is set (e.g.
#       "chatgpt.com"): Keycloak's anonymous "Trusted Hosts" policy then accepts
#       a registration from anywhere, but ONLY for clients whose redirect URIs
#       are on those hosts ("*": any host). The realm default scope graphrag-api-audience puts
#       aud=graphrag-api in their tokens (the API requires it). Applied at every
#       start while the password is set: the variable is authoritative. Empty
#       (the default): the policy is left as it is (Keycloak: registration refused).
#    All of it is stored in Keycloak's database, so it survives restarts.
set -u

KCADM=/opt/keycloak/bin/kcadm.sh
REALM=graphrag
FLOW=browser-mfa
FORMS=browser-mfa-forms
MCP_CLIENT=graphrag-mcp
SERVICE_CLIENT=graphrag-admin
# Callbacks of MCP clients added since the realm file was first imported
# (overridden by GRAPHRAG_KEYCLOAK_MCP_REDIRECT_URIS, space-separated).
MCP_REDIRECT_URIS="https://chatgpt.com/connector_platform_oauth_redirect"
AUDIENCE_SCOPE=graphrag-api-audience
API_AUDIENCE=graphrag-api

# Adds an execution (authenticator) to a flow; prints nothing.
add_execution() { "$KCADM" create "authentication/flows/$1/executions/execution" -r "$REALM" --config "$cfg" -s "provider=$2" >/dev/null 2>&1; }

# Sets the requirement of every execution of $FLOW whose line (id,name,...) matches $1.
set_requirement() {
  local line id prio
  "$KCADM" get "authentication/flows/$FLOW/executions" -r "$REALM" --config "$cfg" \
    --format csv --noquotes --fields id,displayName,providerId,priority | grep -E "$1" | while IFS= read -r line; do
    id=$(echo "$line" | cut -d, -f1)
    prio=$(echo "$line" | cut -d, -f4)
    "$KCADM" update "authentication/flows/$FLOW/executions" -r "$REALM" --config "$cfg" \
      -b "{\"id\":\"$id\",\"requirement\":\"$2\",\"priority\":${prio:-0}}" >/dev/null
  done
}

# Creates the $FLOW flow when missing (not bound: the application picks the browser flow).
ensure_mfa_flow() {
  if "$KCADM" get "authentication/flows" -r "$REALM" --config "$cfg" --fields alias --format csv --noquotes | grep -qx "$FLOW"; then
    return 0
  fi
  "$KCADM" create authentication/flows -r "$REALM" --config "$cfg" -s "alias=$FLOW" -s providerId=basic-flow     -s topLevel=true -s builtIn=false -s "description=Graph-RAG: password, then an authenticator code for everyone" >/dev/null 2>&1 || return 1
  add_execution "$FLOW" auth-cookie || return 1
  add_execution "$FLOW" identity-provider-redirector || return 1
  "$KCADM" create "authentication/flows/$FLOW/executions/flow" -r "$REALM" --config "$cfg"     -s "alias=$FORMS" -s type=basic-flow -s provider=registration-page-form     -s "description=Username, password and authenticator code" >/dev/null 2>&1 || return 1
  add_execution "$FORMS" auth-username-password-form || return 1
  add_execution "$FORMS" auth-otp-form || return 1
  set_requirement ',auth-cookie,|,identity-provider-redirector,|^[^,]*,'"$FORMS"',' ALTERNATIVE
  set_requirement ',auth-username-password-form,|,auth-otp-form,' REQUIRED
}

# Service account of the application ($SERVICE_CLIENT, secret $1): created when
# missing, secret realigned, user and realm administration roles (per-person MFA,
# browser flow).
ensure_service_client() {
  local id
  id=$("$KCADM" get clients -r "$REALM" --config "$cfg" -q "clientId=$SERVICE_CLIENT"     --fields id --format csv --noquotes 2>/dev/null | head -n 1)
  if [ -z "$id" ]; then
    "$KCADM" create clients -r "$REALM" --config "$cfg" -b "{
      \"clientId\": \"$SERVICE_CLIENT\", \"name\": \"Graph-RAG - service account\",
      \"description\": \"Graph-RAG API: per-person MFA and MFA for everyone, decided in the application.\",
      \"enabled\": true, \"protocol\": \"openid-connect\", \"publicClient\": false,
      \"clientAuthenticatorType\": \"client-secret\", \"secret\": \"$1\",
      \"standardFlowEnabled\": false, \"implicitFlowEnabled\": false, \"directAccessGrantsEnabled\": false,
      \"serviceAccountsEnabled\": true}" >/dev/null 2>&1 || return 1
  else
    "$KCADM" update "clients/$id" -r "$REALM" --config "$cfg" -s "secret=$1" -s serviceAccountsEnabled=true >/dev/null 2>&1 || return 1
  fi
  "$KCADM" add-roles -r "$REALM" --config "$cfg" --uusername "service-account-$SERVICE_CLIENT"     --cclientid realm-management --rolename view-users --rolename manage-users     --rolename view-realm --rolename manage-realm >/dev/null 2>&1
}

# Account page actions (set up / delete an authenticator) without a fresh sign-in
# for $1 seconds; once per realm.
set_aia_max_age() {
  local action
  if "$KCADM" get "realms/$REALM" --config "$cfg" 2>/dev/null | grep -q '"graphragAiaMaxAge"'; then
    return 0
  fi
  for action in CONFIGURE_TOTP delete_credential; do
    "$KCADM" update "authentication/required-actions/$action/config" -r "$REALM" --config "$cfg"       -b "{\"config\":{\"max_auth_age\":\"$1\"}}" >/dev/null 2>&1 || return 1
  done
  "$KCADM" update "realms/$REALM" --config "$cfg" -s "attributes.graphragAiaMaxAge=$1" >/dev/null 2>&1
}

# Adds each redirect URI of $1 (space-separated) missing from the MCP client
# (realm-graphrag.json is imported only when the realm is created: realms made
# earlier never get the URIs added to the file since). Only adds: URIs an
# administrator put there are kept. Prints the URIs added.
ensure_mcp_redirect_uris() {
  local id current uri missing="" list
  id=$("$KCADM" get clients -r "$REALM" --config "$cfg" -q "clientId=$MCP_CLIENT" \
    --fields id --format csv --noquotes 2>/dev/null | head -n 1)
  [ -n "$id" ] || return 1
  set -f   # URIs like http://localhost/* are not file patterns (run in $(...): no leak)
  # {"redirectUris":["a","b"]} -> "a","b" (no jq in the Keycloak image)
  current=$("$KCADM" get "clients/$id" -r "$REALM" --config "$cfg" --fields redirectUris 2>/dev/null \
    | tr -d '\n' | sed -e 's/^[^[]*\[//' -e 's/\][^]]*$//' -e 's/^ *//' -e 's/ *$//')
  for uri in $1; do
    case "$current" in *"\"$uri\""*) continue ;; esac
    missing="$missing $uri"
    current="${current:+$current, }\"$uri\""
  done
  [ -n "$missing" ] || return 0
  "$KCADM" update "clients/$id" -r "$REALM" --config "$cfg" -b "{\"redirectUris\":[$current]}" >/dev/null 2>&1 || return 1
  echo "$missing"
}

# Realm default client scope adding aud=graphrag-api to the access tokens of
# every client created from now on (dynamically registered ones included).
# Existing clients are unchanged (graphrag-mcp has its own audience mapper).
ensure_audience_scope() {
  local id
  id=$("$KCADM" get client-scopes -r "$REALM" --config "$cfg" --fields id,name --format csv --noquotes 2>/dev/null \
    | grep ",$AUDIENCE_SCOPE\$" | cut -d, -f1 | head -n 1)
  if [ -z "$id" ]; then
    id=$("$KCADM" create client-scopes -r "$REALM" --config "$cfg" -i -b "{
      \"name\": \"$AUDIENCE_SCOPE\", \"protocol\": \"openid-connect\",
      \"description\": \"Graph-RAG: aud=$API_AUDIENCE in access tokens (MCP / A2A / API)\",
      \"attributes\": {\"include.in.token.scope\": \"false\", \"display.on.consent.screen\": \"false\"},
      \"protocolMappers\": [{\"name\": \"audience $API_AUDIENCE\", \"protocol\": \"openid-connect\",
        \"protocolMapper\": \"oidc-audience-mapper\", \"consentRequired\": false,
        \"config\": {\"included.custom.audience\": \"$API_AUDIENCE\", \"access.token.claim\": \"true\",
                     \"id.token.claim\": \"false\", \"introspection.token.claim\": \"true\"}}]}" 2>/dev/null) || return 1
    [ -n "$id" ] || return 1
  fi
  # (already a default: Keycloak answers 409, nothing to do)
  if "$KCADM" get "realms/$REALM/default-default-client-scopes" --config "$cfg" --fields id --format csv --noquotes 2>/dev/null \
      | grep -qx "$id"; then
    return 0
  fi
  "$KCADM" update "default-default-client-scopes/$id" -r "$REALM" --config "$cfg" >/dev/null 2>&1
}

# Anonymous registration policy "Trusted Hosts": requests from any address, but
# only for clients whose URIs are on the hosts of $1 (space- or comma-separated).
# "*": any host - Keycloak refuses a Trusted Hosts policy that checks nothing, so
# the policy is removed (the other anonymous policies - consent, max clients,
# scopes - still apply), and created again when a host list is set later.
set_dcr_trusted_hosts() {
  local id hosts="" h parent
  id=$("$KCADM" get components -r "$REALM" --config "$cfg" \
    -q type=org.keycloak.services.clientregistration.policy.ClientRegistrationPolicy \
    --fields id,name,subType --format csv --noquotes 2>/dev/null | grep ',Trusted Hosts,anonymous$' | cut -d, -f1 | head -n 1)
  if [ "$1" = "*" ]; then
    [ -z "$id" ] || "$KCADM" delete "components/$id" -r "$REALM" --config "$cfg" >/dev/null 2>&1
    return
  fi
  set -f
  for h in $(echo "$1" | tr ',' ' '); do hosts="${hosts:+$hosts,}\"$h\""; done
  set +f
  if [ -z "$id" ]; then
    parent=$("$KCADM" get "realms/$REALM" --config "$cfg" --fields id --format csv --noquotes 2>/dev/null | head -n 1)
    [ -n "$parent" ] || return 1
    "$KCADM" create components -r "$REALM" --config "$cfg" -b "{\"name\": \"Trusted Hosts\",
      \"providerId\": \"trusted-hosts\", \"subType\": \"anonymous\", \"parentId\": \"$parent\",
      \"providerType\": \"org.keycloak.services.clientregistration.policy.ClientRegistrationPolicy\",
      \"config\": {\"trusted-hosts\": [$hosts], \"host-sending-registration-request-must-match\": [\"false\"],
                 \"client-uris-must-match\": [\"true\"]}}" >/dev/null 2>&1
    return
  fi
  "$KCADM" update "components/$id" -r "$REALM" --config "$cfg" \
    -s "config.\"trusted-hosts\"=[$hosts]" \
    -s 'config."host-sending-registration-request-must-match"=["false"]' \
    -s 'config."client-uris-must-match"=["true"]' >/dev/null 2>&1
}

if [ -z "${KC_BOOTSTRAP_ADMIN_PASSWORD:-}" ]; then
  unset KC_BOOTSTRAP_ADMIN_USERNAME KC_BOOTSTRAP_ADMIN_PASSWORD
else
  (
    cfg=/tmp/kcadm-graphrag.config
    kc_login() {
      "$KCADM" config credentials --config "$cfg" --server http://127.0.0.1:8080/auth \
        --realm master --user "$KC_BOOTSTRAP_ADMIN_USERNAME" --password "$KC_BOOTSTRAP_ADMIN_PASSWORD" >/dev/null 2>&1
    }
    for _ in $(seq 1 120); do
      kc_login && break
      sleep 5
    done
    if [ -n "${KC_HOSTNAME_ADMIN:-}" ]; then
      if "$KCADM" update realms/master --config "$cfg" -s "attributes.frontendUrl=${KC_HOSTNAME_ADMIN}" >/dev/null 2>&1; then
        echo "[graphrag] master realm sign-in kept on ${KC_HOSTNAME_ADMIN}"
        # The new frontend URL changes the master realm's issuer: the token above
        # is now refused (401). Sign in again before the realm steps below.
        kc_login || echo "[graphrag] WARNING: could not sign in again after setting the frontend URL" >&2
      else
        echo "[graphrag] WARNING: could not set the master realm frontend URL to ${KC_HOSTNAME_ADMIN}" >&2
      fi
    fi
    if ensure_mfa_flow; then
      echo "[graphrag] realm $REALM: flow $FLOW available (MFA for everyone, switched on from Graph-RAG)"
    else
      echo "[graphrag] WARNING: could not create the $FLOW flow in realm $REALM" >&2
    fi
    if [ -n "${GRAPHRAG_KEYCLOAK_SERVICE_SECRET:-}" ]; then
      if ensure_service_client "$GRAPHRAG_KEYCLOAK_SERVICE_SECRET"; then
        echo "[graphrag] realm $REALM: service account $SERVICE_CLIENT ready (MFA administered in Graph-RAG)"
      else
        echo "[graphrag] WARNING: could not set up the service account $SERVICE_CLIENT in realm $REALM" >&2
      fi
    else
      echo "[graphrag] realm $REALM: KEYCLOAK_SERVICE_SECRET empty - MFA stays managed in Keycloak" >&2
    fi
    if set_aia_max_age "${GRAPHRAG_KEYCLOAK_AIA_MAX_AGE:-43200}"; then
      echo "[graphrag] realm $REALM: authenticator set-up from the account page without a new sign-in (${GRAPHRAG_KEYCLOAK_AIA_MAX_AGE:-43200} s)"
    else
      echo "[graphrag] WARNING: could not set max_auth_age on realm $REALM" >&2
    fi
    if added=$(ensure_mcp_redirect_uris "${GRAPHRAG_KEYCLOAK_MCP_REDIRECT_URIS:-$MCP_REDIRECT_URIS}"); then
      if [ -n "$added" ]; then
        echo "[graphrag] realm $REALM: client $MCP_CLIENT accepts the redirect URI(s)$added"
      fi
    else
      echo "[graphrag] WARNING: could not add the redirect URIs of client $MCP_CLIENT in realm $REALM" >&2
    fi
    if [ -n "${GRAPHRAG_KEYCLOAK_DCR_TRUSTED_HOSTS:-}" ]; then
      if ensure_audience_scope && set_dcr_trusted_hosts "$GRAPHRAG_KEYCLOAK_DCR_TRUSTED_HOSTS"; then
        echo "[graphrag] realm $REALM: dynamic client registration for redirect URIs on: $GRAPHRAG_KEYCLOAK_DCR_TRUSTED_HOSTS (tokens carry aud=$API_AUDIENCE)"
      else
        echo "[graphrag] WARNING: could not set up dynamic client registration in realm $REALM" >&2
      fi
    fi
    rm -f "$cfg"
  ) &
fi

exec /opt/keycloak/bin/kc.sh "$@"
