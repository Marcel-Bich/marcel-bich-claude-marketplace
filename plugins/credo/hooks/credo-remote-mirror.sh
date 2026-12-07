#!/usr/bin/env bash
# credo-remote-mirror.sh <ask|permission|stop|sent> - mirror real owner blockers to a sink
# (credo item #146).
#
# Observe-only hook. It forwards ONLY the events that need the owner, one JSON event per
# sink call, to the command configured as remote.mirror_command:
#   ask         PreToolUse AskUserQuestion: the Ask-box questions and their options
#   permission  PermissionRequest: a permission dialog (tool name and a summary, cut at 2000
#               characters; cut ones carry cut; every one carries sha256 of the full unmasked command, masked when the masking changed it)
#   stop        Stop: question codes (heading "### Q-emoji Qn <middle dot> topic" or the older
#               "### Q-emoji Qn) topic", also a legacy single
#               letter "### Q-emoji B) topic", deduplicated with its topic), test blocks
#               marked "[blocking]" (heading "### T-emoji Tn <middle dot> topic [blocking]", older form "Tn)"), lines
#               "Blocker: <text>", and the reply to a message that started with
#               "[remote chat <id>]". A question or blocking test event carries its block
#               below the heading as "text" (at most 4000 characters, cut when shorter)
#               and the reply text above the heading as "context" (from the reply start or
#               the end of the previous code block, the last 4000 characters from a line
#               start, context_cut when shorter);
#               a blocker event carries its Blocker line and the lines below it the same way
# stop also captures replies for the remote agent bridge (item #224, see bridge_capture),
# independent of remote.mirror_command.
# The hook prints no decision, never blocks or changes a tool call, and always exits 0; its only
# output is a systemMessage showing what this session sent to a remote peer (stop and the
# PostToolUse mode sent, item #240, see sent_block).
# The sink runs in the background (fire-and-forget) with a timeout and its output
# discarded; the event arrives on its stdin. Dedup state per session (sent Ask ids, Q and
# T codes, blocker texts, remote replies); a permission prompt is sent once per window.
#
# Every string of an event is masked by credo-remote-mirror-redact.jq before it is sent
# (tokens, passwords, Authorization headers, long hashes); a failing masking sends nothing.
#
# Emoji are written as jq escapes, so this source stays ASCII.
#
# Config: remote.mirror_command (default empty = off), read via scripts/credo-config.sh
# from the builtin, global and profile layers only. CREDO_PROJECT=/dev/null skips the
# project layer, as peer.trust_guard.quiet does: a repository must not be able to point
# session events at a command of its own.
#
# Env (tests and tuning): CREDO_REMOTE_MIRROR_SYNC=1 runs the sink in the foreground,
# CREDO_REMOTE_MIRROR_TIMEOUT (seconds, default 5), CREDO_REMOTE_MIRROR_PERM_WINDOW
# (seconds, default 600), CREDO_MIRROR_DIR (state root, default
# ${CLAUDE_CONFIG_DIR:-$HOME/.claude}/credo/mirror).
set -u

MODE="${1:-}"
HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd 2>/dev/null)" || exit 0
# shellcheck source-path=SCRIPTDIR source=credo-python-lib.sh
. "$HOOK_DIR/credo-python-lib.sh" 2>/dev/null || credo_python_ready() { return 1; }
SCRIPTS="$HOOK_DIR/../scripts"

# mirror_maybe_on: exit 0 only when the global or the profile config file holds a non-empty
# mirror_command value. The builtin default is empty and the project layer is never read,
# so without such a line the mirror is off and the python config read is skipped (every
# permission dialog and every turn end pays for this check, not for python).
mirror_maybe_on() {
    local f pat
    pat='mirror_command:[[:space:]]*["'\'']?[^"'\''[:space:]#}]'
    f="${CREDO_GLOBAL:-$HOME/.claude/credo/config}"
    [ -f "$f" ] && grep -Eq "$pat" "$f" 2>/dev/null && return 0
    f="${CREDO_PROFILE:-}"
    [ -z "$f" ] && [ -n "${CLAUDE_CONFIG_DIR:-}" ] && f="${CLAUDE_CONFIG_DIR%/}/credo/config"
    [ -n "$f" ] && [ -f "$f" ] && grep -Eq "$pat" "$f" 2>/dev/null && return 0
    return 1
}

# mirror_command: the configured sink command, empty when off.
mirror_command() {
    [ -f "$SCRIPTS/credo-config.sh" ] || return 1
    CREDO_PROJECT=/dev/null CREDO_SKIP_ENSURE=1 "${BASH:-bash}" "$SCRIPTS/credo-config.sh" \
        get remote.mirror_command 2>/dev/null
}

# valid_sid <id>: a safe, non-empty session id (no path traversal)
valid_sid() {
    case "${1:-}" in
        ""|*[!A-Za-z0-9._-]*|.|*..*) return 1 ;;
    esac
    return 0
}

state_file() {
    printf '%s/%s/sent\n' "${CREDO_MIRROR_DIR:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}/credo/mirror}" "$SID"
}

# mirror_seen <key> <window_s>: exit 0 when the key was sent (window 0 = whole session)
mirror_seen() {
    local f now
    f="$(state_file)"
    [ -f "$f" ] || return 1
    now="$(date +%s)"
    awk -F'\t' -v k="$1" -v w="$2" -v now="$now" '
        $1 == k && (w + 0 == 0 || now - $2 < w + 0) { found = 1 }
        END { exit found ? 0 : 1 }' "$f"
}

