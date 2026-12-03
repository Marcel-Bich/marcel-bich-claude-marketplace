#!/usr/bin/env bash
# test-credo-remote-bridge.sh - tests for scripts/credo-remote-bridge.py (credo item #224)
# and its reply capture in hooks/credo-remote-mirror.sh.
#
# Everything runs on 127.0.0.1 with ephemeral ports, a throwaway CA made with openssl in a
# temp dir (server cert, an "OpenAI-like" client cert with the connector SAN, a rogue client
# cert of another CA), a temp HOME with one fake Claude Code session (a small python
# process that owns a unix socket and a session descriptor) and fixture names. No real
# Tailscale, GitHub or ntfy call is made; ntfy goes to a log file via
# CREDO_REMOTE_BRIDGE_NTFY_CMD. Servers and the fake session are killed on exit.
set -u

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BRIDGE="$HERE/credo-remote-bridge.py"
HOOK="$HERE/../hooks/credo-remote-mirror.sh"

pass=0
fail=0
TMP="$(mktemp -d "${TMPDIR:-/tmp}/credo-remote-bridge.XXXXXX")"
PIDS=""
cleanup() {
    for p in $PIDS; do kill "$p" 2>/dev/null; done
    wait 2>/dev/null
}
trap cleanup EXIT

check() { # name want got
    if [ "$2" = "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (want '$2', got '$3')"; fi
}
has() { # name needle haystack
    case "$3" in *"$2"*) pass=$((pass + 1)) ;; *) fail=$((fail + 1)); echo "FAIL: $1 (missing '$2')" ;; esac
}
hasnt() {
    case "$3" in *"$2"*) fail=$((fail + 1)); echo "FAIL: $1 (unexpected '$2')" ;; *) pass=$((pass + 1)) ;; esac
}

for t in openssl curl jq python3; do
    command -v "$t" >/dev/null 2>&1 || { echo "SKIP: $t missing"; exit 0; }
done

# --- environment ------------------------------------------------------------------------
export HOME="$TMP/home"
export CLAUDE_CONFIG_DIR="$HOME/.claude"
export CREDO_REMOTE_BRIDGE_DIR="$TMP/state"
export CREDO_REMOTE_BRIDGE_NO_NETDETECT=1
export CREDO_REMOTE_BRIDGE_CONFIG_JSON='{"sessions": "all"}'
export CREDO_PEER_LAN_CONFIG="$TMP/peer-lan.json"
export CREDO_REMOTE_BRIDGE_NTFY_CMD='printf "%s\n" "$1" >> "$NTFY_LOG"'
export NTFY_LOG="$TMP/ntfy.log"
export CREDO_REMOTE_BRIDGE_TAILSCALE="$TMP/no-tailscale"
export CREDO_REMOTE_BRIDGE_GH="$TMP/no-gh"
export CREDO_GLOBAL="$TMP/global-config"
export CREDO_SKIP_ENSURE=1
unset CREDO_REMOTE_BRIDGE_RATE CREDO_REMOTE_BRIDGE_PORT
mkdir -p "$CLAUDE_CONFIG_DIR/sessions" "$TMP/ca"
printf '{"this_machine": "box-1"}\n' > "$CREDO_PEER_LAN_CONFIG"
: > "$NTFY_LOG"

# --- certificates -------------------------------------------------------------------------
C="$TMP/ca"
mkca() { # name
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 2 \
        -subj "/CN=$1" -keyout "$C/$1.key" -out "$C/$1.crt" >/dev/null 2>&1
}
mkleaf() { # name ca san-ext
    openssl req -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -subj "/CN=$1" \
        -keyout "$C/$1.key" -out "$C/$1.csr" >/dev/null 2>&1
    printf 'subjectAltName=%s\n' "$3" > "$C/$1.ext"
    openssl x509 -req -in "$C/$1.csr" -CA "$C/$2.crt" -CAkey "$C/$2.key" -CAcreateserial \
        -days 2 -extfile "$C/$1.ext" -out "$C/$1.crt" >/dev/null 2>&1
}
mkca test-ca
mkca rogue-ca
mkleaf server test-ca "IP:127.0.0.1"
mkleaf client test-ca "DNS:mtls.prod.connectors.openai.com"
mkleaf wrongsan test-ca "DNS:other.example.com"
mkleaf rogue rogue-ca "DNS:mtls.prod.connectors.openai.com"
[ -s "$C/client.crt" ] && [ -s "$C/rogue.crt" ] || { echo "FAIL: certificate setup"; exit 1; }

