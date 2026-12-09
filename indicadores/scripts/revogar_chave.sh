#!/usr/bin/env bash
# Remove a chave de <consumidor> e recarrega o ind_proxy.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/_comum.sh
nome=${1:?uso: revogar_chave.sh <consumidor>}
grep -q "\"$nome\";\$" "$MAPA" || { echo "não há chave para $nome" >&2; exit 1; }
restante=$(grep -v "\"$nome\";\$" "$MAPA" || true)
# reescreve no mesmo inode (sem sed -i), para o bind mount do container ver a mudança
printf '%s\n' "$restante" | sed '/^$/d' > "$MAPA"
recarregar_proxy
echo "chave de $nome revogada"
