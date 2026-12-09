#!/usr/bin/env bash
# Roda uma única vez, na criação do volume do ind_db (docker-entrypoint-initdb.d).
# Papéis são do cluster: sobrevivem à troca diária do banco "scale".
# Sem "set -u": o entrypoint do postgres pode carregar este arquivo com source.
: "${IND_AUTH_PASSWORD:?IND_AUTH_PASSWORD não definido}"

psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname postgres \
     -v senha="$IND_AUTH_PASSWORD" <<'SQL'
-- Dono das views: lê só as tabelas que os indicadores usam (grants em sql/20_indicadores.sql).
CREATE ROLE ind_dono NOLOGIN;
-- Papel da API: USAGE em api e SELECT nas views públicas. Nada em public.
CREATE ROLE ind_leitor NOLOGIN;
ALTER ROLE ind_leitor SET statement_timeout = '15s';
-- Login do PostgREST: sem privilégio próprio, só pode virar ind_leitor.
CREATE ROLE ind_autenticador LOGIN NOINHERIT PASSWORD :'senha';
GRANT ind_leitor TO ind_autenticador;
ALTER ROLE ind_autenticador SET default_transaction_read_only = on;
ALTER ROLE ind_autenticador SET timezone = 'America/Fortaleza';
-- Assinatura do JWT interno (scripts/gerar_jwt.sh).
CREATE EXTENSION IF NOT EXISTS pgcrypto;
SQL
