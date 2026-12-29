#!/usr/bin/env bash
# Tests for scripts/delete-guard.sh.
#
# SAFETY: the hook only ANALYSES command text; no test command is ever executed.
# Every path a test names lives in a fresh mktemp directory with a fake HOME inside
# it, so even a hook bug could not touch real data. The only things created on disk
# are that directory, a few empty subdirectories and symlinks INSIDE it.
set -u

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$HERE/delete-guard.sh"

T="$(mktemp -d)"
case "$T" in /tmp/?*) ;; *) echo "refusing: mktemp gave $T"; exit 1 ;; esac
trap 'rm -rf -- "$T"' EXIT
FH="$T/home/u"                      # fake HOME
mkdir -p "$FH/proj/sub" "$T/plain/dir" "$T/repo/.git" "$T/scratch"   # repo: a whole repository root (hard); scratch: temp
ln -s "$FH" "$T/lnk"                # /tmp/... symlink pointing at the (fake) home
ln -s "$T/plain" "$T/oklnk"         # harmless symlink inside the temp dir

PASS=0
FAIL=0
# run <cwd> <command> -> prints "deny" or "allow"
run() {
    local out
    out="$(jq -n --arg c "$2" --arg d "$1" '{tool_name: "Bash", tool_input: {command: $c}, cwd: $d}' |
        HOME="$FH" CLAUDE_MB_DOGMA_ENABLED=true CLAUDE_MB_DOGMA_PROTECTED_MOUNTS="${PM:-}" bash "$HOOK" 2>/dev/null)"
    case "$out" in *'"deny"'*) echo deny ;; *) echo allow ;; esac
}
expect() { # want cwd command
    local got
    got="$(run "$2" "$3")"
    if [ "$got" = "$1" ]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); printf 'FAIL want %s got %s: %s (cwd %s)\n' "$1" "$got" "$3" "$2"; fi
}

# --- classic protected targets
expect deny  "$T" "rm -rf /"
expect deny  "$T" "rm -rf /home"
expect deny  "$T" "rm -rf /home/someone"
expect deny  "$T" "rm -rf /home/someone/docs"
expect allow "$T" "rm -rf /home/someone/docs/old"
expect deny  "$T" "rm -rf ~"
expect deny  "$T" "rm -rf \$HOME"
expect deny  "$T" "rm -rf ~/.ssh"
expect allow "$T" "rm -rf ~/proj/sub"
expect deny  "$T" "rm -rf /usr"
expect deny  "$T" "rm -rf /tmp"
expect deny  "$T" "rm -rf ."
expect allow "$T" "rm -f $T/plain/a.txt"
expect allow "$T/plain" "rm -rf dir"

# --- symlink under /tmp pointing at the home
expect deny  "$T" "rm -rf $T/lnk/"

# --- temporary roots: deletes inside pass, the root itself and the home below it do not
expect allow "$T" "rm -rf /mnt/c/Users/me/AppData/Local/Temp/abc"
expect deny  "$T" "rm -rf /mnt/c/Users/me/AppData/Local/Temp"
expect allow "$T" "rm -rf /var/tmp/dogma-fixture.log"
expect deny  "$T" "rm -rf $FH/proj"
expect deny  "$T" "rm -rf /tmp"
expect deny  "$T" "rm -rf $T/lnk/*"
expect deny  "$T" "rm -rf $T/lnk/proj"
expect allow "$T" "rm -rf $T/lnk"          # rm removes only the link itself
expect allow "$T" "unlink $T/lnk"
expect deny  "$T" "shred -u $T/lnk"        # shred writes through the link
expect allow "$T" "mv $T/lnk $T/plain/moved-link"
expect deny  "$T" "rm -rf lnk/proj"
expect deny  "$T/plain" "cd $T && rm -rf lnk/proj"
expect allow "$T" "rm -rf $T/oklnk/dir"
# ".." after a link component resolves against the link target (lnk/.. is $T/home)
expect deny  "$T" "rm -rf $T/lnk/../u"
expect deny  "$T" "rm -rf lnk/../u"
expect deny  "$T" "unlink $T/lnk/../u/.bashrc"
expect deny  "$T" "mv $T/lnk/../u $T/plain/x"
expect allow "$T" "rm -rf $T/oklnk/../plain/dir"
# a component before ".." that does not exist yet: where ".." leads is unknown (unsure, not a hard deny)
expect allow "$T" "mv $T/lnk $T/later && rm -rf $T/later/../u"
expect allow "$T" "rm -rf $T/nope/../plain/dir"
# env/sudo/doas options by the shared parser (working directory of the wrapped command)
expect deny  "$T" "env --chdir=$FH rm -rf proj"
expect deny  "$T" "env -iC $FH rm -rf proj"
expect deny  "$T" "env -S '-C $FH' rm -rf proj"
expect deny  "$T" "sudo -D$FH rm -rf proj"
expect deny  "$T" "sudo --chd $FH rm -rf proj"
# an unknown option or a login shell makes the working directory unknown: relative targets are unsure
expect allow "$T" "env --frobnicate x rm -rf proj"
expect allow "$T" "env -C $T/plain rm -rf dir"
expect allow "$T" "sudo -u root rm -rf $T/plain/dir"
expect allow "$T" "env -C $FH true; rm -rf $T/plain/dir"
# env -S is split like GNU env (\_ separates words); a login starts in the target home
expect deny  "$T" "env -S 'rm\\_-rf\\_$FH'"
expect deny  "$T" "env -S '-C\\_$FH rm -rf proj'"
expect deny  "$T" "env -S 'rm\\_-rf\\_\\q$FH'"
expect allow "$T" "sudo -i rm -rf proj"
expect allow "$T" "sudo -iu root rm -rf proj"
expect allow "$T" "env -S 'rm\\_-rf\\_$T/plain/dir'"
# POSIXLY_CORRECT: the options end at the first operand, so "-t ~" are sources
expect deny  "$T" "POSIXLY_CORRECT=1 mv $T/plain/a -t ~ $T/plain/b"
expect deny  "$T" "mv $T/plain/a -t ~ $T/plain/b"
expect deny  "$FH/proj" "rm -rf ../.."
expect deny  "$FH" "rm -rf proj"

# --- find
expect deny  "$T" "find $T/lnk -delete"
# find -L follows links while deleting: the start points are checked, the rest is unsure
expect allow "$T" "find -L $T/plain -delete"
expect allow "$T" "find $T/plain -follow -name x -delete"
expect allow "$T" "find $T/plain -name '*.tmp' -delete"
expect deny  "$T" "find ~ -name x -exec rm {} \\;"

# --- unresolvable targets: no hard denial since v1.46 (the delete setting decides, see the
# permission section below); a shell variable that is not resolved for sure is "unsure"
expect allow "$T" "rm -rf \"\$NOPE_UNSET_VAR\""
expect allow "$T" "rm -rf \$(cat list.txt)"
expect allow "$T" "rm -rf \`cat list.txt\`"
expect allow "$T" "eval \"rm -rf \$X\""
expect allow "$T" "find . -name '*.o' | xargs rm"
expect allow "$T" "D=\$(mktemp -d); touch \"\$D/a\"; rm -rf \"\$D\""
expect deny  "$T" "D=\$(mktemp -d); D=\$HOME; rm -rf \"\$D\""   # D=\$HOME: HOME is a candidate of D
expect deny  "$T" "bash -c 'rm -rf ~/.config'"

# --- mv sources
expect deny  "$T" "mv ~/.ssh $T/plain/x"
expect allow "$T" "mv $T/plain/dir $T/plain/dir2"

# --- symlink creation onto protected targets
expect deny  "$T" "ln -s ~ $T/l2"
expect deny  "$T" "ln -sf \$HOME/.ssh $T/l3"
expect deny  "$T" "ln -s / $T/root"
expect deny  "$T" "ln -s /etc $T/etc"
expect allow "$T" "ln -s /usr/bin/python3 $T/py"
expect allow "$T" "ln -s $T/plain $T/l4"
expect deny  "$T" "cp -s ~/proj $T/cp"
expect deny  "$T" "python3 -c \"import os; os.symlink(os.path.expanduser('~'), '$T/x')\""

# --- unrelated commands stay untouched
expect allow "$T" "cat /etc/hosts"
expect allow "$T" "ls -la ~"
expect allow "$T" "git rm --cached file.txt"
expect allow "$T" "echo done"

# --- everyday commands must not trip it
expect allow "$T" "grep -n \"^<rules>\" -A9 CLAUDE/CLAUDE.git.md | head -12"
expect allow "$T" "git log --format='<%h>' -3"
expect deny  "$T" "rm -rf \"unbalanced ~/x"
expect allow "$T" "rm -rf $T/plain/dir 2>/dev/null"
expect allow "$T/plain" "find . -name '*.pyc' -delete"
expect allow "$T" "ls $T/plain >/dev/null 2>&1"
expect deny  "$T" "echo x > /etc/passwd"
expect deny  "$FH" "find . -delete"

