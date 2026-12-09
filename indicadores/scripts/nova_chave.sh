#!/usr/bin/env bash
# Cria uma chave de API para <consumidor>, recarrega o ind_proxy e imprime a chave (só agora).
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/_comum.sh
nome=${1:?uso: nova_chave.sh <consumidor>}
[[ "$nome" =~ ^[a-z0-9-]+$ ]] || { echo "nome: só letras minúsculas, dígitos e hífen" >&2; exit 1; }
touch "$MAPA"; chmod 600 "$MAPA"
grep -q "\"$nome\";\$" "$MAPA" && { echo "já existe chave para $nome; revogue antes" >&2; exit 1; }
chave=$(od -An -tx1 -N32 /dev/urandom | tr -d ' \n')
# escrita no mesmo arquivo (>>): o bind mount do container segue o mesmo inode
printf '"%s" "%s";\n' "$chave" "$nome" >> "$MAPA"
recarregar_proxy
echo "chave de $nome (guarde agora, não é exibida de novo):"
echo "$chave"