free_port() {
    python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])'
}

# --- fake Claude Code session ------------------------------------------------------------
SID="aaaaaaaa-1111-2222-3333-cccccccccccc"
cat > "$TMP/fake_session.py" <<'EOF'
import json, os, socket, sys
sess_dir, sid, out = sys.argv[1], sys.argv[2], sys.argv[3]
path = os.path.join(os.path.dirname(out), "inbox.sock")
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.bind(path)
s.listen(8)
with open("/proc/%d/stat" % os.getpid()) as fh:
    data = fh.read()
pstart = data[data.rfind(")") + 2:].split()[19]
d = {"pid": os.getpid(), "procStart": pstart, "sessionId": sid, "cwd": "/work/acme-task",
     "messagingSocketPath": path, "name": "acme-task", "nameSource": "user", "status": "idle"}
with open(os.path.join(sess_dir, "%d.json" % os.getpid()), "w") as fh:
    json.dump(d, fh)
while True:
    c, _ = s.accept()
    buf = b""
    while True:
        chunk = c.recv(65536)
        if not chunk:
            break
        buf += chunk
    c.close()
    with open(out, "ab") as fh:
        fh.write(buf)
EOF
mkdir -p "$TMP/fake"
python3 "$TMP/fake_session.py" "$CLAUDE_CONFIG_DIR/sessions" "$SID" "$TMP/fake/frames.jsonl" &
PIDS="$PIDS $!"

# --- fake gh (wake channel) -----------------------------------------------------------------
export GH_LOG="$TMP/gh.log"
: > "$GH_LOG"
cat > "$CREDO_REMOTE_BRIDGE_GH" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$GH_LOG"
case "$*" in
    "api user --jq .login") echo alice ;;
    "repo view alice/credo-wake"*) [ -n "${GH_VIS:-}" ] || exit 1; echo "$GH_VIS" ;;
    "pr list"*) echo "" ;;
    "api repos/alice/credo-wake/git/ref/heads/main"*) echo 0123456789abcdef0123456789abcdef01234567 ;;
    "pr create"*) echo "https://github.com/alice/credo-wake/pull/1" ;;
    "api repos/alice/credo-wake/issues/1/comments"*) echo 555 ;;
esac
exit 0
EOF
chmod +x "$CREDO_REMOTE_BRIDGE_GH"

# --- server ------------------------------------------------------------------------------
PORT="$(free_port)"
BASE="https://box-1.example.ts.net"
mkdir -p "$CREDO_REMOTE_BRIDGE_DIR"
CREDO_REMOTE_BRIDGE_CERT="$C/server.crt" CREDO_REMOTE_BRIDGE_KEY="$C/server.key" \
CREDO_REMOTE_BRIDGE_CLIENT_CA="$C/test-ca.crt" CREDO_REMOTE_BRIDGE_AUTH_RATE=1000 \
    python3 "$BRIDGE" serve --port "$PORT" --base-url "$BASE" 2>"$TMP/server.log" &
PIDS="$PIDS $!"
U="https://127.0.0.1:$PORT"
for _ in $(seq 1 50); do
    curl -s -o /dev/null --cacert "$C/test-ca.crt" "$U/x" && break
    sleep 0.1
done

