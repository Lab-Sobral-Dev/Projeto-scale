#!/usr/bin/env bash
# Uso (na VPS, dentro de indicadores/): bash tests/run.sh [t2_selecao]
set -uo pipefail
cd "$(dirname "$0")/.."
source tests/lib.sh
mkdir -p "$BACKUPS"

"${DC[@]}" up -d --wait >/tmp/scale-ind-test-up.log 2>&1 || { cat /tmp/scale-ind-test-up.log; "${DC[@]}" down -v >/dev/null 2>&1; exit 1; }

falhas=0
for t in tests/${1:-t}*.sh; do
  [[ "$t" == tests/run.sh ]] && continue
  echo "== $(basename "$t" .sh)"
  if bash -c 'set -e; source tests/lib.sh; source "$1"' _ "$t"; then echo "OK"; else echo "FALHOU"; falhas=$((falhas+1)); fi
done

"${DC[@]}" down -v >/dev/null 2>&1
rm -rf "$BACKUPS"
echo "== falhas: $falhas"
exit $((falhas > 0))