# --- parser cases (subshells, groups, pushd, combined -c, git clean, ${...})
expect deny  "$T" "(cd ~; rm -rf proj)"
expect deny  "$T" "{ rm -rf ~/proj; }"
expect deny  "$T" "pushd ~ && rm -rf proj"
expect deny  "$T" "bash -lc \"rm -rf ~/proj\""
expect deny  "$FH" "git clean -fdx"
expect allow "$T/plain" "git clean -fdx"
expect deny  "$FH" "rm -rf \"\$PWD\""
# a parameter expansion is not resolved for sure (unsure)
expect allow "$T" "rm -rf \${HOME%/}"

# --- legacy destructive rules kept
expect deny  "$T" "dd if=/dev/zero of=/dev/sda"
expect deny  "$T" "chmod -R 777 /etc"
# an ordinary project folder elsewhere in the command is no critical target, a system tree still is
expect allow "$T" "cd /srv/data/app && chmod -R a+rX build"
expect allow "$T" "ssh box-1 'D=/opt/bin/docker; cd /srv/data/app && chmod -R a+rX build && \$D ps'"
expect deny  "$T" "cd /srv/data/app && chmod -R 777 /etc"
expect deny  "$T" "chmod -R u+w build; chown -R u:u /usr/lib"
expect deny  "$T" "cd /etc && chmod -R 777 ."
expect deny  "$T" "D=/etc; chmod -R 777 \$D"
expect deny  "$T" "echo /etc | xargs chmod -R 777"
expect deny  "$T" "find /etc -exec chmod -R 777 {} +"
expect deny  "$T" "for d in /etc /usr; do chmod -R 777 \"\$d\"; done"
expect deny  "$T" "chmod -R 777 \$HOME"
expect deny  "$T" "ssh box-1 'chmod -R 777 /etc'"
expect allow "$T" "cd /home/u/proj/a && chmod -R u+w build"
expect deny  "$T" "cd /etc/ssl && chmod -R 777 private"
expect deny  "$T" "(cd /etc; chmod -R 777 ssl)"
expect deny  "$T" "cd /usr && chmod -R 777 lib"
expect deny  "$T" "sudo -D /etc chmod -R 777 ssl"
expect deny  "$T" "env -C /etc chown -R u ssl"
expect deny  "$T" "D=/etc && cd \$D && chmod -R 777 ssl"
expect deny  "$T" "bash -c 'cd /etc && chmod -R 777 ssl'"
expect deny  "$T" "ssh box-1 'cd /usr/lib && chmod -R 777 python3'"
expect deny  "$T" "cd /mnt/c/Windows && chmod -R 777 System32"
expect deny  "$T" "cd ~ && chmod -R 777 .ssh"
expect deny  "$T" "cd /home/u/proj/a && cd ../.. && chmod -R 777 .ssh"
expect deny  "$T" "cd /home/u/proj/a && chmod -R 777 ../../.ssh"
expect allow "$T" "make; cd /srv/data/app &&
  chmod -R u+w build
make"
# after a pipe or "||" the cd may not count for the chmod, also across a line break or a comment
expect deny  "$T" "true |
cd /srv/data/app && chmod -R 777 etc"
expect deny  "$T" "true | # c
cd /srv/data/app && chmod -R 777 etc"
expect deny  "$T" "echo \\
cd /srv/data/app && chmod -R 777 etc"
expect deny  "$T" "cd /home/u/proj/a
chmod -R u+w build"
expect deny  "$T" "cat <<E | sh
cd /srv/data/app && chmod -R u+w build
E"
# a backslash, a comment after ")" or a carriage return can hide the pipe or the line end from the guard
expect deny  "$T" $'cd; mkdir x || \\\n# go on\ncd /srv/data/app && chmod -R go+w Documents'
expect deny  "$T" $'cd; true | \\\n\ncd /srv/data/app && chmod -R 777 Documents'
expect deny  "$T" $'cd; echo \\>|\ncd /srv/data/app && chmod -R 777 Documents'
expect deny  "$T" $'cd; echo \\ #|\ncd /srv/data/app && chmod -R 777 Documents'
expect deny  "$T" $'cd; echo \\;#|\ncd /srv/data/app && chmod -R 777 Documents'
expect deny  "$T" $'cd(\\\n){ :; }\ncd\ncd /srv/data/app && chmod -R 777 Documents'
expect deny  "$T" $'(true)#; cd /srv/data/app &&\nchmod -R 777 etc'
expect deny  "$T" $'cd /srv/data/app &&\r\nchmod -R 777 etc'
expect deny  "$T" "BASH_ALIASES[cd]=true; cd /srv/data/app && chmod -R 777 etc"
expect deny  "$T" "ssh box-1 'chmod -R 777 ~/mnt/c/Windows/System32'"
expect deny  "$T" "ssh box-1 'chmod -R 777 ~/home/u'"
expect deny  "$T" "cd /mnt/c/Config.Msi/a && chmod -R 777 b"
# a "#" that is no comment does not hide the pipe behind it
expect deny  "$T" $'cd; echo `ls # x` |\ncd /srv/data/app && chmod -R 777 Documents'
expect deny  "$T" $'cd; test -n "${x%%" #"*}" ||\ncd /srv/data/app && chmod -R 777 Documents'
expect deny  "$T" $'cd; ((x=1 #2)) |\ncd /srv/data/app && chmod -R 777 Documents'
expect deny  "$T" $'cd; echo "${x:-"\'"}" | # \'\ncd /srv/data/app && chmod -R 777 Documents'
# only the understood forms pass: a longer command keeps the old rule
expect deny  "$T" "cd /srv/data/app && chmod -R u+w build && echo $(printf 'x%.0s' {1..10000})"
expect_lines() { # want, commands on stdin (one per line)
    local line
    while IFS= read -r line; do
        case "$line" in ""|"#"*) ;; *) expect "$1" "$T" "$line" ;; esac
    done
}
expect_lines deny <<'LINES'
# Windows folders with a blank
cd "/mnt/c/Program Files/Git" && chmod -R 777 x
cd "/mnt/c/Program Files/Git" && chmod -R 777 .
cd '/mnt/c/Program Files (x86)/App' && chmod -R 777 x
cd "/mnt/c/Users/Max Muster/AppData/Roaming" && chmod -R 777 x
cd "/mnt/c/Users/Max Muster/.ssh" && chmod -R 777 x
D="/mnt/c/Program Files/Git"; cd $D && chmod -R 777 x
env -C "/mnt/c/Program Files/Git" chmod -R 777 x
ln -s "/mnt/c/Program Files/Git" l && chmod -R 777 l/x
(cd "/mnt/c/Program Files/Git"; chmod -R 777 x)
ssh box-1 'cd "/mnt/c/Program Files/Git" && chmod -R 777 x'
# the Windows home, its parent and the system folders of a drive, whatever the case
cd /mnt/c/Users && chmod -R 777 u
cd /mnt/c/Users/u && chmod -R 777 .
cd /mnt/c/Users/u && chmod -R 777 Documents
cd '/mnt/c/Users/Max Muster' && chmod -R 777 AppData
cd /mnt/c/Boot && chmod -R 777 x
cd "/mnt/c/System Volume Information" && chmod -R 777 x
cd /mnt/c/users/U/APPDATA/Local && chmod -R 777 x
cd /mnt/c/WINDOWS/System32 && chmod -R 777 x
cd /mnt/c/Windows.old/a && chmod -R 777 x
cd /mnt/c/Users/u/Documents/WindowsPowerShell && chmod -R 777 Modules
cd /home/u && chmod -R 777 proj
# a double slash
cd //etc && chmod -R 777 ssl
cd ///etc && chmod -R 777 ssl
cd //usr/lib && chmod -R 777 python3
cd //home/u/.ssh && chmod -R 777 x
# a path next to a colon or another suffix
docker run -v /etc:/host img chmod -R 777 /host/ssl
docker run --rm -v /home/u:/work/h img chown -R 1000:1000 /work/h
docker run -v /root:/work/h img chown -R 1000:1000 /work/h
docker run -v /home:/work/h img chown -R 1000:1000 /work/h
docker run -v /lib64:/work/h img chown -R 1000:1000 /work/h
docker run -v /mnt/c:/work/h img chown -R 1000:1000 /work/h
docker run -v /mnt/c/Windows:/work/h img chown -R 1000:1000 /work/h
docker run -v /:/srv/data/app img sh -c 'cd /srv/data/app && chmod -R 777 etc'
CDPATH=/srv/a/b:/etc; cd ssl && chmod -R 777 private
D=/etc:x; cd ${D%:x} && chmod -R 777 ssl
D=/etc.x; cd ${D%.x} && chmod -R 777 ssl
D=/etc-x; cd ${D%-x} && chmod -R 777 ssl
# dot globs and another user's home
cd /home/u/proj && chmod -R 777 .*
cd /home/u/proj && chmod -R 777 .?
cd /home/u/proj && chmod -R 777 ./.*
cd /home/u/proj/a && chmod -R 777 ~root
cd /home/u/proj/a && chmod -R 777 ~u
cd /srv/data/app && ls; cd ~root && chmod -R 777 x
# the cd is no command, may not have run, or does not link to the chmod
echo cd /srv/data/app && chmod -R 777 etc
echo \; cd /srv/data/app && chmod -R 777 etc
echo 'a 'cd /srv/data/app && chmod -R 777 etc
true || cd /srv/data/app && chmod -R 777 etc
false | cd /srv/data/app && chmod -R 777 etc
cd /srv/data/app; chmod -R 777 etc
(cd /srv/data/app) && chmod -R 777 etc
cd /srv/data/app && cd / && chmod -R 777 etc
ssh box-1 cd /srv/data/app && chmod -R 777 etc
ssh box-1 echo 'cd /srv/data/app && chmod -R 777 etc'
# cd, ~ or a folder gets another meaning
cd() { builtin cd /; }; cd /srv/data/app && chmod -R 777 etc
alias cd=true; cd /srv/data/app && chmod -R 777 etc
HOME=/; cd ~/proj/ssl && chmod -R 777 private
ssh box-1 'cd ~/etc/ssl && chmod -R 777 private'
ln -s / /srv/data/app/l; cd /srv/data/app && chmod -R 777 l
mount --bind / /srv/data/app/m; cd /srv/data/app && chmod -R 777 m
# targets and options that are not plain, a second chmod
cd /srv/data/app && chmod -R 777 build'/../../../etc'
cd /srv/data/app && chmod -R 777 build -L
cd /srv/data/app && chmod -R 777 build; chmod -R 777 "$D"
cd /srv/data/app && chmod -R 777 build | xargs chmod -R 777
cd /srv/data/app && chmod -R 777 build && find . -exec chmod -R 777 {} +
cd /home/u/proj && chmod -R 777 ./
chmod -R 777 /srv/data/app
# harmless, but outside the understood forms on purpose
cd /home/u/my\ proj/a && chmod -R u+w build
cd /home/u/proj/a && git commit -m 'chmod -R fix for /etc'
cat /etc/hosts; cd /srv/data/app && chmod -R u+w build
cd /srv/data/app && python3 x.py && chmod -R u+w build
LINES
expect_lines allow <<'LINES'
cd /srv/data/app && chmod -R u+w build 2>/dev/null
cd /srv/data/app && chmod -R u+w build >/dev/null 2>&1 || true
chmod -R u+w /home/u/proj/a/build
chmod -R a+rX /srv/data/app/build
cd /srv/data/app && chown -R $USER build
cd /srv/data/app && chown -R "$(id -u):$(id -g)" build
cd /srv/data/app && /bin/chmod -R u+w build
cd /srv/data/app && sudo chown -R u:u ./build src/lib
cd /srv/data/app && mkdir -p b && tar -xf /tmp/x.tgz -C b && chmod -R a+rX b && chown -R u:u b
cd /mnt/c/Users/u/work/proj && chmod -R u+w build
(cd "/srv/data/app" && chmod -R u+w build)
ssh -p 22 u@box-1 "cd /srv/data/app && chmod -R u+w build" 2>/dev/null
bash -c 'cd /srv/data/app && chmod -R u+w build'
LINES
# a declared mount stays protected below /srv and /opt too, also when the target holds it
PM="/srv/decl:/opt/decl:/srv/data/app/m/deep"
expect_lines deny <<'LINES'
cd /srv/decl/a && chmod -R 777 b
cd /opt/decl/a/b/c && chmod -R 777 x
cd /srv/data/app && chmod -R 777 m
LINES
expect allow "$T" "cd /srv/data/app && chmod -R u+w build"
PM=""
expect deny  "$T" "rsync -a --delete $T/plain/ ~/"