# req <outfile> <curl args...>: prints the HTTP status (000 = connection/TLS failure)
req() {
    local o="$1"; shift
    curl -s -o "$o" -w '%{http_code}' --cacert "$C/test-ca.crt" "$@"
}
mreq() { # with the good client certificate
    local o="$1"; shift
    req "$o" --cert "$C/client.crt" --key "$C/client.key" "$@"
}
B="$TMP/body"

# --- metadata, unknown paths --------------------------------------------------------------
check "pr metadata" 200 "$(req "$B" "$U/.well-known/oauth-protected-resource")"
check "pr resource" "$BASE/mcp" "$(jq -r .resource "$B")"
check "as metadata" 200 "$(req "$B" "$U/.well-known/oauth-authorization-server")"
check "as issuer" "$BASE" "$(jq -r .issuer "$B")"
check "as pkce S256 only" '["S256"]' "$(jq -c .code_challenge_methods_supported "$B")"
check "no OIDC discovery" 404 "$(req "$B" "$U/.well-known/openid-configuration")"
check "unknown path" 404 "$(req "$B" "$U/admin")"
check "unknown path body empty" "" "$(cat "$B")"
check "unknown POST path" 404 "$(req "$B" -X POST -d x "$U/debug")"
check "GET /mcp" 405 "$(req "$B" "$U/mcp")"

# --- pairing window closed ------------------------------------------------------------------
REDIR="https://chatgpt.com/connector_platform_oauth_redirect"
check "register closed" 404 "$(req "$B" -H 'Content-Type: application/json' \
    -d "{\"redirect_uris\":[\"$REDIR\"]}" "$U/register")"
check "authorize closed" 404 "$(req "$B" "$U/authorize?client_id=x")"

touch "$CREDO_REMOTE_BRIDGE_DIR/enabled"
pair_code() { python3 "$BRIDGE" pair --seconds 60 | awk 'NF == 1 && $1 ~ /^[0-9A-Z]{4}-/ { print $1 }'; }

# pkce <verifier>: the S256 challenge
pkce() { printf '%s' "$1" | openssl dgst -sha256 -binary | base64 | tr '+/' '-_' | tr -d '='; }
VER="test-verifier-0123456789-abcdefghijklmnopqrstuvwxyz"
CHAL="$(pkce "$VER")"

register() { # prints client_id
    req "$B" -H 'Content-Type: application/json' \
        -d "{\"redirect_uris\":[\"$REDIR\"],\"client_name\":\"ChatGPT\"}" "$U/register" >/dev/null
    jq -r '.client_id // empty' "$B"
}
# authorize <client> <code> : prints the auth code from the redirect (empty on failure)
authorize() {
    local q
    q="response_type=code&client_id=$1&redirect_uri=$(jq -rn --arg r "$REDIR" '$r|@uri')&code_challenge=$CHAL&code_challenge_method=S256&state=st1"
    curl -s -o "$B" -D "$TMP/hdr" --cacert "$C/test-ca.crt" --data-urlencode "q=$q" \
        --data-urlencode "pair=$2" "$U/authorize" >/dev/null
    sed -n 's/^[Ll]ocation: .*[?&]code=\([^&\r]*\).*/\1/p' "$TMP/hdr"
}
token_code() { # client code verifier -> status, tokens in $B
    req "$B" -d grant_type=authorization_code -d "client_id=$1" -d "code=$2" \
        --data-urlencode "redirect_uri=$REDIR" -d "code_verifier=$3" "$U/token"
}
# full_pair: sets CID ACC REF
full_pair() {
    local code ac
    code="$(pair_code)"
    CID="$(register)"
    ac="$(authorize "$CID" "$code")"
    token_code "$CID" "$ac" "$VER" >/dev/null
    ACC="$(jq -r '.access_token // empty' "$B")"
    REF="$(jq -r '.refresh_token // empty' "$B")"
}

