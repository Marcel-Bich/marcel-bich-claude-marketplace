# credo-remote-mirror-redact.jq - masks secret-looking text in a mirror event (credo item #146).
#
# Input: one {key, window, event} line from credo-remote-mirror.sh. Output: the event
# alone, with every string value masked (summaries, questions, headings, blocker texts,
# replies, identifiers). Run as: jq -c -f credo-remote-mirror-redact.jq
#
# Fail-closed: a jq error prints nothing, and the hook then sends nothing.
#
# Rules, applied in this order:
#   1. PEM private key bodies. The lines between a "-----BEGIN ... PRIVATE KEY-----" line and
#      its END line become "***"; the BEGIN and END lines stay. Without an END line the body
#      is masked to the end of the text.
#   2. auth headers and cookies: Authorization / X-API-Key / Cookie ... value
#   3. Bearer tokens: "Bearer <token>"
#   4. NAME=value, NAME = value or "password: value" where NAME holds token, secret, password,
#      passwd, pwd, api key, credential, private key
#   5. --password / --passwd / --pass / --token / --secret / --api-key with a space value
#   6. -p password of a database or ssh client (mysql, psql, sshpass, mongo, redis-cli ...)
#   7. user:password@host in URLs
#   8. provider token prefixes (ghp_, github_pat_, xox*-, sk-)
#   9. runs of 32 or more letters, digits and + _ = - that hold both a letter and a digit
#      (hex hashes, base64 secrets; plain words, paths and short hashes are left alone).
#      A credo canonical peer name (`harness`--`kind`--`name`+hex, with or without
#      backticks, every part at most 40 characters) is a name, not a secret, and stays.
# Masked parts become "***"; the surrounding text stays readable.

# pem runs on a whole string first (see scrub), so a key cut by a block boundary is still masked.
def pem:
  gsub("(?i)(?<b>-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----)[\\s\\S]*?(?:(?<e>-----END [A-Z0-9 ]*PRIVATE KEY-----)|\\z)"; "\(.b)\n***\(if .e == null then "" else "\n" + .e end)");

# credo canonical peer name (rule 9 exception): `harness`--`kind`--`name`+<hex tail>, with or
# without backticks; the tail is 4-8 hex of a remote identity or a session's sid-short
# (a-e-4-8-d8). A part is a backticked name or a run of letters, digits and . _ ( ) @ : with
# single hyphens; the name must end at the tail. Atomic groups keep the match linear.
def canon:
  "(?>`[^`\\n]{1,40}`|[\\p{L}\\p{N}._()@:]+(?:-[\\p{L}\\p{N}._()@:]+)*)"
  | "\(.)(?:--\(.))+\\+(?>(?:[0-9a-f]-?){3,11}[0-9a-f])(?![A-Za-z0-9+_=-])";
# only names whose parts hold at most 40 characters each (credo's display-name limit) stay;
# a longer part is masked like any other long run
def canon_ok:
  .[:rindex("+")] | split("`") | join("") | split("--") | all(length <= 40);

def redact:
  pem
  | gsub("(?i)(?<p>authorization|x-api-key|api[-_]?key|cookie)(?<s>\\s*[:=]\\s*(?:bearer\\s+|basic\\s+|token\\s+)?)[^\\s\"']+"; "\(.p)\(.s)***")
  | gsub("(?i)(?<p>\\bbearer\\s+)[A-Za-z0-9._~+/=-]+"; "\(.p)***")
  | gsub("(?i)(?<p>[a-z0-9_.-]*(token|secret|passw(or)?d|passwd|pwd|apikey|api[_-]key|credential|private[_-]?key)[a-z0-9_.-]*\\s*=\\s*)[^\\s\"']+"; "\(.p)***")
  | gsub("(?i)(?<p>\\b(token|secret|passw(or)?d|passwd|api[_-]key)\\s*:\\s*)(?!\\*)[^\\s\"']+"; "\(.p)***")
  | gsub("(?i)(?<p>--?(password|passwd|pass|token|secret|api-?key)\\s+)(?!-)[^\\s\"']+"; "\(.p)***")
  | gsub("(?i)(?<p>\\b(mysql|mariadb|mysqldump|psql|sshpass|mongosh?|redis-cli)\\b[^|;&\\n]*?\\s-p\\s?)(?!-)[^\\s\"']+"; "\(.p)***")
  | gsub("(?<p>://[^/\\s:@]+:)[^/\\s@]+(?=@)"; "\(.p)***")
  | gsub("\\b(?:ghp|gho|ghu|ghs|ghr|github_pat|xox[abprs]|sk)[-_][A-Za-z0-9_-]{12,}"; "***")
  | gsub("(?<c>" + canon + ")|"
         + "(?=[A-Za-z0-9+_=-]*[0-9])(?=[A-Za-z0-9+_=-]*[A-Za-z])[A-Za-z0-9+_=-]{32,}";
         if .c != null and (.c | canon_ok) then .c else "***" end);

# a long string (a remote chat reply of up to 1 MiB) is masked in blocks of 200 lines: jq 1.6
# gsub slows down with the number of matches times the string length, so a whole-string pass
# over a long text with many matches would take minutes, and one pass per line costs too many
# calls. Short strings keep the whole-string pass (a key and its value split over two lines
# are masked there, in a long one only inside the same block).
def blocks: split("\n") as $l | [range(0; $l | length; 200) as $i | $l[$i:($i + 200)] | join("\n")];
def scrub: walk(if type == "string"
                then (if length > 20000 then (pem | blocks | map(redact) | join("\n")) else redact end)
                else . end);

# Identifier fields the sink needs to route an event are never masked (a session id is a
# UUID and would otherwise hit rule 8). They are set by the hook, not by free text. sha256 is
# the hook's digest of the full command of a cut permission summary: 64 hex characters, which
# rule 8 would mask.
def ids: ["type", "session_id", "ts", "tool_use_id", "chat_id", "agent_type", "agent_id", "sha256"];

.event // empty
| . as $ev
| ((with_entries(select(.key as $k | ids | index($k) | not)) | scrub)
   + ($ev | with_entries(select(.key as $k | ids | index($k)))))
# a permission summary changed by the masking is flagged, so a sink knows the shown text is
# not the exact command (it binds the exact command by sha256 instead)
| if ($ev.type == "permission" and has("summary") and .summary != $ev.summary)
  then . + {masked: true} else . end