# --- python under an import alias is the same call; the bare words stay no deletion
expect deny  "$T" "python3 -c \"import os as o; o.remove('/home/u/.bashrc')\""
expect allow "$T" "python3 -c \"import os as o; o.removedirs('/home/u/a/b')\""  # depth 4: follows the setting
expect deny  "$T" "python3 -c \"import os as o; o.remove(o.path.expanduser('~/.bashrc'))\""
expect deny  "$T" "python3 -c \"import shutil as s; s.move('/home/u/git', '/tmp/x')\""
expect deny  "$T" "python3 -c \"import shutil as s; s.rmtree('/home/u/git')\""
expect deny  "$T" "python3 -c \"import os; o = os; o.unlink('/home/u/.bashrc')\""
expect deny  "$T" "python3 -c \"from os import remove as r; r('/home/u/.bashrc')\""
expect allow "$T" "python3 -c \"import os as o; print(o.path.expanduser('~/x'))\""
expect allow "$T" "python3 -c \"import shutil as s; s.copy('/home/u/a', '/home/u/b')\""

# --- redirects: ">" and ">>" onto startup and persistence files, plain appends pass
expect deny  "$T" "echo x > ~/.bashrc"
expect deny  "$T" "echo x >> ~/.bashrc"
expect deny  "$T" "echo x >> ~/.profile"
expect deny  "$T" "echo x >> $FH/.zshrc"
expect deny  "$T" "echo x >> ~/.config/fish/config.fish"
expect deny  "$T" "echo x >> /etc/hosts"
expect allow "$T" "echo x >> ~/notes.md"
expect allow "$T" "echo x >> ~/proj/notes.md"
expect allow "$T" "echo x >> $T/plain/log.txt"
# quotes inside the target, a relative target after cd, tee -a
expect deny  "$T" "echo x >> \"\$HOME\"/.bashrc"
expect deny  "$T" "echo x >> ~/\".bashrc\""
expect deny  "$T" "echo x >> ~/'.bashrc'"
expect deny  "$T" "echo x > \"\$HOME\"/.bashrc"
expect deny  "$T" "cd ~ && echo x >> .bashrc"
expect deny  "$T" "cd ~; echo x >> ./.bashrc"
expect deny  "$T" "cd ~ && echo x >> .config/fish/config.fish"
expect deny  "$T" "echo x | tee -a ~/.bashrc"
expect deny  "$T" "echo x | tee -a $FH/.profile"
expect allow "$T" "cd ~ && echo x >> notes.md"
expect allow "$T" "echo x | tee -a ~/proj/notes.md"
expect allow "$T" "echo x | tee -a $T/plain/log.txt"
# WSL drives: only /mnt, /mnt/<x> and the first level below stay critical
expect allow "$T" "echo x > /mnt/c/somewhere/project/.bench/results/x.log"
expect allow "$T" "echo x >> /mnt/c/somewhere/project/.bench/results/x.log"
expect deny  "$T" "echo x > /mnt/c"
expect deny  "$T" "echo x > /mnt/c/somewhere"
expect deny  "$T" "echo x >> /mnt/c/Users/me/.bashrc"
# WSL drives: persistence and system paths below a drive stay critical (truncate and append)
expect deny  "$T" "echo x > /mnt/c/Users/me/AppData/Roaming/Microsoft/Windows/Start\\ Menu/Programs/Startup/a.bat"
expect deny  "$T" "echo x >> /mnt/c/Users/me/AppData/Local/a/b/c.txt"
expect deny  "$T" "echo x > /mnt/c/Windows/System32/drivers/etc/hosts"
expect deny  "$T" "echo x >> /mnt/c/Windows/System32/drivers/etc/hosts"
expect deny  "$T" "echo x > /mnt/c/ProgramData/a/b/c.txt"
expect deny  "$T" "echo x > \"/mnt/c/Program Files/App/sub/x.cfg\""
expect deny  "$T" "echo x >> \"/mnt/c/Program Files (x86)/App/sub/x.cfg\""
expect deny  "$T" "echo x > /mnt/c/Users/me/Documents/PowerShell/profile.ps1"
expect deny  "$T" "echo x >> /mnt/c/Users/me/Documents/WindowsPowerShell/profile.ps1"
expect deny  "$T" "echo x > /mnt/c/Users/me/NTUSER.DAT"
expect allow "$T" "echo x > /mnt/c/Users/me/workspace/proj/out.txt"
expect allow "$T" "echo x >> /mnt/c/Users/me/Documents/notes/a/b.txt"
# a mount the user declares is protected for redirects at any depth; a Windows drive keeps the rule above
PM="/mnt/vault:/mnt/c"
expect deny  "$T" "echo x > /mnt/vault/a/b/c/x.txt"
expect deny  "$T" "echo x >> /mnt/vault/a/b/c/x.txt"
expect deny  "$T" "echo x | tee /mnt/vault/a/b/c/x.txt"
expect allow "$T" "echo x > /mnt/nas/share2/a/b/c/x.txt"
expect allow "$T" "echo x > /mnt/c/Users/me/workspace/proj/out.txt"
PM=""
# an undeclared network share: redirects below it stay ordinary
expect allow "$T" "echo x > /mnt/nas/share/a/b/c/x.txt"