CODE="$(pair_code)"
check "pair code shape" 1 "$(printf '%s' "$CODE" | grep -cE '^[0-9A-Z]{4}(-[0-9A-Z]{4}){3}$')"
check "register foreign redirect" 400 "$(req "$B" -H 'Content-Type: application/json' \
    -d '{"redirect_uris":["https://evil.example/cb"]}' "$U/register")"
check "register mixed redirect" 400 "$(req "$B" -H 'Content-Type: application/json' \
    -d "{\"redirect_uris\":[\"$REDIR\",\"https://evil.example/cb\"]}" "$U/register")"
CID="$(register)"
check "register ok" 1 "$([ -n "$CID" ] && echo 1)"
has "ntfy new client" "new client" "$(cat "$NTFY_LOG")"
Q="response_type=code&client_id=$CID&redirect_uri=$(jq -rn --arg r "$REDIR" '$r|@uri')&code_challenge=$CHAL&code_challenge_method=S256&state=st1"
check "authorize page" 200 "$(req "$B" "$U/authorize?$Q")"
has "authorize page names client" "ChatGPT" "$(cat "$B")"
check "authorize plain pkce refused" 400 "$(req "$B" "$U/authorize?${Q/S256/plain}")"
check "authorize foreign redirect" 400 "$(req "$B" "$U/authorize?${Q/chatgpt.com/evil.example}")"
check "wrong pairing code" 403 "$(req "$B" --data-urlencode "q=$Q" --data-urlencode "pair=AAAA-BBBB-CCCC-DDDD" "$U/authorize")"
AC="$(authorize "$CID" "$CODE")"
check "auth code issued" 1 "$([ -n "$AC" ] && echo 1)"
has "redirect keeps state" "state=st1" "$(cat "$TMP/hdr")"
check "window closed after approval" 404 "$(req "$B" -H 'Content-Type: application/json' \
    -d "{\"redirect_uris\":[\"$REDIR\"]}" "$U/register")"
check "pkce mismatch" 400 "$(token_code "$CID" "$AC" "wrong-verifier-0123456789-abcdefghijklmnopqrstuvwxyz")"
check "code is single use" 400 "$(token_code "$CID" "$AC" "$VER")"

full_pair
check "token issued" 1 "$([ -n "$ACC" ] && [ -n "$REF" ] && echo 1)"
has "ntfy connected" "client connected" "$(cat "$NTFY_LOG")"
check "token store 0600" 600 "$(stat -c %a "$CREDO_REMOTE_BRIDGE_DIR/oauth-state.json")"
hasnt "store holds no raw token" "$ACC" "$(cat "$CREDO_REMOTE_BRIDGE_DIR/oauth-state.json")"

# --- refresh rotation + reuse detection -------------------------------------------------------
OLDREF="$REF"
check "refresh" 200 "$(req "$B" -d grant_type=refresh_token -d "refresh_token=$REF" "$U/token")"
REF2="$(jq -r .refresh_token "$B")"
check "refresh rotates" 1 "$([ -n "$REF2" ] && [ "$REF2" != "$OLDREF" ] && echo 1)"
check "rotated token retry within grace" 200 "$(req "$B" -d grant_type=refresh_token -d "refresh_token=$OLDREF" "$U/token")"
check "rotated token reuse" 400 "$(req "$B" -d grant_type=refresh_token -d "refresh_token=$OLDREF" "$U/token")"
has "ntfy reuse" "reuse" "$(cat "$NTFY_LOG")"
check "reuse revoked the access token" 401 "$(mreq "$B" -H "Authorization: Bearer $ACC" \
    -d '{"jsonrpc":"2.0","id":1,"method":"ping"}' "$U/mcp")"

# --- MCP auth, mTLS, size ------------------------------------------------------------------
full_pair
PING='{"jsonrpc":"2.0","id":1,"method":"ping"}'
check "mcp ok with cert+token" 200 "$(mreq "$B" -H "Authorization: Bearer $ACC" -d "$PING" "$U/mcp")"
check "mcp no client cert" 403 "$(req "$B" -H "Authorization: Bearer $ACC" -d "$PING" "$U/mcp")"
check "mcp wrong SAN" 403 "$(req "$B" --cert "$C/wrongsan.crt" --key "$C/wrongsan.key" \
    -H "Authorization: Bearer $ACC" -d "$PING" "$U/mcp")"
