# Carga: restore, schema api, checagens, troca atômica e histórico (spec 8.2).
limpar_backups; sql postgres "drop database if exists scale with (force)"
montar_backup dados_a db-20260105-220000.sql.gz
carregar
assert_eq "db-20260105-220000.sql.gz|2026-01-05 22:00:00-03|2026-01-05 21:30:00-03" \
  "$(sql_leitor "select arquivo, backup_em, dados_ate from api.meta")" "1ª carga publicada"
assert_eq "1" "$(sql scale "select count(*) from api.carga where status='ok'")" "uma carga ok"

carregar   # mesmo arquivo
assert_eq "1" "$(sql scale "select count(*) from api.carga")" "mesmo arquivo não recarrega"

montar_backup dados_b db-20260106-220000.sql.gz
carregar || true
assert_eq "db-20260105-220000.sql.gz" "$(sql_leitor "select arquivo from api.meta")" "regressão de dados_ate não troca"
assert_eq "f" "$(sql postgres "select exists(select 1 from pg_database where datname='scale_new')")" "scale_new descartado"
assert_eq "1" "$(sql scale "select count(*) from api.carga where status='falha' and etapa='regressao' and erro like '%dados_ate%'")" "falha registrada"
rm "$BACKUPS/db-20260106-220000.sql.gz"

printf 'lixo' > "$BACKUPS/db-20260107-220000.sql.gz"; touch -d '-60 min' "$BACKUPS/db-20260107-220000.sql.gz"
carregar || true
assert_eq "db-20260105-220000.sql.gz" "$(sql_leitor "select arquivo from api.meta")" "gzip corrompido não troca"
assert_eq "gzip" "$(sql_leitor "select ultima_falha_etapa from api.meta")" "meta mostra a etapa da falha"
assert_eq "f" "$(sql scale "select exists(select 1 from information_schema.columns where table_schema='api' and table_name='meta' and column_name like '%erro%')")" \
  "meta não expõe o texto do erro (pode conter dados do dump)"
rm "$BACKUPS/db-20260107-220000.sql.gz"

montar_backup dados_c db-20260108-220000.sql.gz
carregar
assert_eq "db-20260108-220000.sql.gz|2026-01-07 10:00:00-03|" \
  "$(sql_leitor "select arquivo, dados_ate, ultima_falha_etapa from api.meta")" "nova carga troca e zera falha"
assert_eq "ok,falha,falha,ok" "$(sql scale "select string_agg(status, ',' order by iniciado_em) from api.carga")" "histórico preservado"
assert_eq "f" "$(sql postgres "select exists(select 1 from pg_database where datname in ('scale_new','scale_old'))")" "sem bancos sobrando"
if sql_leitor "select 1 from api.carga" >/dev/null 2>&1; then echo "  FALHOU: leitor leu api.carga"; exit 1; fi
echo "  ok: leitor não lê api.carga"

# troca interrompida (loader morto no meio): scale sem conexões e scale_old sobrando
sql postgres "alter database scale allow_connections false"
sql postgres "create database scale_old"
carregar
assert_eq "db-20260108-220000.sql.gz" "$(sql_leitor "select arquivo from api.meta")" "recupera troca interrompida"
assert_eq "f" "$(sql postgres "select exists(select 1 from pg_database where datname='scale_old')")" "scale_old removido na recuperação"
# FORCAR=1 recarrega o mesmo arquivo (para publicar mudança nos SQL sem esperar o próximo backup)
"${DC[@]}" exec -T -e FORCAR=1 ind_loader bash /app/carregar.sh
assert_eq "2" "$(sql scale "select count(*) from api.carga where status='ok' and arquivo='db-20260108-220000.sql.gz'")" "FORCAR=1 recarrega o mesmo arquivo"
