-- Aplicado pelo loader no banco scale_new, como ind_admin, logo após o restore.
-- Tabelas restauradas ficam em public; a API só enxerga o schema api (spec 8.3).

-- PG15 dá USAGE em public a PUBLIC: retira, para nenhum papel da API alcançar as tabelas.
REVOKE ALL ON SCHEMA public FROM PUBLIC;

CREATE SCHEMA api AUTHORIZATION ind_dono;
GRANT USAGE ON SCHEMA api TO ind_leitor;

-- Histórico de cargas. O loader copia as linhas do banco anterior a cada troca.
CREATE TABLE api.carga (
  arquivo      text        NOT NULL,
  iniciado_em  timestamptz NOT NULL,
  concluido_em timestamptz,
  status       text        NOT NULL CHECK (status IN ('ok', 'falha')),
  etapa        text,  -- rótulo fixo da etapa que falhou; é o único detalhe exposto em /meta
  erro         text,  -- stderr bruto (pode conter linhas do dump): nunca exposto na API
  dados_ate    timestamptz
);
GRANT SELECT ON api.carga TO ind_dono;

SET ROLE ind_dono;

-- GET /meta: até quando o dado vale. Última carga ok + falha mais recente depois dela.
CREATE VIEW api.meta WITH (security_barrier) AS
WITH ok AS (
  SELECT * FROM api.carga WHERE status = 'ok' ORDER BY iniciado_em DESC LIMIT 1
), falha AS (
  SELECT f.* FROM api.carga f, ok
  WHERE f.status = 'falha' AND f.iniciado_em > ok.iniciado_em
  ORDER BY f.iniciado_em DESC LIMIT 1
)
SELECT ok.arquivo,
       -- o nome do arquivo traz a hora local (America/Fortaleza)
       to_timestamp(substring(ok.arquivo FROM 'db-(\d{8}-\d{6})'), 'YYYYMMDD-HH24MISS')::timestamp
         AT TIME ZONE 'America/Fortaleza'           AS backup_em,
       ok.concluido_em                              AS carregado_em,
       ok.dados_ate,
       falha.iniciado_em                            AS ultima_falha_em,
       falha.etapa                                  AS ultima_falha_etapa
FROM ok LEFT JOIN falha ON true;

GRANT SELECT ON api.meta TO ind_leitor;

RESET ROLE;