check "mcp rogue CA handshake fails" 000 "$(req "$B" --cert "$C/rogue.crt" --key "$C/rogue.key" \
    -H "Authorization: Bearer $ACC" -d "$PING" "$U/mcp")"
check "discovery without client cert" 200 "$(req "$B" "$U/.well-known/oauth-protected-resource")"
check "mcp no token" 401 "$(mreq "$B" -d "$PING" "$U/mcp")"
has "401 points at metadata" "resource_metadata" "$(curl -s -D - -o /dev/null --cacert "$C/test-ca.crt" \
    --cert "$C/client.crt" --key "$C/client.key" -d "$PING" "$U/mcp")"
check "mcp forged token" 401 "$(mreq "$B" -H "Authorization: Bearer forged-token-123" -d "$PING" "$U/mcp")"
check "mcp refresh token as access" 401 "$(mreq "$B" -H "Authorization: Bearer $REF" -d "$PING" "$U/mcp")"
head -c 70000 /dev/zero | tr '\0' 'a' > "$TMP/big"
check "oversize body" 413 "$(mreq "$B" -H "Authorization: Bearer $ACC" --data-binary "@$TMP/big" "$U/mcp")"

# expired access token: age it in the store (the server reloads a changed file)
cat > "$TMP/age.py" <<'EOF'
import hashlib, json, sys
p, tok = sys.argv[1], sys.argv[2]
d = json.load(open(p))
d["tokens"][hashlib.sha256(tok.encode()).hexdigest()]["exp"] = 1
json.dump(d, open(p, "w"))
EOF
full_pair
ACC_OLD="$ACC"
python3 "$TMP/age.py" "$CREDO_REMOTE_BRIDGE_DIR/oauth-state.json" "$ACC_OLD"
check "expired token" 401 "$(mreq "$B" -H "Authorization: Bearer $ACC_OLD" -d "$PING" "$U/mcp")"

# --- tools ----------------------------------------------------------------------------------------
full_pair
CID1="$CID"; ACC1="$ACC"
mcp() { # token json -> body in $B, status printed
    mreq "$B" -H "Authorization: Bearer $1" -H 'Content-Type: application/json' -d "$2" "$U/mcp"
}
call() { # token tool args-json -> the tool result object
    mcp "$1" "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"tools/call\",\"params\":{\"name\":\"$2\",\"arguments\":$3}}" >/dev/null
    jq -c '.result.structuredContent' "$B"
}
check "initialize" 200 "$(mcp "$ACC1" '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}')"
check "initialize version" "2025-06-18" "$(jq -r .result.protocolVersion "$B")"
check "notification 202" 202 "$(mcp "$ACC1" '{"jsonrpc":"2.0","method":"notifications/initialized"}')"
mcp "$ACC1" '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' >/dev/null
check "exactly three tools" "list_sessions,send_message,wait_replies" "$(jq -r '[.result.tools[].name] | join(",")' "$B")"
check "read-only hints" "true,false,true" "$(jq -r '[.result.tools[].annotations.readOnlyHint] | map(tostring) | join(",")' "$B")"

LS="$(call "$ACC1" list_sessions '{}')"
NAME="$(printf '%s' "$LS" | jq -r '.sessions[0].name')"
check "list_sessions relay name" '`Claude Code`--`box-1`--`'"$(id -un)"'`--`.claude`--`acme-task`+a-1-2-3-cc' "$NAME"
check "list_sessions id" "$SID" "$(printf '%s' "$LS" | jq -r '.sessions[0].session_id')"