# mirror_mark <key>: remember the key; the file keeps the last 500 lines at most
mirror_mark() {
    local f n
    f="$(state_file)"
    mkdir -p "$(dirname "$f")" 2>/dev/null || return 0
    printf '%s\t%s\n' "$1" "$(date +%s)" >> "$f" 2>/dev/null || return 0
    n="$(wc -l < "$f" 2>/dev/null | tr -d ' ')"
    if [ "${n:-0}" -gt 500 ]; then
        tail -n 300 "$f" > "$f.tmp" 2>/dev/null && mv -f "$f.tmp" "$f" 2>/dev/null
    fi
    return 0
}

# run_sink <command> <event json>: the event on stdin, output discarded, killed after the
# timeout. Never fails the caller.
run_sink() {
    local cmd="$1" json="$2" t="${CREDO_REMOTE_MIRROR_TIMEOUT:-5}" p w
    if command -v timeout >/dev/null 2>&1; then
        timeout "$t" "${BASH:-bash}" -c "$cmd" <<<"$json" >/dev/null 2>&1
        return 0
    fi
    "${BASH:-bash}" -c "$cmd" <<<"$json" >/dev/null 2>&1 &
    p=$!
    ( sleep "$t"; kill "$p" 2>/dev/null ) >/dev/null 2>&1 &
    w=$!
    wait "$p" 2>/dev/null
    kill "$w" 2>/dev/null
    return 0
}

# redact_send <command> <candidate line>: every string of the event is masked first
# (credo-remote-mirror-redact.jq); a failing redaction prints nothing, so nothing is sent
# (fail-closed)
redact_send() {
    local ev
    ev="$(printf '%s' "$2" | jq -c -f "$HOOK_DIR/credo-remote-mirror-redact.jq" 2>/dev/null)"
    [ -n "$ev" ] && run_sink "$1" "$ev"
    return 0
}

# mirror_send <command> <candidate line>: masking and sending run in the background by
# default, so the hook returns at once (masking a long reply of up to 1 MiB can take seconds)
mirror_send() {
    if [ "${CREDO_REMOTE_MIRROR_SYNC:-}" = 1 ]; then
        redact_send "$1" "$2"
    else
        ( redact_send "$1" "$2" ) >/dev/null 2>&1 </dev/null &
    fi
    return 0
}

# dispatch <line>: one {key, window, event} candidate; a key sent already is skipped,
# a new key is marked, and an event (not null) is sent
dispatch() {
    local line="$1" key window etype
    key="$(printf '%s' "$line" | jq -r '.key // empty' 2>/dev/null)"
    [ -n "$key" ] || return 0
    # the owner at the PC answers there: questions, tests, blockers and permission prompts are
    # not mirrored then (replies to the app are, see owner_present)
    if [ "$OWNER_PRESENT" = 1 ]; then
        etype="$(printf '%s' "$line" | jq -r '.event.type // empty' 2>/dev/null)"
        case "$etype" in
            remote_reply|command_reply) ;;
            *) return 0 ;;
        esac
    fi
    window="$(printf '%s' "$line" | jq -r '.window // 0' 2>/dev/null)"
    mirror_seen "$key" "$window" && return 0
    mirror_mark "$key"
    # an event of null (a code seen in an Ask box) only marks the key
    [ "$(printf '%s' "$line" | jq -r '.event == null' 2>/dev/null)" = false ] || return 0
    mirror_send "$CMD" "$line"
    return 0
}

# JQ_CAP_DEF: jq helpers for the stop and permission programs. capped(n) cuts a string to n
# characters at a word boundary: the partial word at the edge is dropped, so the start of a
# secret is never sent. A run without any space is cut hard, but its trailing token characters
# are dropped as well, so a partial token is never sent; such a run may leave nothing.
# tailcapped(n) keeps the LAST n characters instead (the text right above a heading matters
# most): it starts at the next line boundary, or after the partial word at the edge when the
# tail holds no newline, so a partial secret is never sent either.
# trimws drops the surrounding whitespace. The end anchor is \z (absolute end), since $ also
# matches before a newline.
JQ_CAP_DEF='def trimws: sub("^\\s+"; "") | sub("\\s+\\z"; "");
def capped($n): if length <= $n then . else (.[0:$n] | sub("[^ \t\n]*\\z"; "") | trimws) as $b
                | if $b != "" then $b
                  else (.[0:$n] | sub("[A-Za-z0-9+_=/.-]*\\z"; "") | trimws) end end;
# replyfields: a remote chat reply is never cut (owner decision): up to 1048576 characters it
# is sent whole as text; a longer one is refused visibly instead - no text, too_long: true,
# its length and the limit (the receiving side reports it as too_long).
def replyfields: 1048576 as $lim
    | if length <= $lim then {text: .}
      else {text: "", too_long: true, length: length, limit: $lim} end;
def tailcapped($n): if length <= $n then . else .[(length - $n):] as $t
                    | (if ($t | test("\n")) then ($t | sub("^[^\n]*\n"; ""))
                       else ($t | sub("^[^ \t\n]*"; "")) end | trimws) as $b
                    | if $b != "" then $b
                      else ($t | sub("^[A-Za-z0-9+_=/.-]*"; "") | trimws) end end;'

