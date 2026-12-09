-- Views de indicadores (spec 8.4). Aplicado pelo loader após 10_api_base.sql.
-- Massa em gramas (liquido e quantidades do ItemOP já são g; bruto/tara são kg e não entram).
-- Dia = data local em America/Fortaleza.

-- ind_dono lê só o que os indicadores usam: nada de auth_user, tokens ou auditoria.
GRANT USAGE ON SCHEMA public TO ind_dono;
GRANT SELECT ON public.registro_balanca, public.registro_produto, public.registro_materiaprima,
                public.registro_ordemproducao, public.registro_itemop, public.registro_pesagem
  TO ind_dono;

SET ROLE ind_dono;

CREATE VIEW api.pesagens_dia WITH (security_barrier) AS
SELECT (p.data_hora AT TIME ZONE 'America/Fortaleza')::date AS dia,
       b.id                       AS balanca_id,
       b.nome                     AS balanca,
       pr.id                      AS produto_id,
       pr.nome                    AS produto,
       p.pesador,
       count(*)                   AS pesagens,
       sum(p.liquido)             AS liquido_total_g,
       round(avg(p.liquido), 3)   AS liquido_medio_g
FROM public.registro_pesagem p
JOIN public.registro_ordemproducao op ON op.id = p.op_id
JOIN public.registro_produto pr       ON pr.id = op.produto_id
LEFT JOIN public.registro_balanca b   ON b.id = p.balanca_id
GROUP BY 1, b.id, b.nome, pr.id, pr.nome, p.pesador;

CREATE VIEW api.consumo_mp_dia WITH (security_barrier) AS
SELECT (p.data_hora AT TIME ZONE 'America/Fortaleza')::date AS dia,
       mp.id             AS materia_prima_id,
       mp.nome           AS materia_prima,
       mp.codigo_interno,
       count(*)          AS pesagens,
       sum(p.liquido)    AS consumido_g
FROM public.registro_pesagem p
JOIN public.registro_itemop i         ON i.id = p.item_op_id
JOIN public.registro_materiaprima mp  ON mp.id = i.materia_prima_id
GROUP BY 1, mp.id, mp.nome, mp.codigo_interno;

CREATE VIEW api.ops_status WITH (security_barrier) AS
SELECT (op.criada_em AT TIME ZONE 'America/Fortaleza')::date AS dia_criacao,
       op.status,
       pr.id    AS produto_id,
       pr.nome  AS produto,
       count(*) AS ops,
       round(avg(extract(epoch FROM op.concluida_em - op.criada_em)) / 3600, 2) AS horas_media_conclusao
FROM public.registro_ordemproducao op
JOIN public.registro_produto pr ON pr.id = op.produto_id
GROUP BY 1, op.status, pr.id, pr.nome;

-- Um registro por ItemOP. Tolerância: |pesado − necessário| / necessário > 5%.
CREATE VIEW api.aderencia_item WITH (security_barrier) AS
SELECT i.id                     AS item_op_id,
       op.id                    AS op_id,
       op.numero                AS op_numero,
       op.lote,
       op.status                AS op_status,
       pr.nome                  AS produto,
       mp.id                    AS materia_prima_id,
       mp.nome                  AS materia_prima,
       i.unidade,
       i.quantidade_necessaria  AS necessario_g,
       i.quantidade_pesada      AS pesado_g,
       i.quantidade_pesada - i.quantidade_necessaria AS desvio_g,
       CASE WHEN i.quantidade_necessaria <> 0 THEN
         round(100 * (i.quantidade_pesada - i.quantidade_necessaria) / i.quantidade_necessaria, 2)
       END                      AS desvio_pct,
       CASE WHEN i.quantidade_necessaria <> 0 THEN
         abs(i.quantidade_pesada - i.quantidade_necessaria) / i.quantidade_necessaria > 0.05
       END                      AS fora_tolerancia
FROM public.registro_itemop i
JOIN public.registro_ordemproducao op ON op.id = i.op_id
JOIN public.registro_produto pr       ON pr.id = op.produto_id
JOIN public.registro_materiaprima mp  ON mp.id = i.materia_prima_id;

-- Um registro por OP, com a primeira e a última pesagem (null/0 se ainda não houve pesagem).
-- LATERAL: filtro por OP não agrega as pesagens das outras.
CREATE VIEW api.ops WITH (security_barrier) AS
SELECT op.id               AS op_id,
       op.numero           AS op_numero,
       op.lote,
       op.status,
       pr.id               AS produto_id,
       pr.nome             AS produto,
       op.criada_em,
       pe.primeira         AS primeira_pesagem_em,
       pe.ultima           AS ultima_pesagem_em,
       op.concluida_em,
       pe.pesagens,
       pe.pesado_total_g
FROM public.registro_ordemproducao op
JOIN public.registro_produto pr ON pr.id = op.produto_id
CROSS JOIN LATERAL (
  SELECT min(p.data_hora)            AS primeira,
         max(p.data_hora)            AS ultima,
         count(*)                    AS pesagens,
         coalesce(sum(p.liquido), 0) AS pesado_total_g
  FROM public.registro_pesagem p
  WHERE p.op_id = op.id
) pe;

GRANT SELECT ON api.pesagens_dia, api.consumo_mp_dia, api.ops_status, api.aderencia_item, api.ops TO ind_leitor;

RESET ROLE;