# --- deletes below /mnt and /media: the mount point, the drive and the first level below it stay protected,
# deeper project files are ordinary (file-protection.sh and the permissions decide); the Windows profile
# root and its first level follow the /home rule, Windows system and profile paths and declared mounts stay
expect allow "$T" "rm /mnt/d/data/proj/models/x.gguf"
expect allow "$T" "rm -r /mnt/d/data/proj/old"
expect allow "$T" "rm -rf /media/usb/x/y/old"
# a network share or USB stick (any filesystem, not declared): the mount point and the levels down to
# depth 4 stay refused, deeper files are ordinary. These results do not depend on the host's
# /proc/self/mounts: a mount point up to depth 4 is refused by the depth rule anyway
expect allow "$T" "rm /mnt/nas/share/old/x.bin"
expect deny  "$T" "rm -r /mnt/nas/share/tmpdir"
expect deny  "$T" "rm -rf /media/usb/folder/x"
expect deny  "$T" "rm -rf /mnt"
expect deny  "$T" "rm -rf /mnt/d"
expect deny  "$T" "rm -rf /mnt/d/data"
expect deny  "$T" "rm -rf /mnt/nas"
expect deny  "$T" "rm -rf /mnt/nas/share"
expect deny  "$T" "rm -rf /media/usb"
expect deny  "$T" "rm -rf /media/usb/folder"
expect deny  "$T" "rm -rf /media/usb/x"
expect deny  "$T" "rm -rf /mnt/c/Windows/x"
expect deny  "$T" "rm -rf /mnt/c/Users/alice/AppData/x"
expect deny  "$T" "rm -rf /mnt/c/Users/alice/.ssh/x"
expect deny  "$T" "rm -rf /mnt/c/Users/alice"
expect deny  "$T" "rm -rf /mnt/c/Users/alice/Documents"
expect allow "$T" "rm -rf /mnt/c/Users/alice/workspace/proj/old"
expect deny  "$T" "rm -rf /etc/x"
expect allow "$T" "rm -rf /opt/x/y/z"    # depth 4 outside the hard list: the setting decides
# a declared mount keeps its whole subtree protected; a sibling with a longer name is ordinary
PM="/mnt/vault"
expect deny  "$T" "rm -rf /mnt/vault"
expect deny  "$T" "rm -rf /mnt/vault/a/b/c/x"
expect allow "$T" "rm -rf /mnt/vault2/a/b/c/x"
PM=""
# a home that itself sits below /mnt: its home, parent and first level are hard, deeper files follow the setting
run_home() { # home command -> deny or allow
    local out
    out="$(jq -n --arg c "$2" --arg d "$T" '{tool_name: "Bash", tool_input: {command: $c}, cwd: $d}' |
        HOME="$1" CLAUDE_MB_DOGMA_ENABLED=true CLAUDE_MB_DOGMA_PROTECTED_MOUNTS="" bash "$HOOK" 2>/dev/null)"
    case "$out" in *'"deny"'*) echo deny ;; *) echo allow ;; esac
}
# a recursive chmod below the home: the project folder passes, the home and its first level do not
for cmd in "cd ~/proj && chmod -R u+w build" "cd ~/dev/app && chmod -R u+w build" "cd \$HOME/proj/a && chmod -R u+w build" \
        "cd \"\$HOME/proj/a\" && chmod -R u+w build" "chmod -R u+w ~/proj/a/build"; do
    got="$(run_home /home/u "$cmd")"
    if [ "$got" = allow ]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL want allow got $got: $cmd"; fi
done
for cmd in "chmod -R u+w ~/proj" "cd ~ && chmod -R u+w proj" "cd \"~/proj/a\" && chmod -R 777 etc"; do
    got="$(run_home /home/u "$cmd")"
    if [ "$got" = deny ]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL want deny got $got: $cmd"; fi
done
got="$(run_home /mnt/d/home-u "rm -rf /mnt/d/home-u/proj")"
if [ "$got" = deny ]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL want deny got $got: home first level below /mnt"; fi
got="$(run_home /mnt/d/home-u "rm -rf /mnt/d/home-u/proj/old")"
if [ "$got" = allow ]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL want allow got $got: home below /mnt, deeper file"; fi
got="$(run_home /mnt/d/home-u "rm -rf /mnt/d/data/proj/old")"
if [ "$got" = allow ]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL want allow got $got: project below /mnt with home below /mnt"; fi

# --- truncate only in command position; redirects inside quotes are text
expect allow "$T" "grep -n \"truncate\" /home/u/proj/a.py"
expect allow "$T" "cd /home/u/proj && grep -n truncate a.py"
expect deny  "$T" "truncate -s 0 ~/.bashrc"
expect deny  "$T" "sudo truncate -s 0 /home/u/x"
expect deny  "$T" "find /home/u/proj -exec truncate -s0 {} \\;"
expect deny  "$T" "grep -rn x /home/u/proj | xargs truncate -s 0"
expect allow "$T" "git commit -m \"fix: no longer blocks > ~/.bashrc\""
expect allow "$T" "echo \"use > ~/.bashrc carefully\""
expect allow "$T" "grep -n \"> ~/.bashrc\" notes.md"
expect allow "$T" "gh pr create --body \"\$(cat <<'EOF'
> /etc/passwd
EOF
)\""
expect allow "$T" "git commit -m \"\$(cat <<'EOF'
fix: python os.remove(~/x) is checked
EOF
)\""
expect deny  "$T" "echo x > ~/.bashrc"
expect deny  "$T" "echo \"a\" \"b\" > ~/.bashrc"
expect deny  "$T" "echo \"done\"; echo x > ~/.bashrc"
expect deny  "$T" "cat <<'EOF' > $T/plain/f
don't
EOF
echo 'a' 'b' > ~/.bashrc"

# --- a heredoc piped into a subshell reaches the shell inside it
expect deny  "$T" "cat <<'EOF' | (sh)
rm -rf ~
EOF"
expect deny  "$T" "cat <<'EOF' | ( bash -s )
rm -rf ~
EOF"
expect deny  "$T" "cat <<'EOF' | (sh) > /dev/null
rm -rf ~
EOF"
expect allow "$T" "cat <<'EOF' | (wc -l)
line
EOF"

# --- heredoc bodies: data only when the output goes to a normal file or /dev/null
expect allow "$T" "cat > $T/plain/c.sh <<'EOF'
rm -rf \"\${VAR:?}\"
EOF"
expect allow "$T" "cat > $T/plain/c.sh <<'EOF'
rm -rf \\
  \"\${VAR:?}\"
EOF"
expect deny  "$T" "cat <<'EOF' > $T/plain/f
a\\
EOF
rm -rf ~
EOF"
expect deny  "$T" "cat <<'EOF' > >(sh)
rm -rf ~
EOF"
expect deny  "$T" "cat <<'EOF' > /dev/stdout
rm -rf ~
EOF"
expect deny  "$T" "cat > $T/plain/x.sh <<'EOF'
rm -rf ~
EOF
sh < $T/plain/x.sh"
expect deny  "$T" "printf 'rm -rf ~' > $T/plain/x.sh && sh -s < $T/plain/x.sh"

# --- python deletes through indirection stay blocked, plain reads and writes pass
expect deny  "$T" "python3 -c \"from os import *; remove('/home/u/.bashrc')\""
expect deny  "$T" "python3 -c \"import posix; posix.remove('/home/u/.bashrc')\""
expect deny  "$T" "python3 -c \"import os; vars(os)['remove']('/home/u/.bashrc')\""
expect deny  "$T" "python3 -c \"import os as o; getattr(o, 'remove')('/home/u/.bashrc')\""
expect deny  "$T" "python3 -c \"import os; (os).remove('/home/u/.bashrc')\""
expect deny  "$T" "python3 -c \"import sys; sys.modules['os'].remove('/home/u/.bashrc')\""
expect deny  "$T" "python3 -c \"import importlib; importlib.import_module('posix').remove('/home/u/.bashrc')\""
expect deny  "$T" "python3 -c \"exec('import os; os.remove(\\\"/home/u/.bashrc\\\")')\""
expect allow "$T" "python3 -c \"import os; p = '/home/u/proj/d.json'; os.replace(p + '.tmp', p)\""
expect allow "$T" "python3 -c \"import importlib; print(importlib.import_module('json'))\""
expect deny  "$T" "python3 -c \"import os; os.replace('/tmp/x', '/home/u/.config/git/config')\""

# --- a heredoc body is data only when cat, tee or the interpreter is the real one
expect deny  "$T" "cat() { sh; }; cat > $T/plain/f.txt <<'EOF'
rm -rf ~
EOF"
expect deny  "$T" "alias tee=sh
tee $T/plain/f.txt <<'EOF'
rm -rf ~
EOF"
expect deny  "$T" "function cat { sh; }; cat > $T/plain/f.txt <<'EOF'
rm -rf ~
EOF"
expect allow "$T" "/bin/cat > $T/plain/c.sh <<'EOF'
rm -rf \"\${VAR:?}\"
EOF"
expect allow "$T" "cat > $T/plain/c.sh <<'EOF'
cleanup() {
  rm -rf \"\${VAR:?}\"
}
EOF"