# PERM_SRC_DEF: jq def of src, the full unmasked source of a permission summary: the command
# (Bash), the path (file tools) or the URL (WebFetch); empty for other tools.
PERM_SRC_DEF='def src: (.tool_input // {}) as $ti | (.tool_name // "") as $tn
    | (if $tn == "Bash" then ($ti.command // "")
       elif ($tn | test("^(Edit|MultiEdit|Write|NotebookEdit)$")) then ($ti.file_path // $ti.notebook_path // "")
       elif $tn == "WebFetch" then ($ti.url // "")
       else "" end) | tostring;'

# sha256_hex: hex digest of stdin's exact bytes; prints nothing when no tool is available
sha256_hex() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum | awk '{ print $1 }'
    elif credo_python_ready; then
        "$CREDO_PYTHON" -I -c 'import hashlib, sys; print(hashlib.sha256(sys.stdin.buffer.read()).hexdigest())' 2>/dev/null
    fi
}

# ask_lines: the Ask-box event, plus a mark for every Q code in the question text
ask_lines() {
    printf '%s' "$INPUT" | jq -c --argjson base "$BASE" '
        def origin: if (.agent_id // "") == "" then {subagent: false}
                    else {subagent: true, agent_type: (.agent_type // "")} end;
        (.tool_input.questions // []) as $qs
        | ([$qs[] | (.question // "")] | join("\n")) as $all
        | (if (.tool_use_id // "") == "" then ($qs | tojson | .[0:300] | @base64)
           else .tool_use_id end) as $id
        | {key: ("ask:" + $id), window: 0,
           event: ($base + origin + {type: "ask", tool_use_id: (.tool_use_id // null),
               questions: [$qs[] | {question: (.question // ""), header: (.header // ""),
                   multiSelect: (.multiSelect // false),
                   options: [(.options // [])[] | {label: (.label // ""),
                                                   description: (.description // "")}
                                                  + (if (.preview // "") != ""
                                                     then {preview: .preview} else {} end)]}]})},
          ([$all | match("\u2753 (Q[0-9]+)(\\)|[ \t]+\u00b7)"; "g") | .captures[0].string] | unique[]
           | {key: ., window: 0, event: null})
    ' 2>/dev/null
}

# permission_lines: one permission dialog. A summary beyond 2000 characters is cut at a word
# boundary and marked cut, with sha256 of the full unmasked source (taken here, before
# masking; a hex digest is not masked). File content never leaves the hook (only the path).
permission_lines() {
    local src_sha
    src_sha="$(printf '%s' "$INPUT" | jq -j "$PERM_SRC_DEF src" 2>/dev/null | sha256_hex)"
    printf '%s' "$INPUT" | jq -c --argjson base "$BASE" --argjson w "$PERM_WINDOW" \
        --arg sha "$src_sha" "$JQ_CAP_DEF$PERM_SRC_DEF"'
        def origin: if (.agent_id // "") == "" then {subagent: false}
                    else {subagent: true, agent_type: (.agent_type // "")} end;
        (.tool_name // "") as $tn
        | src as $full
        | ($full | capped(2000)) as $sum
        | ($full | length > 2000) as $cut
        | {key: ("perm:" + ([$tn, (if $sha == "" then $sum else $sha end), (.agent_id // "")]
                            | join("|") | @base64)),
           window: $w,
           event: ($base + origin + {type: "permission", tool_name: $tn, summary: $sum}
                   + (if $cut then {cut: true} else {} end)
                   + (if $sha == "" then {} else {sha256: $sha} end))}
    ' 2>/dev/null
}

# transcript_summary <path>: the final assistant text, and the chat id of the last owner
# prompt when that prompt started with "[remote chat <id>]" and was answered after it.
# Only the tail of the transcript is read (long sessions stay cheap); its first, possibly cut
# line is dropped. The lines are read as JSON, not raw: jq 1.6 -R -s breaks multibyte
# characters of long input apart. The text comes back as a JSON string.
transcript_tail() {
    local size
    size="$(wc -c < "$1" 2>/dev/null || echo 0)"
    if [ "${size:-0}" -gt 4194304 ]; then
        tail -c 4194304 -- "$1" 2>/dev/null | tail -n +2
    else
        cat -- "$1" 2>/dev/null
    fi
}
# TS_PROG: the summary program over the array of transcript entries
TS_PROG='
        def text_of: if type == "string" then .
                     elif type == "array" then [.[] | select(.type? == "text") | .text] | join("\n")
                     else "" end;
        def has_text: (.message.content | type) == "array"
                      and ([.message.content[] | select(.type == "text")] | length) > 0;
        def owner_prompt: .type == "user" and (.isMeta != true)
                          and ((.message.content | type) == "string"
                               or ((.message.content | type) == "array"
                                   and ([.message.content[] | select(.type == "tool_result")] | length == 0)));
        . as $e
        | ([range(0; $e | length) | select($e[.] | owner_prompt)] | last) as $p
        | ([range(0; $e | length) | select($e[.].type == "assistant" and ($e[.] | has_text))] | last) as $a
        | (if $a == null then "" else ($e[$a].message.content | text_of) end) as $text
        | (if $p == null then "" else ($e[$p].message.content | text_of) end)
        # a pasted prompt (credo-owner-type send) arrives wrapped as <pasted_content id="..">
        | sub("^\\s*<pasted_content[^>]*>\\s*"; "") as $ptext
        | (if ($ptext | test("^\\[remote chat [A-Za-z0-9._-]{1,64}\\]"))
              and $p != null and $a != null and $a > $p
           then ($ptext | capture("^\\[remote chat (?<id>[A-Za-z0-9._-]{1,64})\\]") | .id)
           else "" end) as $chat
        # a raw slash command (typed from the app without prefix): its name, when answered
        | (if ($ptext | test("<command-name>/[^\\s<]{1,64}</command-name>"))
              and $p != null and $a != null and $a > $p
           then "/" + ($ptext | capture("<command-name>/(?<n>[^\\s<]{1,64})</command-name>") | .n)
           else "" end) as $cmd
        | {text: $text, chat: $chat, command: $cmd,
           prompt_ts: (if $p == null then "" else ($e[$p].timestamp // "") end),
           prompt_key: (if $p == null then "" else ($e[$p].uuid // ("line" + ($p | tostring))) end)}
'
transcript_summary() {
    local out
    out="$(transcript_tail "$1" | jq -c -s "$TS_PROG" 2>/dev/null)"
    # a broken line (one being written) fails the JSON read: fall back to the line-wise raw
    # read, which skips broken lines (multibyte characters of very long lines may suffer there)
    [ -n "$out" ] || out="$(transcript_tail "$1" | jq -R -s -c '[split("\n")[] | fromjson?]' 2>/dev/null \
        | jq -c "$TS_PROG" 2>/dev/null)"
    printf '%s' "$out"
}

# stop_lines <text as a JSON string> <chat> <prompt key>: candidates from the final reply text. A question or
# test code event carries its block as "text": the lines below its heading up to the next code
# heading (Q-emoji, T-emoji or V-emoji), the next markdown heading of the same or a higher
# level, or the end of the reply; trimmed and capped at 4000 characters (cut when shortened).
# Lines inside a fenced code block are never headings, never end a block and never start a blocker.
# A blocker event carries its Blocker line (without the prefix, as before) and the lines below
# it the same way, up to the next markdown heading (any level) or the next Blocker line.
stop_lines() {
    printf '%s' "$1" | jq -c --argjson base "$BASE" --arg chat "$2" --arg pkey "$3" --arg cmd "${4:-}" --arg pts "${5:-}" "$JQ_CAP_DEF"'
        def clean: sub("[ \t\r]+$"; "");
        def noneish: ascii_downcase as $d
                     | ["", "none", "no", "keine", "nein", "-", "n/a"] | map(. == $d) | any;
        def codeh: test("^#{2,4} (\u2753|\ud83e\uddea|\u270b)");
        # a code heading ends its code with ")" (older form) or " <middle dot>" (block format)
        def codeend: "(\\)|[ \t]+\u00b7)";
        # norules: drop the separator lines (---, ***, ___) that frame a block in the reply
        def norules: sub("^(\\s*(-{3,}|\\*{3,}|_{3,})[ \t]*(\n|\\z))+"; "")
                     | sub("(\n[ \t]*(-{3,}|\\*{3,}|_{3,})[ \t]*)+\\z"; "") | trimws;
        def mdlvl: (capture("^(?<h>#{1,6})[ \t]") | .h | length) // 0;
        def isblk: test("^(> )?(\\*\\*)?Blocker(\\*\\*)?:");
        def ev($type; $cd; $topic; $b):
            {type: $type, code: $cd, heading: ($topic | clean | .[0:300]), text: $b.text}
            + (if $b.cut then {cut: true} else {} end)
            + (if ($b.context // "") != "" then {context: $b.context} else {} end)
            + (if $b.context_cut then {context_cut: true} else {} end);
        . as $text
        | split("\n") as $ls
        | ($ls | length) as $n
        | [foreach $ls[] as $l ({f: false, x: false};
              if ($l | test("^[ \t]{0,3}(```|~~~)")) then {f: (.f | not), x: true}
              else {f: .f, x: .f} end;
              .x)] as $fenced
        # $L: the heading level that ends the block (6 = every markdown heading); $blk: a
        # Blocker line ends it too; $head: the first line of the block (text of a Blocker line)
        | def bend($i; $L; $blk):
              [range($i + 1; $n)
               | select(($fenced[.] | not)
                        and (($ls[.] | codeh) or (($ls[.] | mdlvl) as $v | $v > 0 and $v <= $L)
                             or ($blk and ($ls[.] | isblk))))]
              | .[0] // $n;
          def block($i; $L; $blk; $head):
              bend($i; $L; $blk) as $e
              | ([$head] + $ls[($i + 1):$e] | join("\n") | trimws | norules) as $full
              | {text: ($full | capped(4000)), cut: ($full | length > 4000)};
          # context of a code heading at $i: the reply text above it, from the start of the reply
          # or from the end of the block of the previous code heading (fenced-aware), capped
          def context($i):
              ([range(0; $i) | select(($fenced[.] | not) and ($ls[.] | codeh))] | last) as $p
              | (if $p == null then 0
                 else bend($p; ($ls[$p] | mdlvl); false) | if . > $i then $i else . end end) as $s
              | ($ls[$s:$i] | join("\n") | trimws | norules) as $full
              | {context: ($full | tailcapped(4000)), context_cut: ($full | length > 4000)};
        ([ range(0; $n) as $i
           | $ls[$i]
           | select(test("^#{2,4} \u2753 (Q[0-9]+|[A-Z])" + codeend)) | select($fenced[$i] | not)
           | capture("^(?<h>#{2,4}) \u2753 (?<code>Q[0-9]+|[A-Z])" + codeend + "[ \t]*(?<topic>.*)$")
           | (block($i; (.h | length); false; "") + context($i)) as $b
           | {key: (if (.code | length) == 1 then "legacy-q:" + .code + ":" + (.topic | @base64) else .code end),
              window: 0, event: ($base + ev("question_codes"; .code; .topic; $b))} ]
          + [ range(0; $n) as $i
              | $ls[$i]
              | select(test("^#{2,4} \ud83e\uddea (T[0-9]+|[A-Z])" + codeend)) | select($fenced[$i] | not)
              | capture("^(?<h>#{2,4}) \ud83e\uddea (?<code>T[0-9]+|[A-Z])" + codeend + "[ \t]*(?<topic>.*)$")
              | select(.topic | test("\\[blocking\\]"))
              | (block($i; (.h | length); false; "") + context($i)) as $b
              | {key: (if (.code | length) == 1 then "legacy-t:" + .code + ":" + (.topic | @base64) else .code end),
                 window: 0, event: ($base + ev("test_blocking"; .code; .topic; $b))} ]
          + [ range(0; $n) as $i
              | $ls[$i] | select(isblk and ($fenced[$i] | not))
              | capture("^(> )?(\\*\\*)?Blocker(\\*\\*)?:(\\*\\*)?[ \t]*(?<text>.*)$")
              | (.text | clean) as $first
              | select($first | noneish | not)
              | block($i; 6; true; $first) as $b
              | {key: ("blocker:" + ($first | @base64)), window: 0,
                 event: ($base + {type: "blocker", text: $b.text}
                         + (if $b.cut then {cut: true} else {} end))} ]
          + (if $chat == "" or ($text | length) == 0 then []
             else [{key: ("reply:" + $chat + ":" + $pkey), window: 0,
                    event: ($base + {type: "remote_reply", chat_id: $chat,
}
                            + ($text | replyfields))}]
             end)
          + (if $chat != "" or $cmd == "" or ($text | trimws) == "" then []
             else [{key: ("command:" + $cmd + ":" + $pkey), window: 0,
                    event: ($base + {type: "command_reply", command: $cmd,
}
                            + ($text | trimws | replyfields)
                            + (if $pts != "" then {prompt_ts: $pts} else {} end))}]
             end)
        )[]
    ' 2>/dev/null
}

# stop_events: the final reply text from last_assistant_message (else from the transcript)
stop_events() {
    local text="" tpath tsum chat="" pkey="" cmd="" pts=""
    # the text stays a JSON string (jq 1.6 -R breaks multibyte characters of long raw input)
    text="$(printf '%s' "$INPUT" | jq -c '.last_assistant_message // "" | strings' 2>/dev/null)"
    tpath="$(printf '%s' "$INPUT" | jq -r '.transcript_path // empty' 2>/dev/null)"
    if [ -n "$tpath" ] && [ -f "$tpath" ]; then
        tsum="$(transcript_summary "$tpath")"
        if [ -n "$tsum" ]; then
            [ -n "$text" ] && [ "$text" != '""' ] \
                || text="$(printf '%s' "$tsum" | jq -c '.text // "" | strings' 2>/dev/null)"
            chat="$(printf '%s' "$tsum" | jq -r '.chat // empty' 2>/dev/null)"
            pkey="$(printf '%s' "$tsum" | jq -r '.prompt_key // empty' 2>/dev/null)"
            cmd="$(printf '%s' "$tsum" | jq -r '.command // empty' 2>/dev/null)"
            pts="$(printf '%s' "$tsum" | jq -r '.prompt_ts // empty' 2>/dev/null)"
        fi
    fi
    [ -n "$text" ] && [ "$text" != '""' ] || return 0
    stop_lines "$text" "$chat" "$pkey" "$cmd" "$pts"
}

# idle_minutes: remote.mirror_idle_minutes (default 10; 0 = always mirror). The env
# CREDO_REMOTE_MIRROR_IDLE_MINUTES overrides it (tests).
idle_minutes() {
    local v="${CREDO_REMOTE_MIRROR_IDLE_MINUTES:-}"
    if [ -z "$v" ] && [ -f "$SCRIPTS/credo-config.sh" ]; then
        v="$(CREDO_PROJECT=/dev/null CREDO_SKIP_ENSURE=1 "${BASH:-bash}" "$SCRIPTS/credo-config.sh" \
            get remote.mirror_idle_minutes 2>/dev/null)"
    fi
    case "$v" in ""|*[!0-9]*) v=10 ;; esac
    printf '%s' "$v"
}

# LAST_OWNER_PROG: epoch of the last prompt the owner typed at the PC (not a peer message, a
# remote chat message, a notification, a skill body, an automated credo prompt or a
# /reload-plugins, /reload-skills or /compact that credo types itself), or null
LAST_OWNER_PROG='def text_of: if type == "string" then .
                     elif type == "array" then [.[] | select(.type? == "text") | .text] | join("\n")
                     else "" end;
    [ .[] | select(.type == "user" and (.isMeta != true) and (.timestamp // "") != "")
      | select((.message.content | type) == "string"
               or ((.message.content | type) == "array"
                   and ([.message.content[] | select(.type == "tool_result")] | length == 0)))
      | {ts: .timestamp, t: (.message.content | text_of | sub("^\\s*<pasted_content[^>]*>\\s*"; ""))}
      | select((.t | test("^\\s*((Another Claude session sent a message:[ \\t]*\n\\s*)?<cross-session-message|\\[Cross-session|\\[remote chat |<task-notification>|\\[SYSTEM NOTIFICATION|\\[credo-|\\[CREDO-|<local-command|<command-name>/(reload-plugins|reload-skills|compact)<)")) | not)
      | select((.t | gsub("\\s"; "")) != "." and (.t | gsub("\\s"; "")) != "")
      | .ts ] | last
    | if . == null then null else (sub("\\.[0-9]+"; "") | fromdateiso8601) end'

# owner_present: 0 when the owner is likely at the PC - the session is not running
# autonomously (or its autonomy is paused) and the owner typed a prompt there within the
# last remote.mirror_idle_minutes. Anything unreadable counts as away, so the mirror keeps
# working as before.
owner_present() {
    local mins tpath cfgdir last now
    mins="$(idle_minutes)"
    [ "$mins" -gt 0 ] || return 1
    cfgdir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
    if [ "$(tr -d '[:space:]' 2>/dev/null < "$cfgdir/credo/session-modes/$SID")" = autonomous ] \
        && [ ! -f "$cfgdir/credo/autonomy/$SID/paused" ]; then
        return 1
    fi
    tpath="$(printf '%s' "$INPUT" | jq -r '.transcript_path // empty' 2>/dev/null)"
    [ -n "$tpath" ] && [ -f "$tpath" ] || return 1
    last="$(transcript_tail "$tpath" | jq -s "$LAST_OWNER_PROG" 2>/dev/null)"
    case "$last" in ""|null|*[!0-9]*) return 1 ;; esac
    now="$(date +%s)"
    [ $((now - last)) -lt $((mins * 60)) ]
}

# --- remote bridge reply capture (credo item #224) ----------------------------------------
# Independent of remote.mirror_command. credo-remote-bridge.py send_message records a random
# message id in $BRIDGE_DIR/pending/<session id> and puts "[credo-bridge <id>]" right after
# the framing line of the external peer envelope. When the last prompt of this turn is such
# an envelope with a pending id and an assistant text answered it, the final reply text is
# masked (credo-remote-mirror-redact.jq, fail-closed) and dropped into $BRIDGE_DIR/inbox/,
# where the bridge serves it through wait_replies. The id is removed from pending, so a turn
# is captured once. A forged marker without a pending id is ignored, and so is a bridge
# message injected mid-turn (only a turn the bridge message started is captured). Anything
# shaped like a pairing code (XXXX-XXXX-XXXX-XXXX) is masked before it leaves. The registered
# peer names the bridge lists in known-names.json stay readable (#233, bridge_known_names).
# Newer Claude Code writes the delivered prompt to the transcript with the line "Another Claude
# session sent a message:" before the envelope; exactly that optional line is accepted (#228).
# The entry itself is isMeta: true with origin.kind "peer" (origin.body = envelope body); such
# an entry counts as the prompt, origin.body is matched first, the content as fallback. Other
# meta entries stay ignored.
# The Stop hook can run before the final assistant entry is written to the transcript (#229):
# with a non-empty last_assistant_message in the hook input that text is the reply and the
# transcript only has to show the bridge prompt as the last prompt that started the turn.
BRIDGE_DIR="${CREDO_REMOTE_BRIDGE_DIR:-$HOME/.claude/credo/remote-bridge}"
BRIDGE_PROG='
    def text_of: if type == "string" then .
                 elif type == "array" then [.[] | select(.type? == "text") | .text] | join("\n")
                 else "" end;
    def has_text: (.message.content | type) == "array"
                  and ([.message.content[] | select(.type == "text")] | length) > 0;
    # a delivered peer prompt is a meta entry with origin.kind "peer" in current Claude Code
    def peer_meta: .isMeta == true and (.origin | type) == "object" and .origin.kind == "peer";
    def user_prompt: .type == "user" and ((.isMeta != true) or peer_meta)
                     and ((.message.content | type) == "string"
                          or ((.message.content | type) == "array"
                              and ([.message.content[] | select(.type == "tool_result")] | length == 0)));
    def has_tool_use: (.message.content | type) == "array"
                      and ([.message.content[] | select(.type? == "tool_use")] | length) > 0;
    . as $e
    | ([range(0; $e | length) | select($e[.] | user_prompt)] | last) as $p
    | ([range(0; $e | length) | select($e[.].type == "assistant" and ($e[.] | has_text))] | last) as $a
    # the bridge message must have started the turn: the entry before it (assistant or a
    # non-meta or peer user entry) is none or a finished assistant answer (no tool_use). A message
    # injected mid-turn follows a tool call or tool result; then the final text answers the
    # owner, not the bridge, and nothing is captured.
    | (if $p == null then null
       else ([range(0; $p) | select($e[.].type == "assistant"
                                    or ($e[.].type == "user" and ($e[.].isMeta != true or ($e[.] | peer_meta))))] | last)
       end) as $q
    | ($q == null or ($e[$q].type == "assistant" and ($e[$q] | has_tool_use | not))) as $start
    # with a non-empty last_assistant_message in the hook input ($has_last) the reply is known
    # even when the final assistant entry is not yet in the transcript (#229)
    | if $p == null then {id: "", text: "", reason: "no-prompt"}
      elif ($start | not) then {id: "", text: "", reason: "not-turn-start"}
      elif ($has_last | not) and ($a == null or $a < $p) then {id: "", text: "", reason: "no-answer"}
      else ($e[$p].message.content | text_of) as $pt
      | (($e[$p].origin.body? // "") | strings) as $pb
      | {id: (($pb | capture("^\\s*External peer text\\.[^\n]*\n\\[credo-bridge (?<id>[0-9a-f]{16})\\]") | .id)
              // ($pt | capture("^\\s*(Another Claude session sent a message:[ \\t]*\n\\s*)?<cross-session-message[^>]*>\\s*External peer text\\.[^\n]*\n\\[credo-bridge (?<id>[0-9a-f]{16})\\]") | .id) // ""),
         text: (if $a == null or $a < $p then "" else ($e[$a].message.content | text_of) end),
         # the sender the bridge named in the envelope, for the sent echo (#240)
         from: (first([$pb, $pt][] | capture("\\[credo-bridge [0-9a-f]{16}\\] Message from (?<f>[^\n]{1,200}?), handle [^\n,]{1,80}, via the credo remote bridge\\.") | .f) // ""),
         reason: "no-id"}
      end'

# bridge_dbg <result>: with CREDO_REMOTE_BRIDGE_DEBUG=1 one line per Stop run goes to
# $BRIDGE_DIR/capture-debug.log (time, session id prefix, captured id or the reason nothing was
# captured). Never message or prompt text.
bridge_dbg() {
    [ "${CREDO_REMOTE_BRIDGE_DEBUG:-}" = 1 ] || return 0
    ( umask 077; printf '%s %s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${SID:0:8}" "$1" \
        >> "$BRIDGE_DIR/capture-debug.log" ) 2>/dev/null
    return 0
}

# bridge_known_names: KNOWN_JSON (canonical names of the registered remote conversations
# and full names of the exposed sessions) and DISPLAY_JSON (their own display names) from
# the bridge's known-names.json cache (written by the bridge whenever the registry or the
# session list changes), with one jq read, for the redact filter: an automatic reply keeps
# exactly the names `post` keeps (#233). Fails safe: a missing, oversized or broken file
# gives two empty lists, which is the filter's plain behaviour.
bridge_known_names() {
    local f="$BRIDGE_DIR/known-names.json" lines
    KNOWN_JSON='[]' DISPLAY_JSON='[]'
    [ -f "$f" ] && [ ! -L "$f" ] || return 0
    [ "$(wc -c < "$f" 2>/dev/null || echo 0)" -le 1048576 ] 2>/dev/null || return 0
    lines="$(jq -r 'if type == "object" then
            ([.canonical, .sessions] | map(arrays[]) | map(strings) | tojson),
            ([.display] | map(arrays[]) | map(strings) | tojson)
        else empty end' "$f" 2>/dev/null)" || return 0
    case "$lines" in
        "["*"
["*) KNOWN_JSON="${lines%%$'\n'*}"; DISPLAY_JSON="${lines#*$'\n'}" ;;
    esac
    return 0
}

bridge_capture() {
    local pend="$BRIDGE_DIR/pending/$SID" tpath sum id text out f last has_last=false reason from
    [ -s "$pend" ] || { bridge_dbg no-pending; return 0; }
    tpath="$(printf '%s' "$INPUT" | jq -r '.transcript_path // empty' 2>/dev/null)"
    [ -n "$tpath" ] && [ -f "$tpath" ] || { bridge_dbg no-transcript; return 0; }
    last="$(printf '%s' "$INPUT" | jq -c '.last_assistant_message // "" | strings' 2>/dev/null)"
    [ -n "$last" ] && [ "$last" != '""' ] && has_last=true
    sum="$(transcript_tail "$tpath" | jq -c -s --argjson has_last "$has_last" "$BRIDGE_PROG" 2>/dev/null)"
    [ -n "$sum" ] || sum="$(transcript_tail "$tpath" | jq -R -s -c '[split("\n")[] | fromjson?]' 2>/dev/null \
        | jq -c --argjson has_last "$has_last" "$BRIDGE_PROG" 2>/dev/null)"
    id="$(printf '%s' "$sum" | jq -r '.id // empty' 2>/dev/null)"
    case "$id" in
        "") reason="$(printf '%s' "$sum" | jq -r '.reason // empty' 2>/dev/null)"
            bridge_dbg "${reason:-unreadable}"; return 0 ;;
        *[!0-9a-f]*) bridge_dbg no-id; return 0 ;;
    esac
    grep -q "^$id	" "$pend" 2>/dev/null || { bridge_dbg "not-pending-id $id"; return 0; }
    text="$last"
    [ "$has_last" = true ] || text="$(printf '%s' "$sum" | jq -c '.text // ""' 2>/dev/null)"
    [ -n "$text" ] && [ "$text" != '""' ] || { bridge_dbg "no-text $id"; return 0; }
    bridge_known_names
    out="$(jq -n -c --arg s "$SID" --arg id "$id" --argjson text "$text" \
        --arg t "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
        '{event: {type: "bridge_reply", session_id: $s, chat_id: $id, ts: $t,
                  text: ($text | gsub("[0-9A-Z]{4}(-[0-9A-Z]{4}){3}"; "***"))}}' 2>/dev/null \
        | jq -c --argjson known "$KNOWN_JSON" --argjson known_display "$DISPLAY_JSON" \
            -f "$HOOK_DIR/credo-remote-mirror-redact.jq" 2>/dev/null)"
    [ -n "$out" ] || { bridge_dbg "redact-failed $id"; return 0; }
    mkdir -p "$BRIDGE_DIR/inbox" 2>/dev/null || { bridge_dbg "write-failed $id"; return 0; }
    f="$BRIDGE_DIR/inbox/$(date +%s%N)-$id.json"
    ( umask 077; printf '%s\n' "$out" > "$f.tmp" ) 2>/dev/null && mv -f "$f.tmp" "$f" 2>/dev/null \
        || { bridge_dbg "write-failed $id"; return 0; }
    grep -v "^$id	" "$pend" > "$pend.tmp" 2>/dev/null
    mv -f "$pend.tmp" "$pend" 2>/dev/null
    bridge_dbg "captured $id"
    # show the masked reply that left (#240)
    from="$(printf '%s' "$sum" | jq -r '.from // "" | strings | gsub("[\r\n]"; " ")' 2>/dev/null)"
    sent_add "$(sent_block "${from:-the remote peer}" reply "$id" \
        "$(printf '%s' "$out" | jq -c '.text // .event.text // "" | strings' 2>/dev/null)")"
    return 0
}

# --- sent echo (credo item #240) ----------------------------------------------------------
# Whatever this session really sent to a remote peer is shown in the terminal as a hook
# systemMessage: a Stop-hook reply capture (bridge_capture) and a successful
# `credo-remote-bridge.py post` (mode "sent", a PostToolUse and PostToolUseFailure hook on
# Bash, only for a trace of this session: the post prints
# "post: queued for <peer> (msg <id>)" or "post: msg <id>; ..." and leaves the masked text it
# sent in $BRIDGE_DIR/sent/<id>.json, which is shown once and removed). The text is the masked
# text that left, never re-derived from the command line.
SENT_MAX_LINES="${CREDO_REMOTE_SENT_MAX_LINES:-40}"

# SENT_FMT_DEF: the display format, kept in this one jq def (the owner may still change it).
# Input: peer, kind, local time, msg id, the text lines to show, the number of lines left out.
# The body lines carry no prefix, so the text can be copied as is. Claude Code shows a
# systemMessage after "<hook name> says: ", so the first line is the header rule.
SENT_FMT_DEF='def sent_fmt($peer; $kind; $time; $id; $lines; $more):
    ("\u2500" * 30) as $r30 | ("\u2500" * 38) as $r38
    | (["\u2500\u2500 sent " + $r30,
        "To:    " + $peer + " (" + $kind + ")",
        "Time:  " + $time,
        "ID:    " + $id,
        $r38]
       + $lines
       + (if $more > 0 then ["(" + ($more | tostring) + " more lines)"] else [] end)
       + [$r38]) | join("\n");'

# sent_block <peer> <kind> <id> <text as a JSON string>: the formatted block; long texts are
# cut after SENT_MAX_LINES lines
sent_block() {
    local max="$SENT_MAX_LINES"
    case "$max" in ""|*[!0-9]*|0) max=40 ;; esac
    jq -n -r --arg p "$1" --arg k "$2" --arg id "$3" --argjson text "$4" --argjson max "$max" \
        --arg t "$(LC_ALL=C date '+%b %d %H:%M %Z')" "$SENT_FMT_DEF"'
        ($text | sub("\n+\\z"; "") | split("\n")) as $ls
        | sent_fmt($p; $k; $t; $id; $ls[0:$max]; ([($ls | length) - $max, 0] | max))' 2>/dev/null
}

# sent_add <block>: collect one block for the single systemMessage of this hook run
SENT_MSG=""
sent_add() {
    [ -n "$1" ] || return 0
    if [ -n "$SENT_MSG" ]; then SENT_MSG="$SENT_MSG"$'\n'"$1"; else SENT_MSG="$1"; fi
}

# sent_posts: mode "sent" - the msg ids a bridge post printed in this Bash call's output, each
# shown from its trace file once (the file is removed, so nothing is shown twice)
sent_posts() {
    local ids id f fields sess to kind mid txt sid
    sid="$(printf '%s' "$INPUT" | jq -r '.session_id // empty' 2>/dev/null)"
    valid_sid "$sid" || return 0
    # PostToolUse: the output in tool_response; PostToolUseFailure (the Bash call failed after
    # the post, e.g. a later command of the same line): the output in error
    ids="$(printf '%s' "$INPUT" | jq -r '
        select((.tool_name // "") == "Bash")
        | ((.tool_response | if type == "object" then (.stdout // "") elif type == "string" then . else "" end),
           (.error // "" | strings))
        | strings | split("\n")[]
        | (capture("^post: queued for .* \\(msg (?<id>[0-9a-f]{16})\\)$")
           // capture("^post: msg (?<id>[0-9a-f]{16}); ")) | .id' 2>/dev/null | awk '!seen[$0]++')"
    for id in $ids; do
        case "$id" in *[!0-9a-f]*|"") continue ;; esac
        f="$BRIDGE_DIR/sent/$id.json"
        [ -f "$f" ] && [ ! -L "$f" ] || continue
        # one field per line: session, to, kind, id (newlines flattened), the text as JSON
        fields="$(jq -r 'select((.text | type) == "string")
            | ([.session, .to, .kind, .id] | map(tostring | gsub("[\r\n]"; " "))[]), (.text | tojson)' \
            "$f" 2>/dev/null)"
        { IFS= read -r sess; IFS= read -r to; IFS= read -r kind; IFS= read -r mid; IFS= read -r txt; } <<<"$fields"
        # a post for another session (post --session <other>) is shown there, not here
        [ "$sess" = "$sid" ] || continue
        rm -f -- "$f" 2>/dev/null
        [ "$mid" = "$id" ] && [ -n "$txt" ] || continue
        sent_add "$(sent_block "$to" "$kind" "$id" "$txt")"
    done
    return 0
}

main() {
    case "$MODE" in
        ask|permission|stop) ;;
        sent)
            INPUT="$(cat 2>/dev/null || true)"
            # cheap exit for every other Bash call
            case "$INPUT" in *'post: '*) ;; *) return 0 ;; esac
            command -v jq >/dev/null 2>&1 || return 0
            sent_posts
            return 0 ;;
        *) return 0 ;;
    esac
    INPUT="$(cat 2>/dev/null || true)"
    [ -n "$INPUT" ] || return 0
    command -v jq >/dev/null 2>&1 || return 0
    if [ "$MODE" = stop ] && [ -d "$BRIDGE_DIR/pending" ]; then
        SID="$(printf '%s' "$INPUT" | jq -r '.session_id // empty' 2>/dev/null)"
        valid_sid "$SID" && bridge_capture
    fi
    mirror_maybe_on || return 0
    CMD="$(mirror_command)" || return 0
    [ -n "${CMD//[[:space:]]/}" ] || return 0
    SID="$(printf '%s' "$INPUT" | jq -r '.session_id // empty' 2>/dev/null)" || return 0
    valid_sid "$SID" || return 0
    local cwd_in
    cwd_in="$(printf '%s' "$INPUT" | jq -r '.cwd // empty' 2>/dev/null)"
    BASE="$(jq -n -c --arg s "$SID" --arg c "$cwd_in" \
        --arg t "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '{session_id: $s, cwd: $c, ts: $t}')"
    OWNER_PRESENT=0
    owner_present && OWNER_PRESENT=1
    PERM_WINDOW="${CREDO_REMOTE_MIRROR_PERM_WINDOW:-600}"
    case "$PERM_WINDOW" in
        ""|*[!0-9]*) PERM_WINDOW=600 ;;
    esac
    case "$MODE" in
        ask) ask_lines ;;
        permission) permission_lines ;;
        stop) stop_events ;;
    esac | while IFS= read -r line; do dispatch "$line"; done
    return 0
}

main
# the one hook output of this run (#240): what was sent, as a systemMessage
[ -n "$SENT_MSG" ] && jq -n -c --arg m "$SENT_MSG" '{systemMessage: $m}' 2>/dev/null
exit 0
