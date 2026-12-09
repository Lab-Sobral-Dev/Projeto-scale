#!/usr/bin/env bash
# Sincroniza indicadores/ para a VPS (pasta de testes) e roda tests/run.sh lá.
# Uso: indicadores/scripts/testar_na_vps.sh [t1_papeis]
set -euo pipefail
cd "$(dirname "$0")/.."
VPS=${VPS:-suporte@191.101.18.82}
DIR=projetos/scale-indicadores-dev
tar --exclude=./.env --exclude=./proxy/chaves.map --exclude=./tests/.backups -czf - . |
  ssh -o BatchMode=yes "$VPS" "rm -rf ~/$DIR && mkdir -p ~/$DIR && tar -xzf - -C ~/$DIR && cd ~/$DIR && find . -name '*.sh' -exec chmod +x {} + && bash tests/run.sh ${1:-}"