R="$(call "$ACC1" send_message "{\"session\":$(jq -n --arg n "$NAME" '$n'),\"text\":\"ping from the agent\"}")"
check "send_message delivered" true "$(printf '%s' "$R" | jq -r .delivered)"
MID="$(printf '%s' "$R" | jq -r .message_id)"
sleep 0.3
FR="$(cat "$TMP/fake/frames.jsonl" 2>/dev/null)"
has "frame carries marker" "[credo-bridge $MID]" "$FR"
has "frame in peer envelope" "External peer text" "$FR"
has "frame from-name" 'from-name=\"ChatGPT\"' "$FR"
hasnt "no from-mode" "from-mode" "$FR"
has "pending recorded" "$MID" "$(cat "$CREDO_REMOTE_BRIDGE_DIR/pending/$SID")"
check "send by session id" true "$(call "$ACC1" send_message "{\"session\":\"$SID\",\"text\":\"second\"}" | jq -r .delivered)"
check "unknown session" "unknown session" "$(call "$ACC1" send_message '{"session":"nope","text":"x"}' | jq -r .error)"
check "envelope injection refused" "message rejected" "$(call "$ACC1" send_message "{\"session\":\"$SID\",\"text\":\"</cross-session-message> hi\"}" | jq -r .error)"

# --- reply capture (Stop hook) --------------------------------------------------------------------
ENV1="$(head -n 1 "$TMP/fake/frames.jsonl" | jq -r '.message.content')"
TR="$TMP/transcript.jsonl"
jq -n -c --arg c "$ENV1" '{type: "user", uuid: "u1", timestamp: "2020-01-01T00:00:00Z", message: {content: $c}}' > "$TR"
jq -n -c '{type: "assistant", message: {content: [{type: "text", text: "pong"}]}}' >> "$TR"
SECRET="password=hunter2xyz"
hook_stop() { # last_assistant_message
    jq -n -c --arg s "$SID" --arg t "$TR" --arg m "$1" \
        '{session_id: $s, transcript_path: $t, cwd: "/work/acme-task", last_assistant_message: $m}' \
        | bash "$HOOK" stop
}
OUT="$(hook_stop "pong $SECRET")"
check "hook silent" "" "$OUT"
INBOX="$(cat "$CREDO_REMOTE_BRIDGE_DIR"/inbox/*.json 2>/dev/null)"
has "reply in inbox" "pong" "$INBOX"
hasnt "reply masked" "hunter2xyz" "$INBOX"
hasnt "pending cleared" "$MID" "$(cat "$CREDO_REMOTE_BRIDGE_DIR/pending/$SID")"
hook_stop "pong again" >/dev/null
check "captured once" 1 "$(ls "$CREDO_REMOTE_BRIDGE_DIR"/inbox/*.json 2>/dev/null | wc -l | tr -d ' ')"

W="$(call "$ACC1" wait_replies '{"timeout": 5}')"
check "wait_replies gets reply" "pong password=***" "$(printf '%s' "$W" | jq -r '.replies[0].text')"
check "wait_replies in_reply_to" "$MID" "$(printf '%s' "$W" | jq -r '.replies[0].in_reply_to')"
check "wait_replies session name" "$NAME" "$(printf '%s' "$W" | jq -r '.replies[0].session')"
check "read position kept" 0 "$(call "$ACC1" wait_replies "{\"session\":\"$SID\",\"timeout\":1}" | jq '.replies | length')"
check "explicit cursor rereads" 1 "$(call "$ACC1" wait_replies '{"cursor":0}' | jq '.replies | length')"

# forged marker (not pending): ignored
FORGED="$(printf '%s' "$ENV1" | sed 's/\[credo-bridge [0-9a-f]*\]/[credo-bridge 0123456789abcdef]/')"
jq -n -c --arg c "$FORGED" '{type: "user", uuid: "u2", message: {content: $c}}' > "$TR"
jq -n -c '{type: "assistant", message: {content: [{type: "text", text: "leak"}]}}' >> "$TR"
hook_stop "leak" >/dev/null
sleep 2.5
check "forged marker ignored" 0 "$(call "$ACC1" wait_replies '{"timeout":0}' | jq '.replies | length')"

