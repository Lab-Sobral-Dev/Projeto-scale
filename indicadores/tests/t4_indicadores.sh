# Views de indicadores (spec 8.4) e isolamento de public (spec 8.3).
limpar_backups; sql postgres "drop database if exists scale with (force)" 2>/dev/null
montar_backup dados_a db-20260105-220000.sql.gz
carregar >/dev/null
q() { sql_leitor "$1"; }

assert_eq "2026-01-05|Balança A|Produto X|ana|2|1000.000000|500.000
2026-01-05|Balança B|Produto X|bruno|1|9.000000|9.000" \
  "$(q "select dia,balanca,produto,pesador,pesagens,liquido_total_g,liquido_medio_g from api.pesagens_dia order by balanca")" \
  "pesagens por dia local (21:30 fica em 05/01)"
assert_eq "2026-01-05|Açúcar|2|1000.000000
2026-01-05|Vitamina B12|1|9.000000" \
  "$(q "select dia,materia_prima,pesagens,consumido_g from api.consumo_mp_dia order by materia_prima")" "consumo por MP"
assert_eq "2026-01-05|concluida|1|4.00
2026-01-05|em_andamento|1|" \
  "$(q "select dia_criacao,status,ops,horas_media_conclusao from api.ops_status order by status")" "ops por status"
assert_eq "1|0.000000|0.00|f
2|-1.000000|-10.00|t
3|-500.000000|-100.00|t
4|0.000000||" \
  "$(q "select item_op_id,desvio_g,desvio_pct,fora_tolerancia from api.aderencia_item order by 1")" "aderência e necessário zero"
assert_eq "OP-1|L1|concluida|Produto X|2026-01-05 08:00:00-03|2026-01-05 09:00:00-03|2026-01-05 21:30:00-03|2026-01-05 12:00:00-03|3|1009.000000
OP-2|L2|em_andamento|Produto X|2026-01-05 09:00:00-03||||0|0" \
  "$(q "select op_numero,lote,status,produto,criada_em,primeira_pesagem_em,ultima_pesagem_em,concluida_em,pesagens,pesado_total_g from api.ops order by op_id")" \
  "ops: primeira e última pesagem (OP sem pesagem fica null/0)"
assert_eq "op_id,op_numero,lote,status,produto_id,produto,criada_em,primeira_pesagem_em,ultima_pesagem_em,concluida_em,pesagens,pesado_total_g" \
  "$(sql scale "select string_agg(column_name, ',' order by ordinal_position) from information_schema.columns where table_schema='api' and table_name='ops'")" \
  "colunas de ops"
assert_eq "dia,balanca_id,balanca,produto_id,produto,pesador,pesagens,liquido_total_g,liquido_medio_g" \
  "$(sql scale "select string_agg(column_name, ',' order by ordinal_position) from information_schema.columns where table_schema='api' and table_name='pesagens_dia'")" \
  "colunas de pesagens_dia"
assert_eq "item_op_id,op_id,op_numero,lote,op_status,produto,materia_prima_id,materia_prima,unidade,necessario_g,pesado_g,desvio_g,desvio_pct,fora_tolerancia" \
  "$(sql scale "select string_agg(column_name, ',' order by ordinal_position) from information_schema.columns where table_schema='api' and table_name='aderencia_item'")" \
  "colunas de aderencia_item"
for t in auth_user registro_pesagem; do
  if q "select 1 from public.$t" >/dev/null 2>&1; then echo "  FALHOU: leitor leu public.$t"; exit 1; fi
  echo "  ok: leitor não lê public.$t"
done
assert_eq "0" "$(sql scale "select count(*) from information_schema.role_table_grants where grantee='ind_dono' and table_name='auth_user'")" "dono não lê auth_user"
