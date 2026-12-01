#!/usr/bin/env bash
# Engine tests of the band's toasts (hooks/band.test.tsx): one change gives one
# toast even when polls overlap or answer out of order, and a reloaded band does
# not repeat the restart toast. Runs them through `claude plugin test`, which
# loads hooks/band.tsx in the real mod engine; skipped when claude is missing or
# too old to have the command.
set -u

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if ! command -v claude >/dev/null 2>&1; then
    echo "SKIP: claude not installed"
    exit 0
fi
if ! claude plugin test --help >/dev/null 2>&1; then
    echo "SKIP: this claude has no 'plugin test'"
    exit 0
fi
exec claude plugin test "$HERE/.."