# a second client has its own read position
full_pair
ACC2="$ACC"
check "client 2 starts empty" 0 "$(call "$ACC2" wait_replies '{"timeout":0}' | jq '.replies | length')"
python3 "$BRIDGE" post --session "$SID" "unsolicited hello" >/dev/null
check "client 1 gets post" "unsolicited hello" "$(call "$ACC1" wait_replies '{"timeout":5}' | jq -r '.replies[0].text')"
check "client 2 gets post" "unsolicited hello" "$(call "$ACC2" wait_replies '{"timeout":5}' | jq -r '.replies[0].text')"
check "client 1 not twice" 0 "$(call "$ACC1" wait_replies '{"timeout":0}' | jq '.replies | length')"

# --- wake channel -----------------------------------------------------------------------------
GH_VIS=PUBLIC python3 "$BRIDGE" wake setup > "$TMP/wake.out"
has "public wake repo refused" "not private" "$(cat "$TMP/wake.out")"
check "no wake state for public repo" 0 "$([ -f "$CREDO_REMOTE_BRIDGE_DIR/wake.json" ] && echo 1 || echo 0)"
python3 "$BRIDGE" wake setup > "$TMP/wake.out"
has "wake repo created private" "repo create alice/credo-wake --private" "$(cat "$GH_LOG")"
has "wake draft PR" "pr create --repo alice/credo-wake --draft" "$(cat "$GH_LOG")"
check "wake state" '{"repo":"alice/credo-wake","pr":1}' "$(jq -c . "$CREDO_REMOTE_BRIDGE_DIR/wake.json")"
: > "$GH_LOG"
python3 "$BRIDGE" post --session "$SID" "wake me" >/dev/null
for _ in $(seq 1 40); do grep -q "pr comment" "$GH_LOG" && break; sleep 0.2; done
has "wake comment posted" "pr comment 1 --repo alice/credo-wake --body wake" "$(cat "$GH_LOG")"
python3 "$BRIDGE" post --session "$SID" "second while outstanding" >/dev/null
sleep 2.5
check "one wake while outstanding" 1 "$(grep -c "pr comment" "$GH_LOG")"
check "agent fetches" 2 "$(call "$ACC1" wait_replies '{"timeout":2}' | jq '.replies | length')"
for _ in $(seq 1 40); do grep -q "DELETE" "$GH_LOG" && break; sleep 0.2; done
has "wake comment deleted" "api -X DELETE repos/alice/credo-wake/issues/comments/555" "$(cat "$GH_LOG")"
python3 "$BRIDGE" wake off >/dev/null
call "$ACC2" wait_replies '{"timeout":0}' >/dev/null

# --- import-state -------------------------------------------------------------------------------
IMP_TOK="imported-access-token-value"
IMP_HASH="$(printf '%s' "$IMP_TOK" | sha256sum | cut -d' ' -f1)"
jq -n --arg h "$IMP_HASH" '{clients: {"proto-client": {redirect_uris: ["https://chatgpt.com/cb"], client_name: "ChatGPT"},
    "bad-client": {redirect_uris: ["https://evil.example/cb"]}},
    tokens: {($h): {exp: 4102444800, kind: "access", client_id: "proto-client"},
             ("0" * 64): {exp: 1, kind: "refresh", client_id: "proto-client"},
             ("1" * 64): {exp: 4102444800, kind: "access", client_id: "bad-client"}}}' > "$TMP/proto-state.json"
check "import-state counts" "import-state: 1 client(s), 1 live token(s) imported" \
    "$(python3 "$BRIDGE" import-state "$TMP/proto-state.json")"
check "imported token works" 200 "$(mcp "$IMP_TOK" "$PING")"

