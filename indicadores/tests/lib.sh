# Helpers dos testes. Carregado por tests/run.sh; cwd = indicadores/.
DC=(docker compose -p scale-ind-test -f compose.yml -f compose.test.yml --env-file tests/.env.test)
FIXTURES="$PWD/tests/fixtures"
BACKUPS="$PWD/tests/.backups"

assert_eq() {  # <esperado> <obtido> <mensagem>
  if [[ "$1" != "$2" ]]; then
    printf '  FALHOU: %s\n    esperado: %q\n    obtido:   %q\n' "$3" "$1" "$2"
    exit 1
  fi
  printf '  ok: %s\n' "$3"
}

sql() {  # <banco> <query> — como ind_admin
  "${DC[@]}" exec -T ind_db psql -U ind_admin -d "$1" -Atq -v ON_ERROR_STOP=1 -c "$2"
}

sql_leitor() {  # <query> — como ind_autenticador no banco scale, papel ind_leitor
  "${DC[@]}" exec -T ind_db sh -c \
    'PGPASSWORD="$IND_AUTH_PASSWORD" psql -h 127.0.0.1 -U ind_autenticador -d scale -Atq -v ON_ERROR_STOP=1 -c "set role ind_leitor" -c "$1"' _ "$1"
}

limpar_backups() { rm -f "$BACKUPS"/*; }

montar_backup() {  # <dados_x> <nome.sql.gz> [idade_min=60]
  # Igual ao backup real: o pg_dump >= 15.14 do scale_backend envolve o dump em \restrict/\unrestrict.
  { printf '\\restrict chaveTeste123\n'; cat "$FIXTURES/schema.sql" "$FIXTURES/$1.sql"; printf '\\unrestrict chaveTeste123\n'; } \
    | gzip > "$BACKUPS/$2"
  touch -d "-${3:-60} min" "$BACKUPS/$2"
}

carregar() { "${DC[@]}" exec -T ind_loader bash /app/carregar.sh; }

http() {  # <caminho> [args curl...] — imprime o status HTTP via ind_proxy
  local caminho=$1; shift
  "${DC[@]}" exec -T ind_teste curl -s -o /dev/null -w '%{http_code}' "$@" "http://ind_proxy$caminho"
}