# --- inline code in a heredoc: symlinks onto the home, a python line continuation
expect deny  "$T" "python3 <<'EOF'
import os
os.symlink('$FH', 'link')
EOF
rm -rf link/*"
expect allow "$T" "python3 <<'EOF'
import os
os.symlink('a.txt', 'b.txt')
EOF"
expect deny  "$T" "python3 <<'PY'
import os
os.\\
remove('$FH/.bashrc')
PY"

# --- a redirect target with an unresolved variable, ANSI-C quoting, the standard streams
expect deny  "$T" "echo x > ~/\$X"
expect deny  "$T" "echo x > /etc/\$X"
expect deny  "$T" "echo x >> \$HOME/.\$X"
expect deny  "$T" "echo x > \$'/etc/hosts'"
expect deny  "$T" "echo x >> \$'$FH/.bashrc'"
expect allow "$T" "echo x > $FH/proj/\$X.log"
expect allow "$T" "echo x > \$X"
expect allow "$T" "echo x > /dev/stdout"
expect allow "$T" "echo x >> /dev/stderr"
expect allow "$T" "echo x > /dev/stdin"

# --- an append is blocked onto startup and persistence files only
expect allow "$T" "echo x >> ~/.cache/x.log"
expect allow "$T" "echo x >> ~/.local/state/app/x.log"
expect allow "$T" "echo x >> ~/.npm/_logs/run.log"
expect deny  "$T" "echo x >> ~/.ssh/config"
expect deny  "$T" "echo x >> ~/.zshenv"
expect deny  "$T" "echo x >> ~/.config/autostart/a.desktop"
expect deny  "$T" "echo x >> ~/.config/systemd/user/a.service"
expect deny  "$T" "echo x > ~/.cache/x.log"

# --- a heredoc inside $(...) inside double quotes: apostrophes in the body do not unbalance the quoting
expect allow "$T" "git commit -m \"\$(cat <<'EOF'
fix: don't crash
EOF
)\""
expect allow "$T" "git tag -a v1 -m \"\$(cat <<'EOF'
release, don't panic
EOF
)\""
expect deny  "$T" "git commit -m \"\$(cat <<'EOF'
don't
EOF
)\" && rm -rf ~"
expect deny  "$T" "git commit -m \"it's"

# --- a "#" inside ${...} is no comment: the rest of the line is code; a real comment stays one
expect deny  "$T" 'x=a; echo ${x// #/y} > /etc/hosts'
expect deny  "$T" 'echo ${x%% #*} > ~/.bashrc'
expect deny  "$T" 'echo ${x/#a/ #} > ~/.bashrc'
expect deny  "$T" 'echo ${x// #/y}; truncate -s0 /etc/hosts'
expect allow "$T" 'echo ${x// #/y} # note > ~/.bashrc'
expect allow "$T" 'echo ${x:-a} # note > ~/.bashrc'

# --- 8.3 short names of Windows system folders and the localized PowerShell profile folder
expect deny  "$T" 'echo x > /mnt/c/PROGRA~1/app/a.txt'
expect deny  "$T" 'echo x >> /mnt/c/PROGRA~2/app/a.txt'
expect deny  "$T" 'echo x > /mnt/c/Users/me/Documents/WINDOW~1/profile.ps1'
expect deny  "$T" 'echo x > /mnt/c/Users/me/OneDrive/Dokumente/WindowsPowerShell/profile.ps1'
expect allow "$T" 'echo x > /mnt/c/Users/me/Documents/notes/a.txt'

# --- a shell syntax check runs nothing
expect allow "$T" "printf 'echo hi' > $T/plain/x.sh && bash -n $T/plain/x.sh"
expect allow "$T" "printf 'echo hi' > $T/plain/x.sh && sh -n $T/plain/x.sh"
expect deny  "$T" "printf 'echo hi' > $T/plain/x.sh && bash $T/plain/x.sh"
expect deny  "$T" "printf 'echo hi' > $T/plain/x.sh && bash +n $T/plain/x.sh"

# --- hard list by depth (v1.46): outside the temp roots an absolute path of depth <= 3 is hard,
# below /mnt and /media depth <= 4; deeper paths follow the delete setting (the permission section)
expect deny  "$T" "rm -rf /usr/local"
expect deny  "$T" "rm -rf /home/alice"
expect deny  "$T" "rm -rf /home/alice/.ssh"
expect deny  "$T" "rm -rf /var/lib/x"
expect deny  "$T" "rm -rf /opt/a/b"
expect deny  "$T" "rm -rf /mnt/c"
expect deny  "$T" "rm -rf /mnt/c/Users/alice/Pictures"
expect deny  "$T" "rm -rf /mnt/nas/share/folder"
expect deny  "$T" "rm -rf $T/repo"             # a whole repository root
expect allow "$T" "rm -rf /mnt/c/Users/alice/work/proj/old"
expect allow "$T" "rm -rf /home/alice/proj/old/build"
expect allow "$T" "rm -rf /home/alice/proj/old"

# --- literal variables (v1.46): a variable target is judged by its candidate values. Candidates: the
# environment value (set: always; unset or empty: the empty value, unless a certain literal assignment
# governs the use) and every literal value the command gives to the name, anywhere (also after ||, in a
# pipe, in a subshell, as prefix, in a for loop or printf -v). Any candidate on the hard list makes the
# target hard. A certain single value that is not hard follows the setting; a value that is not certain is
# unsure. A literal with ~, $HOME or $NAME is expanded once (its candidates), a glob stays a glob; a literal with
# a backtick, a blank or a backslash is unknown and no candidate.
expect deny  "$T" "R=/home; rm -rf \"\$R\""
expect deny  "$T" "R=/home && rm -rf \"\$R\""
expect deny  "$T" "R='/home'; rm -rf \"\$R\""
expect deny  "$T" "R=$FH/proj; rm -rf \"\$R\""
expect deny  "$T" "R=$T/repo; rm -rf \"\$R\""
expect allow "$T" "R=$FH/proj/sub/renders; rm -- \"\$R/final.mp4\""   # the peer repro: a deep project folder
expect deny  "$T" "R=/home | rm -rf \"\$R\""
expect deny  "$T" "R=/home || rm -rf \"\$R\""
expect deny  "$T" "R=/home; R=$FH/proj/sub; rm -rf \"\$R\""           # /home is a candidate too
expect deny  "$T" "rm -rf \"\$R\"; R=/home"                             # used before the assignment: still a candidate
expect deny  "$T" "R=~; rm -rf \"\$R\""                                 # ~ is expanded: HOME is a candidate
expect deny  "$T" "R=\$HOME; rm -rf \"\$R\""                            # $HOME is expanded: HOME is a candidate
expect deny  "$T" "R=/ho*; rm -rf \"\$R\""                              # a glob is matched: /ho* reaches /home
expect deny  "$T" "if true; then R=/home; fi; rm -rf \"\$R\""
expect deny  "$T" "(R=/home); rm -rf \"\$R\""

# --- variable targets that are hard whatever the delete setting says (an unset variable is "", so
# "$UNSET/x" is /x, depth 1; a default word is a candidate; each candidate counts)
expect deny  "$T" 'rm -rf "$DGL_UNSET"/*'
expect deny  "$T" 'rm -rf "$DGL_UNSET/"'
expect deny  "$T" 'rm -rf $DGL_UNSET/home'
expect deny  "$T" 'rm -rf "$DGL_UNSET/x"'
expect deny  "$T" 'cd ~ && rm -rf "$DGL_UNSET"*'
expect deny  "$T" 'rm -rf "${DGL_UNSET:-/}"'
expect deny  "$T" 'R=/home rm -rf "$R"/*'
expect deny  "$T" "bash -c 'rm -rf \"\$DGL_UNSET\"/*'"
expect deny  "$T" 'X=; rm -rf "$X"/*'
expect deny  "$T" 'X=""; rm -rf "$X/home"'
expect deny  "$T" 'R=/home; rm -rf "$R"'
expect deny  "$T" 'R=/tmp; R=/home; rm -rf "$R"'
expect deny  "$T" 'R=/home; R=/home; rm -rf "$R"'
expect deny  "$T" 'R=/home || true; rm -rf "$R"'
expect deny  "$T" 'R=/home | cat; rm -rf "$R"'
expect deny  "$T" '(R=/home); rm -rf "$R"'
expect deny  "$T" 'for R in /home; do rm -rf "$R"; done'
expect deny  "$T" 'R=/home; read R; rm -rf "$R"'
expect deny  "$T" 'printf -v R /home; rm -rf "$R"'
# a literal with ~, $HOME, $NAME or a default is expanded once: its candidates count (v1.46.3)
expect deny  "$T" 'R=~; rm -rf "$R"'
expect deny  "$T" 'R="$HOME"; rm -rf "$R"'
expect deny  "$T" 'S=/home; T=$S; rm -rf "$T"'
expect deny  "$T" 'for R in "$HOME"; do rm -rf "$R"; done'
expect deny  "$T" 'R=${S:-/home}; rm -rf "$R"'
# a glob in a literal is matched like a glob: /ho* reaches /home (depth 1)
expect deny  "$T" "R='/ho*'; rm -rf \$R"
# more candidate values than the limit: a hard deny with a reason (fail closed), not an unsure target
many=$(for i in $(seq 1 70); do printf 'R=/d%s; ' "$i"; done)
got="$(jq -n --arg c "${many}rm -rf \"\$R\"" --arg d "$T" '{tool_name: "Bash", tool_input: {command: $c}, cwd: $d}' |
    HOME="$FH" CLAUDE_MB_DOGMA_ENABLED=true CLAUDE_MB_DOGMA_PROTECTED_MOUNTS="" bash "$HOOK" 2>/dev/null)"
case "$got" in *'"deny"'*'possible values'*) PASS=$((PASS + 1)) ;; *) FAIL=$((FAIL + 1)); echo "FAIL want deny with the candidate limit reason: $got" ;; esac
# the same targets with the variable set in the environment (a set environment value always counts)
export DGL_HARD=/home
expect deny  "$T" 'rm -rf "$DGL_HARD"/x'
unset DGL_HARD
export DGL_DEEP="$FH/proj/sub/renders"
expect allow "$T" 'rm -rf "$DGL_DEEP/x"'
unset DGL_DEEP
# an unset variable with a deep value is no hard target: "" + /deep/project/dir/x follows the setting
expect allow "$T" 'rm -rf "$DGL_UNSET_BUT/deep/project/dir/x"'

# --- unsure run-time forms: a literal eval text is walked, python paths that cannot be read stay unsure
expect deny  "$T" "eval \"rm -rf ~\""
expect allow "$T" "eval \"rm x\""
expect allow "$T" "python3 -c \"import os; os.remove(sys.argv[1])\""

# ~+ is the working directory: the directory itself and its parent stay hard
expect deny  "$T/plain/dir" "rm -rf ~+"
expect deny  "$FH/proj/sub" "rm -rf ~+/.."

# --- non-delete protections stay hard whatever the setting
expect deny  "$T" "git commit --no-verify -m x"
expect deny  "$T" "echo x > $FH/proj/.git/hooks/pre-commit"
expect deny  "$T" "echo \"\$GITHUB_TOKEN\""
expect deny  "$T" "cp $T/plain/dir/x $T/plain/DOGMA-PERMISSIONS.md"

# --- the delete setting (file-protection.sh behind delete-guard.sh): [x] runs, [?] asks, [ ] denies and
# writes TO-DELETE.md. The hard list is denied before the setting and stays denied with [x].
PERM="$T/perm"
for box in x q d; do
    case "$box" in x) mark=x ;; q) mark='?' ;; d) mark=' ' ;; esac
    mkdir -p "$PERM/$box"
    printf '<permissions>\n- [%s] (§0lgy) May delete files\n- [ ] (§b4dk) Discard uncommitted changes\n</permissions>\n' \
        "$mark" > "$PERM/$box/DOGMA-PERMISSIONS.md"
done

# chain <folder> <command> -> deny-hard (delete-guard.sh), deny, ask or allow (file-protection.sh)
chain() {
    local input out
    input="$(jq -n --arg c "$2" --arg d "$1" '{tool_name: "Bash", tool_input: {command: $c}, cwd: $d}')"
    out="$(printf '%s' "$input" | HOME="$FH" CLAUDE_MB_DOGMA_ENABLED=true DOGMA_CREDO_CONFIG=none \
        DOGMA_SESSION_DIR="$1" bash "$HOOK" 2>/dev/null)"
    case "$out" in *'"deny"'*) echo deny-hard; return ;; esac
    # run in the folder itself, like the hooks in a session (file-protection.sh exempts a hydra worktree by cwd)
    out="$(cd "$1" && printf '%s' "$input" | HOME="$FH" CLAUDE_MB_DOGMA_ENABLED=true CLAUDE_MB_DOGMA_FILE_PROTECTION=true \
        DOGMA_CREDO_CONFIG=none DOGMA_SESSION_DIR="$1" bash "$HERE/file-protection.sh" 2>/dev/null)"
    case "$out" in *'"deny"'*) echo deny ;; *'"ask"'*) echo ask ;; *) echo allow ;; esac
}
expect_chain() { # want folder command
    local got
    got="$(chain "$2" "$3")"
    if [ "$got" = "$1" ]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); printf 'FAIL want %s got %s: %s (folder %s)\n' "$1" "$got" "$3" "$2"; fi
}
# setting_rows <command> <want in [x]> <want in [?]> <want in [ ]>
setting_rows() {
    expect_chain "$2" "$PERM/x" "$1"
    expect_chain "$3" "$PERM/q" "$1"
    expect_chain "$4" "$PERM/d" "$1"
}
setting_rows 'rm -rf "$NOPE_UNSET_VAR/x"' deny-hard deny-hard deny-hard   # "" + /x is /x, depth 1: hard
setting_rows 'rm -rf "$NOPE_UNSET_BUT/deep/project/dir/x"' allow ask deny
setting_rows 'R=/home rm -rf "$R"/*' deny-hard deny-hard deny-hard
setting_rows 'rm "$(cat list.txt)"' allow ask deny
setting_rows "find . -name '*.o' | xargs rm" allow ask deny
setting_rows "eval \"rm $FH/proj/old/x\"" allow ask deny   # literal eval text is walked: an ordinary target
setting_rows "R=$FH/proj/sub/renders; rm -- \"\$R/final.mp4\"" allow ask deny
setting_rows "rm -rf $FH/proj/sub/old/build" allow ask deny
# a shell variable whose candidate values all lie in a temp root is a temp target (item 105): allowed in every
# box; a candidate outside the temp roots follows the setting; a conditional assignment governs nothing
setting_rows "export S=$T/scratch; rm -f \"\$S/x\"" allow allow allow
setting_rows "declare -x S=$T/scratch; sed -i s/a/b/ \"\$S/dump.php\"" allow allow allow
setting_rows "S=$T/scratch; for f in a b; do rm -f \"\$S/\$f\"; done" allow allow allow
setting_rows "S=/var/lib/app/data; rm -rf \"\$S/build/x\"" allow ask deny
setting_rows "for f in /var/lib/app/data; do rm -rf \"\$f\"; done" allow ask deny
setting_rows "for f in /home; do rm -rf \"\$f\"; done" deny-hard deny-hard deny-hard
setting_rows "false && S=$T/scratch; rm -f \"\$S/x\"" deny-hard deny-hard deny-hard
setting_rows "S=$T/scratch; . ./evil.sh; rm -f \"\$S/x\"" allow ask deny   # a sourced file may set S
setting_rows "S=$T/scratch; rm -f \"\${S}/x\"" allow allow allow
# review of 2c1ec54: a nested shell does not see an unexported S (its target is /x); a ".." segment and a "/."
# suffix through a link that the same command creates are never temp; a variable written by a non-literal
# write (read, +=, mapfile, printf -v) has no temp candidates, so the hook environment value cannot stand in for it
setting_rows "S=$T/scratch; sh -c 'rm -f \"\$S/x\"'" allow ask deny
setting_rows "S=$T/scratch; bash -c 'rm -f \"\$S/../x\"'" allow ask deny
setting_rows "S=$T/scratch; ln -s \"\$FH/proj/sub\" \"\$S/lnk\"; rm -rf \"\$S/lnk/.\"" allow ask deny
setting_rows "ln -s \"\$FH/proj/sub\" \"$T/scratch/lnk2\"; rm -rf \"$T/scratch/lnk2/.\"" allow ask deny
setting_rows "rm -rf \"$T/scratch/../scratch/x\"" allow ask deny
export DGL_TMPV="$T/scratch"   # the hook environment value of a variable the command writes (review of 2c1ec54)
setting_rows "DGL_TMPV=$T/scratch; rm -f \"\$DGL_TMPV/x\"" allow allow allow
setting_rows "DGL_TMPV=$T/scratch; read DGL_TMPV <<< /home/myuser/proj/sub; rm -f \"\$DGL_TMPV/x\"" allow ask deny
setting_rows "DGL_TMPV=$T/scratch; DGL_TMPV+=/../../x; rm -f \"\$DGL_TMPV/y\"" allow ask deny
setting_rows "DGL_TMPV=$T/scratch; mapfile -t DGL_TMPV < /dev/null; rm -f \"\$DGL_TMPV/x\"" allow ask deny
setting_rows "DGL_TMPV=$T/scratch; printf -v DGL_TMPV %s \"\$X\"; rm -f \"\$DGL_TMPV/x\"" allow ask deny
unset DGL_TMPV
setting_rows "R=/home; rm -rf \"\$R\"" deny-hard deny-hard deny-hard
setting_rows "rm -rf /home/alice" deny-hard deny-hard deny-hard
# credo's ledger-verified cleanup helper (#174) is the sanctioned delete path for an agent's own
# temp output: it decides itself (provenance ledger, hard denylist) and is never a delete finding
setting_rows "python3 /opt/plugins/credo/scripts/credo-cleanup.py own-rm $FH/proj/sub/build /tmp/x" allow allow allow
# ... but only under its literal path: a command word read from a variable is a run-time command word
setting_rows "\"\$CREDO_CLEANUP\" own-rm /tmp/acme-task/out" allow ask deny
# #248: own material in another repository outside the session folder goes through own-rm too
# (literal path, also after a cd into that repository); a plain rm there keeps the setting
setting_rows "python3 /opt/plugins/credo/scripts/credo-cleanup.py own-rm $FH/other-repo/work/task-a/runs-a" allow allow allow
setting_rows "cd $FH/proj/sub && python3 /opt/plugins/credo/scripts/credo-cleanup.py own-rm runs-a reports" allow allow allow
setting_rows "cd $FH/proj/sub && rm -r runs-a reports" allow ask deny
# the block message of a plain rm names own-rm for own material when credo is installed (and only then)
FAKE_CREDO="$T/fake-credo/scripts"
mkdir -p "$FAKE_CREDO"
printf '#!/bin/bash\nexit 1\n' > "$FAKE_CREDO/credo-config.sh"; : > "$FAKE_CREDO/credo-cleanup.py"
fp_reason() { # <folder> <credo config or none> <command> : the file-protection.sh output
    jq -n --arg c "$3" --arg d "$1" '{tool_name: "Bash", tool_input: {command: $c}, cwd: $d}' \
        | (cd "$1" && HOME="$FH" CLAUDE_MB_DOGMA_ENABLED=true CLAUDE_MB_DOGMA_FILE_PROTECTION=true \
            DOGMA_CREDO_CONFIG="$2" DOGMA_SESSION_DIR="$1" bash "$HERE/file-protection.sh" 2>/dev/null)
}
o="$(fp_reason "$PERM/q" "$FAKE_CREDO/credo-config.sh" "rm -r $FH/proj/sub/runs-a")"
case "$o" in *'"ask"'*"$FAKE_CREDO/credo-cleanup.py own-rm <literal path>"*) PASS=$((PASS + 1)) ;;
    *) FAIL=$((FAIL + 1)); echo "FAIL ask message names own-rm: $o" ;; esac
o="$(fp_reason "$PERM/d" "$FAKE_CREDO/credo-config.sh" "rm -r $FH/proj/sub/runs-a")"
case "$o" in *'"deny"'*"credo-cleanup.py own-rm"*) PASS=$((PASS + 1)) ;;
    *) FAIL=$((FAIL + 1)); echo "FAIL deny message names own-rm: $o" ;; esac
o="$(fp_reason "$PERM/q" none "rm -r $FH/proj/sub/runs-a")"
case "$o" in *own-rm*) FAIL=$((FAIL + 1)); echo "FAIL no own-rm hint without credo: $o" ;; *) PASS=$((PASS + 1)) ;; esac
[ -s "$PERM/d/TO-DELETE.md" ] && [ ! -e "$PERM/x/TO-DELETE.md" ] && [ ! -e "$PERM/q/TO-DELETE.md" ] \
    && PASS=$((PASS + 1)) || { FAIL=$((FAIL + 1)); echo "FAIL TO-DELETE.md only in the [ ] folder"; }

# --- native Windows (#187): under Git Bash "python3" and "python" can be the Microsoft Store
# alias stub, which only prints "Python was not found" and exits 9009 (seen as exit 49). The
# guard took it for a Python, ran bash-guard.py through it and blocked every command ("guard
# error (exit 49)"). A native Windows Python is no usable guard interpreter either: bash-guard.py
# needs POSIX paths. Both must count as "no Python": harmless commands pass, destructive-looking
# ones are denied by the text fallback, and token-protection.sh runs its own text rules.
WIN="$T/winbin"
mkdir -p "$WIN/store" "$WIN/native" "$WIN/mixed"
for d in store mixed; do
    printf '#!/bin/sh\necho "Python was not found; run without arguments to install from the Microsoft Store" >&2\nexit 49\n' \
        >"$WIN/$d/python3"
done
cp "$WIN/store/python3" "$WIN/store/python"
# a native Windows Python: starts fine, but reports Windows path semantics; its guard output is
# empty (= allow), so trusting it would let every delete through
printf '#!/bin/sh\ncat >/dev/null\nprintf "dogma-python 3 nt\\n"\nexit 0\n' >"$WIN/native/python3"
cp "$WIN/native/python3" "$WIN/native/python"
chmod +x "$WIN/store/python3" "$WIN/store/python" "$WIN/native/python3" "$WIN/native/python" "$WIN/mixed/python3"
ln -s "$(command -v python3)" "$WIN/mixed/python"   # store stub as python3, a working python as python
# run_win <stub dir> <cwd> <command> -> deny/allow plus the reason
run_win() {
    jq -n --arg c "$3" --arg d "$2" '{tool_name: "Bash", tool_input: {command: $c}, cwd: $d}' |
        PATH="$WIN/$1:$PATH" HOME="$FH" CLAUDE_MB_DOGMA_ENABLED=true bash "$HOOK" 2>/dev/null
}
expect_win() { # want stubdir cmd [reason-substring]
    local out got
    out="$(run_win "$2" "$T" "$3")"
    case "$out" in *'"deny"'*) got=deny ;; *) got=allow ;; esac
    if [ "$got" = "$1" ] && { [ -z "${4:-}" ] || [[ "$out" == *"$4"* ]]; }; then PASS=$((PASS + 1))
    else FAIL=$((FAIL + 1)); printf 'FAIL win/%s want %s got %s: %s (%s)\n' "$2" "$1" "$got" "$3" "$out"; fi
}
for d in store native; do
    expect_win allow "$d" "ls -la"
    expect_win allow "$d" "git status"
    expect_win deny  "$d" "rm -rf $T/plain/dir" "no working Python 3"
    expect_win deny  "$d" "rm -rf ~"
    expect_win deny  "$d" "mv $FH/proj /tmp/x"
done
# never the stub's exit code as a guard error
out="$(run_win store "$T" "ls")"
case "$out" in *"exit 49"*) FAIL=$((FAIL + 1)); echo "FAIL store stub still reported as guard error: $out" ;;
    *) PASS=$((PASS + 1)) ;; esac
# a working "python" after a broken "python3" runs the full shell-aware guard
expect_win allow mixed "rm -rf $T/plain/dir"
expect_win deny  mixed "rm -rf ~"
expect_win allow mixed "echo rm -rf ~ is dangerous"
# token-protection.sh must not skip its text rules for a Python that does not work
TOKEN_HOOK="$HERE/token-protection.sh"
for d in store native; do
    out="$(jq -n '{tool_name: "Bash", tool_input: {command: "env"}}' |
        PATH="$WIN/$d:$PATH" HOME="$FH" CLAUDE_MB_DOGMA_ENABLED=true bash "$TOKEN_HOOK" 2>/dev/null)"
    case "$out" in *'"deny"'*) PASS=$((PASS + 1)) ;;
        *) FAIL=$((FAIL + 1)); echo "FAIL token-protection with $d python lets env through: $out" ;; esac
done
# no hook script starts a bare "bash": on Windows that can be System32\bash.exe (the WSL launcher)
bare_bash="$(grep -nE '(^|[;&|(`]|\$\(|[[:space:]])bash[[:space:]]+["$]' "$HERE"/*.sh "$HERE"/../hooks/*.sh |
    grep -v '/test-' | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' | grep -vE 'output_block|log_debug|echo ' || true)"
if [ -z "$bare_bash" ]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL bare bash call: $bare_bash"; fi
if grep -nE "process\.run\(\[\`\\$\{\\$\.plugin\.root\}" "$HERE/../hooks/band.tsx" >/dev/null; then
    FAIL=$((FAIL + 1)); echo "FAIL band.tsx runs a script by its path (System32 bash trap on Windows)"
else PASS=$((PASS + 1)); fi

# --- native Windows (#190): a python.org Python (python.exe and py.exe, no python3.exe, os.name nt)
# ran bash-guard.py --findings through file-protection.sh, which resolved "2>/dev/null" to
# C:\dev\null and refused it as an overwrite of a protected path. The guards take only a POSIX
# Python; without one their text rules decide: /dev/null and the streams pass, protected writes
# and deletes stay blocked.
FP_HOOK="$HERE/file-protection.sh"
run_hook_win() { # <stub dir> <hook> <command> -> deny/allow
    local out
    out="$(jq -n --arg c "$3" --arg d "$T" '{tool_name: "Bash", tool_input: {command: $c}, cwd: $d}' |
        PATH="$WIN/$1:$PATH" HOME="$FH" CLAUDE_MB_DOGMA_ENABLED=true bash "$2" 2>/dev/null)"
    case "$out" in *'"deny"'*) echo deny ;; *) echo allow ;; esac
}
for d in native store; do
    for c in "grep x f 2>/dev/null" "grep x f >/dev/null 2>&1" "ls &>/dev/null" "ls 1>/dev/stdout 2>/dev/stderr" \
             "ls >&2" "echo x > out.txt" "echo x > /tmp/acme/out.txt" "echo x >> ~/proj/out.txt" \
             "make 2>&1 | tee build.log" "echo x > \"\$OUT\"" "echo x > /c/Users/me/workspace/proj/.bench/x.log" \
             "echo x > /mnt/c/somewhere/project/out.txt" "echo x > /c/Users/me/AppData/Local/Temp/a/b.txt" \
             "echo x > /dev/tcp/127.0.0.1/48610" "echo x >> /dev/udp/127.0.0.1/514"; do
        expect_win allow "$d" "$c"
        got="$(run_hook_win "$d" "$FP_HOOK" "$c")"
        if [ "$got" = allow ]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL file-protection win/$d: $c"; fi
    done
    for c in "echo hi > /etc/passwd" "echo x >> ~/.bashrc" "echo x > ~" "echo x > \$HOME/.profile" "echo x > ~/notes.txt" \
             "echo x | tee -a ~/.ssh/authorized_keys" "echo x > /c/Windows/System32/drivers/etc/hosts" \
             "echo x > 'C:\\Windows\\win.ini'" "echo x > C:/Users/me/.gitconfig" "echo x > /c/Users/me/AppData/Roaming/a/b.txt" \
             "echo x > /dev/sda" "echo x > /home/someone/.bashrc" "echo x > /mnt/c/Users/me/NTUSER.DAT" "echo x > /usr/local/bin/x" \
             "echo x > /dev/tcp/../sda" "echo x > /dev/tcp/127.0.0.1/../../sda" "echo x > /dev/tcp/127.0.0.1/80/x" "echo x > /dev/mem"; do
        expect_win deny "$d" "$c" "protected path"
    done
    expect_win deny "$d" "rm -rf /tmp/x"
    expect_win deny "$d" "rm -rf ~"
done
# a POSIX Python sees the same: literal /dev/null and the streams are no protected targets
for c in "grep x f 2>/dev/null" "grep x f >/dev/null 2>&1" "ls 1>/dev/stdout 2>/dev/stderr" ": > /dev/null"; do
    expect allow "$T" "$c"
done
expect deny "$T" "echo hi > /etc/passwd"
expect deny "$T" "echo x > /dev/sda"
# lib-python.sh: python3 -> python -> py -3; a native Python only where the caller allows it
LP="$WIN/lp"
mkdir -p "$LP/pyonly" "$LP/ntonly"
printf '#!/bin/sh\n[ "$1" = "-3" ] || exit 9\nshift\nexec "%s" "$@"\n' "$(command -v python3)" >"$LP/pyonly/py"   # the py launcher
printf '#!/bin/sh\ncat >/dev/null\nprintf "dogma-python 3 nt\\r\\n"\n' >"$LP/ntonly/python"
chmod +x "$LP/pyonly/py" "$LP/ntonly/python"
lp_probe() { # <PATH> <args...> -> "<cmd words>|<os>|<rc>"
    local path="$1"
    shift
    PATH="$path" bash -c '. "$1"; shift; dogma_find_python "$@"; rc=$?; echo "${DOGMA_PYTHON_CMD[*]}|$DOGMA_PYTHON_OS|$rc"' \
        _ "$HERE/lib-python.sh" "$@"
}
lp_expect() { # want got label
    if [ "$1" = "$2" ]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL lib-python $3: want $1 got $2"; fi
}
mkdir -p "$WIN/none"   # a PATH with the tools these probes need, but no python3
for tool in jq cat tr sh bash; do ln -sf "$(command -v "$tool")" "$WIN/none/$tool"; done
lp_expect "py -3|posix|0" "$(lp_probe "$LP/pyonly:$WIN/none" )" "py -3 when python3 and python are missing"
lp_expect "||1" "$(lp_probe "$LP/ntonly:$WIN/none")" "native python refused for the guards"
lp_expect "python|nt|0" "$(lp_probe "$LP/ntonly:$WIN/none" --native-ok)" "native python accepted for helpers"
lp_expect "||1" "$(lp_probe "$WIN/store:$WIN/none" --native-ok)" "store stub refused even for helpers"
# dogma_python turns the CRLF output of a native Python into LF
got="$(PATH="$LP/ntonly:$WIN/none" bash -c '. "$1"; dogma_find_python --native-ok; dogma_python -c x </dev/null' _ "$HERE/lib-python.sh" | od -c | tr -s ' ' | head -1)"
case "$got" in *'\r'*) FAIL=$((FAIL + 1)); echo "FAIL dogma_python keeps CR: $got" ;; *) PASS=$((PASS + 1)) ;; esac
# bash-guard.py itself refuses to judge under a native Windows Python (no verdict, exit 3)
rc="$(printf '{"tool_name":"Bash","tool_input":{"command":"ls 2>/dev/null"},"cwd":"/tmp"}' |
    python3 -I -c 'import os, runpy, sys; g = runpy.run_path(sys.argv[1], run_name="bash_guard"); sys.argv = [sys.argv[1], "--findings"]; os.name = "nt"; g["main"]()' \
    "$HERE/bash-guard.py" >/dev/null 2>&1; echo $?)"
lp_expect 3 "$rc" "bash-guard.py under os.name nt"
# no dogma hook or helper calls python3 by name or runs a .py through its shebang
by_name="$(grep -nE '(^|[^[:alnum:]_./-])python3([[:space:]]|$)' "$HERE"/*.sh "$HERE"/../hooks/*.sh |
    grep -v '/test-' | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' | grep -v 'for spec in python3' || true)"
if [ -z "$by_name" ]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL python3 by name: $by_name"; fi
if grep -nE '"command": *"[^"]*\.py' "$HERE/../hooks/hooks.json" >/dev/null; then
    FAIL=$((FAIL + 1)); echo "FAIL hooks.json runs a .py through its shebang"
else PASS=$((PASS + 1)); fi

# --- #208: the Windows delete block stays a deny and names the allowed route for own temp files
for wcmd in 'powershell.exe -NoProfile -Command "Remove-Item C:\Users\Public\note-tmp.md"' 'cmd.exe /c del C:\tmp\a.md'; do
    out="$(jq -n --arg c "$wcmd" --arg d "$T" '{tool_name: "Bash", tool_input: {command: $c}, cwd: $d}' |
        HOME="$FH" CLAUDE_MB_DOGMA_ENABLED=true bash "$HOOK" 2>/dev/null)"
    case "$out" in
        *'"deny"'*'session TMPDIR'*'wslpath -w'*'own-rm'*) PASS=$((PASS + 1)) ;;
        *) FAIL=$((FAIL + 1)); echo "FAIL Windows delete block hint ($wcmd): $out" ;;
    esac
done

# --- #249: session_dirs knows the current Claude Code scratchpad layout <base>/s/<id>/scratchpad,
# id = first 8 bytes of sha256(lowercased session id), big-endian, modulo 10**12, zero-padded to 12
# digits (same derivation and pinned value as credo's scratchpad_id); the older
# <base>/<project>/<session id>/scratchpad keeps working. Only a real directory of this user counts.
SDB="$(cd "$T" && pwd -P)/ccscratch"                   # DOGMA_SESSION_SCRATCH_BASE fixture
SDT="$T/cctmp"                       # DOGMA_SESSION_TMP_BASE fixture (empty: no session TMPDIR)
S1="12345678-1234-4234-8234-123456789abc"   # pinned: pad id 482800571145
S2="12345678-1234-4234-8234-123456789abd"   # another session
S3="12345678-1234-4234-8234-123456789abe"   # a session whose pad is a symlink
sd_call() { # <function> <arg> -> output of delete-guard.py's function, one result per line
    DOGMA_SESSION_SCRATCH_BASE="$SDB" DOGMA_SESSION_TMP_BASE="$SDT" python3 -I -c \
        'import runpy, sys; g = runpy.run_path(sys.argv[1]); r = g[sys.argv[2]](sys.argv[3]); print("\n".join(r) if isinstance(r, list) else r)' \
        "$HERE/delete-guard.py" "$1" "$2" 2>&1
}
sd_expect() { # label want got
    if [ "$2" = "$3" ]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); printf 'FAIL %s: want [%s] got [%s]\n' "$1" "$2" "$3"; fi
}
ID1="$(sd_call scratchpad_id "$S1")"
ID2="$(sd_call scratchpad_id "$S2")"
ID3="$(sd_call scratchpad_id "$S3")"
sd_expect "pad id pinned value (same as credo)" "482800571145" "$ID1"
sd_expect "pad id is case-insensitive" "$ID1" "$(sd_call scratchpad_id "$(printf '%s' "$S1" | tr a-f A-F)")"
sd_expect "pad id is 12 digits" "yes" "$(case "$ID2" in [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]) echo yes ;; *) echo "no: $ID2" ;; esac)"
mkdir -p "$SDT" "$SDB/s/$ID1/scratchpad" "$SDB/s/$ID2/scratchpad" "$SDB/-home-u-proj/$S1/scratchpad" "$T/padtarget"
mkdir -p "$SDB/s/$ID3"
ln -s "$T/padtarget" "$SDB/s/$ID3/scratchpad"
chmod 700 "$SDB" "$SDB/s" "$SDB/s/$ID1" "$SDB/s/$ID1/scratchpad"
got="$(sd_call session_dirs "$S1")"
sd_expect "new layout recognised" "yes" "$(printf '%s\n' "$got" | grep -qxF "$SDB/s/$ID1/scratchpad" && echo yes || echo "no: $got")"
sd_expect "old layout still recognised" "yes" "$(printf '%s\n' "$got" | grep -qxF "$SDB/-home-u-proj/$S1/scratchpad" && echo yes || echo "no: $got")"
sd_expect "another session's new-layout pad not recognised" "no" "$(printf '%s\n' "$got" | grep -qF "/s/$ID2/" && echo yes || echo no)"
sd_expect "the other session gets only its own pad" "$SDB/s/$ID2/scratchpad" "$(sd_call session_dirs "$S2")"
sd_expect "symlinked new-layout pad not recognised" "" "$(sd_call session_dirs "$S3")"
# a session id that equals another session's 12-digit pad id must not get that pad through the
# old-layout scan (the "s" folder is no project)
sd_expect "pad id as session id does not get the other session's pad" "" "$(sd_call session_dirs "$ID1")"
# a symlinked id directory on the way does not count either
mkdir -p "$T/idtarget/scratchpad"
S4="12345678-1234-4234-8234-123456789abf"
ln -s "$T/idtarget" "$SDB/s/$(sd_call scratchpad_id "$S4")"
sd_expect "pad below a symlinked id dir not recognised" "" "$(sd_call session_dirs "$S4")"

echo "passed: $PASS, failed: $FAIL"
[ "$FAIL" -eq 0 ]
