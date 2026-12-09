#!/usr/bin/env bash
# Uma execução da carga diária (spec 8.2). Idempotente: só age com backup novo.
# Com CARREGAR_SO_FUNCOES=1, apenas define as funções (usado nos testes).
set -euo pipefail

# Backup de produção mais novo (pelo nome) com mtime de pelo menos <idade_min> minutos.
# "db-[0-9]*" exclui db-hml-*. Imprime o caminho; retorna 1 se não houver.
selecionar_arquivo() {
  local dir=$1 idade=$2 arquivo
  arquivo=$(find "$dir" -maxdepth 1 -type f -name 'db-[0-9]*.sql.gz' -mmin +"$idade" -printf '%f\n' \
            | sort | tail -n 1)
  [[ -n "$arquivo" ]] || return 1
  printf '%s/%s\n' "$dir" "$arquivo"
}

[[ "${CARREGAR_SO_FUNCOES:-}" == 1 ]] && return 0
