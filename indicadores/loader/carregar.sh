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

log() { printf '%s %s\n' "$(date -Is)" "$*"; }
psql_q() { psql -X -v ON_ERROR_STOP=1 -Atq "$@"; }
existe_db() { [[ "$(psql_q -d postgres -c "select 1 from pg_database where datname = '$1'")" == 1 ]]; }

# falhar <etapa> <erro>: registra a falha no banco publicado (se houver), descarta scale_new
# e encerra com 1. A etapa é um rótulo fixo; o erro (stderr bruto) não vai para a API.
falhar() {
  local etapa=$1 erro=${2//$'\n'/ }
  log "carga arquivo=$ARQUIVO status=falha etapa=$etapa duracao=$(( $(date +%s) - INICIO ))s erro=$erro"
  liberar_scale
  if existe_db scale; then
    psql_q -d scale -v arq="$ARQUIVO" -v ini="$INICIO_TS" -v etapa="$etapa" -v erro="$erro" >/dev/null <<'SQL' || true
INSERT INTO api.carga (arquivo, iniciado_em, concluido_em, status, etapa, erro)
VALUES (:'arq', :'ini', now(), 'falha', :'etapa', :'erro');
SQL
  fi
  psql_q -d postgres -c "drop database if exists scale_new with (force)" 2>/dev/null || true
  exit 1
}

# Garante que "scale" aceita conexões (uma troca interrompida pode tê-lo deixado bloqueado).
liberar_scale() {
  existe_db scale && psql_q -d postgres -c "alter database scale allow_connections true" 2>/dev/null || true
}

main() {
  exec 9>/tmp/carga.lock
  flock -n 9 || { log "outra carga em andamento; saindo"; exit 0; }

  # Recupera troca interrompida (loader morto no meio): o lock garante que ninguém mais troca agora.
  liberar_scale
  psql_q -d postgres -c "drop database if exists scale_old with (force)"

  local caminho n
  caminho=$(selecionar_arquivo /backups "${IDADE_MIN_MINUTOS:-10}") || { log "nenhum backup elegível"; exit 0; }
  ARQUIVO=$(basename "$caminho")

  INICIO=$(date +%s); INICIO_TS=$(date -Iseconds)
  local err=/tmp/carga.err

  if existe_db scale; then
    # falha na consulta não pode ser lida como "já carregado"
    n=$(psql_q -d scale -v arq="$ARQUIVO" 2>"$err" <<< \
        "select count(*) from api.carga where status = 'ok' and arquivo = :'arq'") \
      || falhar consulta "consulta api.carga: $(tail -c 300 "$err")"
    [[ "$n" == 0 || "${FORCAR:-0}" == 1 ]] || { log "já carregado: $ARQUIVO"; exit 0; }
  fi

  # 3. integridade do gzip
  gzip -t "$caminho" 2>"$err" || falhar gzip "gzip -t falhou (arquivo corrompido ou incompleto): $(tail -c 300 "$err")"

  # 4-5. restore em banco novo
  psql_q -d postgres -c "drop database if exists scale_new with (force)" -c "create database scale_new" 2>"$err" \
    || falhar criar "create database: $(tail -c 300 "$err")"
  gunzip -c "$caminho" | psql -X -q -v ON_ERROR_STOP=1 -d scale_new >/dev/null 2>"$err" \
    || falhar restore "restore falhou: $(tail -c 300 "$err")"

  # 6. schema api, views e permissões
  local f
  for f in /sql/*.sql; do
    psql_q -d scale_new -f "$f" >/dev/null 2>"$err" || falhar sql "$(basename "$f"): $(tail -c 300 "$err")"
  done

  # 7. histórico das cargas anteriores
  if existe_db scale; then
    local cols="arquivo, iniciado_em, concluido_em, status, etapa, erro, dados_ate"
    psql_q -d scale -c "\copy api.carga ($cols) to stdout" | psql_q -d scale_new -c "\copy api.carga ($cols) from stdin" 2>"$err" \
      || falhar historico "cópia do histórico: $(tail -c 300 "$err")"
  fi

  # 8. checagens
  local dados_ate anterior v
  dados_ate=$(psql_q -d scale_new -c "select max(data_hora) from public.registro_pesagem")
  [[ -n "$dados_ate" ]] || falhar checagem "dados_ate nulo: backup sem pesagens"
  anterior=$(psql_q -d scale_new -c "select max(dados_ate) from api.carga where status = 'ok'")
  if [[ -n "$anterior" && "$(psql_q -d postgres -v n="$dados_ate" -v a="$anterior" <<< \
        "select :'n'::timestamptz >= :'a'::timestamptz")" != t ]]; then
    falhar regressao "dados_ate regrediu: $dados_ate < $anterior"
  fi
  for v in $(psql_q -d scale_new -c "select table_name from information_schema.role_table_grants
             where grantee = 'ind_leitor' and table_schema = 'api' and privilege_type = 'SELECT'"); do
    psql_q -d scale_new -c "set role ind_leitor" -c "select count(*) from api.$v" >/dev/null 2>"$err" \
      || falhar checagem "checagem api.$v: $(tail -c 300 "$err")"
  done

  psql_q -d scale_new -v arq="$ARQUIVO" -v ini="$INICIO_TS" -v ate="$dados_ate" >/dev/null <<'SQL'
INSERT INTO api.carga (arquivo, iniciado_em, concluido_em, status, dados_ate)
VALUES (:'arq', :'ini', now(), 'ok', :'ate');
SQL

  # 9. troca: ninguém reconecta em "scale" enquanto os nomes mudam
  if existe_db scale; then
    psql_q -d postgres -c "alter database scale allow_connections false" 2>"$err" \
      || falhar troca "troca (bloqueio): $(tail -c 300 "$err")"
    # Conexão do pool derrubada no meio vira erro na próxima requisição. O PostgREST fecha
    # as ociosas sozinho (PGRST_DB_POOL_MAX_IDLETIME); espera por elas antes de forçar.
    # O listener (LISTEN pgrst) nunca fica ocioso por tempo: esse é sempre encerrado.
    local espera
    for espera in $(seq "${ESPERA_POOL_SEGUNDOS:-30}"); do
      [[ "$(psql_q -d postgres -c "select count(*) from pg_stat_activity where datname = 'scale'
             and pid <> pg_backend_pid() and query !~* '^\s*listen'")" == 0 ]] && break
      sleep 1
    done
    psql_q -d postgres >/dev/null 2>"$err" <<'SQL' || falhar troca "troca (encerrar conexões): $(tail -c 300 "$err")"
SELECT pg_terminate_backend(pid, 5000) FROM pg_stat_activity WHERE datname = 'scale' AND pid <> pg_backend_pid();
SQL
    if ! psql_q -1 -d postgres -c "alter database scale rename to scale_old" \
                              -c "alter database scale_new rename to scale" 2>"$err"; then
      psql_q -d postgres -c "alter database scale allow_connections true" || true
      falhar troca "troca (rename): $(tail -c 300 "$err")"
    fi
    psql_q -d postgres -c "drop database scale_old with (force)"
  else
    psql_q -d postgres -c "alter database scale_new rename to scale"
  fi
  psql_q -d scale -c "notify pgrst, 'reload schema'"

  log "carga arquivo=$ARQUIVO status=ok duracao=$(( $(date +%s) - INICIO ))s dados_ate=$dados_ate"
}

[[ "${CARREGAR_SO_FUNCOES:-}" == 1 ]] && return 0
main "$@"