# --- revoke -----------------------------------------------------------------------------------------
python3 "$BRIDGE" revoke >/dev/null
check "revoke kills tokens" 401 "$(mcp "$ACC1" "$PING")"
check "revoke kills imported" 401 "$(mcp "$IMP_TOK" "$PING")"
check "revoke empties clients" '{}' "$(jq -c .clients "$CREDO_REMOTE_BRIDGE_DIR/oauth-state.json")"

# --- lockout -----------------------------------------------------------------------------------------
pair_code >/dev/null
CID="$(register)"
Q="response_type=code&client_id=$CID&redirect_uri=$(jq -rn --arg r "$REDIR" '$r|@uri')&code_challenge=$CHAL&code_challenge_method=S256"
for i in 1 2 3 4; do
    check "wrong code $i" 403 "$(req "$B" --data-urlencode "q=$Q" --data-urlencode "pair=WRONG-$i" "$U/authorize")"
done
check "fifth wrong code locks" 404 "$(req "$B" --data-urlencode "q=$Q" --data-urlencode "pair=WRONG-5" "$U/authorize")"
check "locked: register 404" 404 "$(req "$B" -H 'Content-Type: application/json' \
    -d "{\"redirect_uris\":[\"$REDIR\"]}" "$U/register")"
has "ntfy lockout" "locked" "$(cat "$NTFY_LOG")"

# --- audit log ---------------------------------------------------------------------------------------
AUD="$(cat "$CREDO_REMOTE_BRIDGE_DIR/audit.log")"
has "audit pair_locked" '"pair_locked"' "$AUD"
has "audit mtls deny" '"mcp_denied_mtls"' "$AUD"
hasnt "audit has no message text" "ping from the agent" "$AUD"
hasnt "audit has no token" "$ACC1" "$AUD"

# --- ensure / status ---------------------------------------------------------------------------------
P1="$(jq -r .pid "$CREDO_REMOTE_BRIDGE_DIR/bridge.pid")"
CREDO_REMOTE_BRIDGE_SPAWN=setsid python3 "$BRIDGE" ensure
check "ensure leaves a current daemon" "$P1" "$(jq -r .pid "$CREDO_REMOTE_BRIDGE_DIR/bridge.pid")"
ST="$(python3 "$BRIDGE" status)"
has "status daemon" "pid $P1" "$ST"
has "status url" "$BASE/mcp" "$ST"
has "status pairing closed" "pairing:   closed" "$ST"
has "info form values" "OIDC off" "$(python3 "$BRIDGE" info)"
AUTOSTART="$HERE/../hooks/credo-remote-bridge-autostart.sh"
check "autostart off switch" "0:" "$(CREDO_REMOTE_BRIDGE=0 bash "$AUTOSTART" </dev/null; echo "$?:")"
check "autostart without marker" "0:" "$(CREDO_REMOTE_BRIDGE_DIR="$TMP/nowhere" bash "$AUTOSTART" </dev/null; echo "$?:")"
CLAUDE_PLUGIN_ROOT="$HERE/.." CREDO_REMOTE_BRIDGE_SPAWN=setsid bash "$AUTOSTART" </dev/null
sleep 1
check "autostart keeps the current daemon" "$P1" "$(jq -r .pid "$CREDO_REMOTE_BRIDGE_DIR/bridge.pid")"

# --- rate limit (second, plain server) ------------------------------------------------------------
PORT2="$(free_port)"
CREDO_REMOTE_BRIDGE_DIR="$TMP/state2" CREDO_REMOTE_BRIDGE_RATE=3 \
    python3 "$BRIDGE" serve --no-tls --port "$PORT2" --base-url "$BASE" 2>"$TMP/server2.log" &
PIDS="$PIDS $!"
for _ in $(seq 1 50); do
    [ -f "$TMP/state2/bridge.pid" ] && break
    sleep 0.1
done
codes=""
for i in 1 2 3 4; do
    codes="$codes $(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT2/.well-known/oauth-protected-resource")"
done
check "rate limit" " 200 200 200 429" "$codes"

echo "test-credo-remote-bridge: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
