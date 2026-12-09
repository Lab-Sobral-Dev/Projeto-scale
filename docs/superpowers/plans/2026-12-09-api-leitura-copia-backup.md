# API de leitura sobre cópia do backup — Plano de implementação

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Publicar, em `https://indicadores-scale.laboratoriosobral.com.br`, uma API HTTP somente leitura com indicadores do Scale, alimentada por uma cópia do backup diário de produção, sem alterar o Scale.

**Architecture:** Projeto Docker Compose separado (`scale-indicadores`) com quatro serviços: `ind_db` (Postgres da cópia), `ind_loader` (restaura o backup mais novo em `scale_new`, aplica o schema `api`, valida e troca para `scale`), `ind_api` (PostgREST sobre o schema `api`, sem papel anônimo) e `ind_proxy` (nginx que troca `X-API-Key` por um JWT interno). O nginx do host faz só TLS.

**Tech Stack:** `postgres:15` (mesma major da produção, 15.13), bash, SQL, `postgrest/postgrest:v12.2.3`, `nginx:1.27-alpine`, `curlimages/curl:8.11.1` (só testes).

**Spec:** `docs/superpowers/specs/2026-12-08-api-leitura-copia-backup-design.md`

## Global Constraints

- **Nada do Scale muda.** Nenhum arquivo fora de `indicadores/` (exceto este plano e o spec). Nunca rodar `docker compose` na raiz do `Projeto-scale`.
- Todo o código novo fica em `indicadores/`. O compose declara `name: scale-indicadores` (testes: projeto `scale-ind-test`).
- Volume de backups: `projeto-scale_backups_volume`, `external: true`, montado **`:ro`** em `/backups`.
- Arquivo de produção: glob `db-[0-9]*.sql.gz`. Nunca `db-*` (pega `db-hml-*`). Ignorar arquivo modificado há menos de 10 min.
- Nome do arquivo está em hora local: `db-AAAAMMDD-HHMMSS` = `America/Fortaleza`.
- Massa sempre em **gramas**: `registro_pesagem.liquido`, `registro_itemop.quantidade_necessaria/quantidade_pesada` já estão em g. **`bruto` e `tara` estão em kg — não usar.**
- Datas: agrupamento por dia em `America/Fortaleza`; timestamps saem com `-03:00` (`ALTER ROLE ind_autenticador SET timezone = 'America/Fortaleza'`).
- Tolerância de aderência: `abs(pesado − necessário) / necessário > 0.05`.
- Papéis: `ind_admin` (superuser do container, usado pelo loader), `ind_dono` (NOLOGIN, dono das views, lê só as tabelas listadas na Task 4), `ind_autenticador` (LOGIN, NOINHERIT, `default_transaction_read_only = on`), `ind_leitor` (NOLOGIN; `USAGE` em `api` e `SELECT` só nas views públicas). Nenhum papel da API tem `USAGE` em `public`.
- Portas: só `ind_proxy` publica, em `127.0.0.1:8093`. `ind_db` e `ind_api` sem porta.
- Limites (`deploy.resources.limits`): `ind_db` 0.5 CPU / 512M, `ind_loader` 0.5 / 256M, `ind_api` 0.25 / 128M, `ind_proxy` 0.25 / 64M.
- Segredos só em `indicadores/.env` e `indicadores/proxy/chaves.map` na VPS (ambos no `.gitignore`). Testes usam `indicadores/tests/.env.test`, com valores fictícios, versionado.
- Não há Docker local (Windows). Testes rodam na VPS, em `~/projetos/scale-indicadores-dev`, via `indicadores/scripts/testar_na_vps.sh [teste]`. SSH por chave: `ssh -o BatchMode=yes suporte@191.101.18.82`.
- Branch `feat/indicadores-api`. Conventional Commits em pt-BR, commit + push ao fim de cada task.

## Review Focus

1. Pesagem às 21:30 em Fortaleza (00:30 UTC do dia seguinte) cai no dia **local**, não no UTC — teste na Task 4.
2. Backup `db-hml-*` mais novo que o de produção no mesmo diretório é ignorado — teste na Task 2.
3. Backup de produção ainda sendo escrito (< 10 min) é ignorado e o anterior é usado — teste na Task 2.
4. Cliente que manda o próprio `Authorization: Bearer <forjado>` sem chave recebe 401; com chave válida, o JWT dele é descartado — teste na Task 5.
5. A troca diária do banco não derruba a API: depois de uma nova carga, a mesma URL responde 200 com o `arquivo` novo, sem reiniciar `ind_api` — teste na Task 5.

---

## File Structure

```
indicadores/
  compose.yml                 serviços, rede, volumes, limites
  compose.test.yml            override de teste: troca o volume de backups por pasta local, adiciona ind_teste (curl)
  .env.example                variáveis exigidas, sem valores
  .gitignore                  .env, proxy/chaves.map
  initdb/01-papeis.sh         cria papéis e pgcrypto na 1ª subida do ind_db
  loader/carregar.sh          uma execução de carga (seleção → restore → sql → checagem → troca)
  loader/loop.sh              chama carregar.sh a cada $INTERVALO_SEGUNDOS
  sql/10_api_base.sql         schema api, api.carga, api.meta, grants
  sql/20_indicadores.sql      4 views de indicadores + grants
  proxy/default.conf.template nginx: chave → consumidor, JWT, limite, métodos
  scripts/testar_na_vps.sh    sincroniza indicadores/ para a VPS e roda tests/run.sh
  scripts/gerar_jwt.sh        gera o JWT interno a partir de IND_JWT_SECRET
  scripts/nova_chave.sh       cria chave para um consumidor e recarrega o proxy
  scripts/revogar_chave.sh    remove chave de um consumidor e recarrega o proxy
  deploy/nginx-host.conf      server block do host (aplicado com sudo)
  tests/run.sh                sobe projeto scale-ind-test, roda tests/t*.sh, derruba
  tests/lib.sh                asserts e helpers
  tests/.env.test
  tests/fixtures/schema.sql   schema real das tabelas usadas + auth_user (pg_dump -s da produção)
  tests/fixtures/dados_a.sql, dados_b.sql, dados_c.sql
  tests/fixtures/chaves.map   chave fictícia de teste
  tests/t1_papeis.sh … t5_http.sh
  README.md                   operação + guia de consumo para o SBR-custos
```

## Fixtures (valores que os testes usam)

`tests/fixtures/schema.sql`: na VPS, `docker exec scale_db pg_dump -U suporte -d scale -s --no-owner --no-privileges -t auth_user -t registro_balanca -t registro_produto -t registro_materiaprima -t registro_ordemproducao -t registro_itemop -t registro_pesagem`. Só estrutura, sem dados.

`dados_a.sql` (INSERTs; demais colunas NOT NULL com qualquer valor válido; `bruto`/`tara` arbitrários):

| Tabela | Linhas |
|---|---|
| `auth_user` | id 1, username `admin`, password `pbkdf2_sha256$NAO_EXPOR` |
| `registro_balanca` | 1 `Balança A`; 2 `Balança B` |
| `registro_produto` | 1 `Produto X`, código `PX` |
| `registro_materiaprima` | 1 `Açúcar` `MP1`; 2 `Vitamina B12` `MP2` |
| `registro_ordemproducao` | 1 `OP-1` lote `L1` `concluida`, criada `2026-01-05 08:00-03`, concluída `2026-01-05 12:00-03`, produto 1; 2 `OP-2` `L2` `em_andamento`, criada `2026-01-05 09:00-03`, concluída null |
| `registro_itemop` (necessária, pesada, unidade, mp, op) | 1: 1000, 1000, g, 1, 1 · 2: 10, 9, g, 2, 1 · 3: 500, 0, g, 1, 2 · 4: 0, 0, g, 2, 2 |
| `registro_pesagem` (pesador, data_hora, liquido, balança, item, op) | 1: ana, `2026-01-05 09:00-03`, 600, 1, 1, 1 · 2: ana, `2026-01-05 10:00-03`, 400, 1, 1, 1 · 3: bruno, `2026-01-05 21:30-03`, 9, 2, 2, 1 |

`dados_b.sql`: igual a A, mas só a pesagem 1 (dados_ate regride para `2026-01-05 09:00-03`).
`dados_c.sql`: igual a A mais pesagem 4: ana, `2026-01-07 10:00-03`, 50, 1, 1, 1.

`tests/lib.sh` monta os arquivos numa pasta temporária: `montar_backup <dados> <nome> [idade_min]` = `cat schema.sql dados_X.sql | gzip > $BACKUPS/<nome>` + `touch -d "-<idade_min> min"` (padrão 60).

---

### Task 1: Esqueleto do compose, `ind_db`, papéis e harness de teste

**Files:**
- Create: `indicadores/compose.yml`, `indicadores/compose.test.yml`, `indicadores/.env.example`, `indicadores/.gitignore`, `indicadores/initdb/01-papeis.sh`
- Create: `indicadores/scripts/testar_na_vps.sh`, `indicadores/tests/run.sh`, `indicadores/tests/lib.sh`, `indicadores/tests/.env.test`, `indicadores/tests/fixtures/*`
- Test: `indicadores/tests/t1_papeis.sh`

**Interfaces:**
- Produces: variáveis `.env`: `POSTGRES_USER=ind_admin`, `POSTGRES_PASSWORD`, `IND_AUTH_PASSWORD`, `IND_JWT_SECRET` (≥ 32 caracteres), `IND_JWT`, `INTERVALO_SEGUNDOS=3600`, `IDADE_MIN_MINUTOS=10`.
- Produces (`tests/lib.sh`): `assert_eq <esperado> <obtido> <mensagem>`, `sql <banco> <query>` (psql `-At` como `ind_admin` no `ind_db`), `sql_leitor <query>` (conecta como `ind_autenticador` no banco `scale`, `SET ROLE ind_leitor`, roda; devolve saída ou falha), `montar_backup`, `limpar_backups`, `carregar` (= `docker compose run --rm ind_loader /app/carregar.sh`), `http <caminho> [curl args…]` (imprime status HTTP, via `ind_teste` contra `http://ind_proxy`).
- Produces: `tests/run.sh [tNome]` → `docker compose -p scale-ind-test -f compose.yml -f compose.test.yml --env-file tests/.env.test up -d`, roda os testes (todos ou um), imprime `OK`/`FALHOU` por teste, `down -v` ao fim, sai ≠ 0 se algum falhar.
- Produces: `scripts/testar_na_vps.sh [tNome]` → `tar` de `indicadores/` (sem `.env` nem `chaves.map`) via ssh para `~/projetos/scale-indicadores-dev` e executa `tests/run.sh` lá.

- [ ] **Step 1: Gerar `tests/fixtures/schema.sql`** com o `pg_dump -s` da seção Fixtures e escrever `dados_a/b/c.sql`.
- [ ] **Step 2: Escrever `tests/t1_papeis.sh`**

```bash
assert_eq "t" "$(sql postgres "select rolcanlogin from pg_roles where rolname='ind_autenticador'")" "autenticador faz login"
assert_eq "f" "$(sql postgres "select rolcanlogin from pg_roles where rolname='ind_leitor'")" "leitor não faz login"
assert_eq "f" "$(sql postgres "select rolcanlogin from pg_roles where rolname='ind_dono'")" "dono não faz login"
assert_eq "t" "$(sql postgres "select pg_has_role('ind_autenticador','ind_leitor','member')")" "autenticador pode virar leitor"
assert_eq "f" "$(sql postgres "select rolinherit from pg_roles where rolname='ind_autenticador'")" "autenticador NOINHERIT"
assert_eq "1" "$(sql postgres "select count(*) from pg_db_role_setting s join pg_roles r on r.oid=s.setrole where r.rolname='ind_autenticador' and 'default_transaction_read_only=on' = any(s.setconfig)")" "autenticador read-only"
assert_eq "pgcrypto" "$(sql postgres "select extname from pg_extension where extname='pgcrypto'")" "pgcrypto no banco postgres"
```

- [ ] **Step 3: Rodar** `indicadores/scripts/testar_na_vps.sh t1_papeis` — esperado: FALHOU (papéis inexistentes).
- [ ] **Step 4: Implementar** `compose.yml` (só `ind_db` por enquanto: `postgres:15`, volume nomeado `ind_pgdata`, `./initdb:/docker-entrypoint-initdb.d:ro`, healthcheck `pg_isready`, rede `ind_rede`, sem `ports`), `compose.test.yml` e `initdb/01-papeis.sh` (cria os 4 papéis das Global Constraints; senha do autenticador de `$IND_AUTH_PASSWORD`; `ALTER ROLE ind_autenticador SET default_transaction_read_only = on`, `SET timezone = 'America/Fortaleza'`; `ALTER ROLE ind_leitor SET statement_timeout = '15s'`; `CREATE EXTENSION pgcrypto` em `postgres`).
- [ ] **Step 5: Rodar** `testar_na_vps.sh t1_papeis` — esperado: OK.
- [ ] **Step 6: Commit** — `feat(indicadores): compose separado com banco da copia e papeis`.

---

### Task 2: Loader — seleção do arquivo

**Files:**
- Create: `indicadores/loader/carregar.sh` (só a função de seleção e o esqueleto), adicionar `ind_loader` ao `compose.yml`
- Test: `indicadores/tests/t2_selecao.sh`

**Interfaces:**
- Produces: `carregar.sh` pode ser `source`ado com `CARREGAR_SO_FUNCOES=1` (não executa o fluxo). Função `selecionar_arquivo <dir> <idade_min>` → imprime o caminho do `db-[0-9]*.sql.gz` mais novo pelo **nome** com mtime ≥ `idade_min` minutos; imprime nada e retorna 1 se não houver.
- Produces: serviço `ind_loader` — `postgres:15`, `command: /app/loop.sh` (loop.sh vem na Task 3), monta `./loader:/app:ro`, `./sql:/sql:ro`, backups em `/backups:ro`, `PGHOST=ind_db`, `PGUSER`/`PGPASSWORD` do `.env`, `depends_on ind_db: service_healthy`.

- [ ] **Step 1: Escrever `tests/t2_selecao.sh`** (executa `selecionar_arquivo /backups 10` dentro do `ind_loader` com `CARREGAR_SO_FUNCOES=1`)

```bash
limpar_backups
assert_eq "" "$(selecionar)" "diretório vazio: nada"
montar_backup dados_a db-20260105-220000.sql.gz 60
montar_backup dados_a db-hml-20260108-220000.sql.gz 60
assert_eq "/backups/db-20260105-220000.sql.gz" "$(selecionar)" "ignora hml mais novo"
montar_backup dados_c db-20260107-220000.sql.gz 3
assert_eq "/backups/db-20260105-220000.sql.gz" "$(selecionar)" "ignora arquivo com menos de 10 min"
montar_backup dados_c db-20260106-220000.sql.gz 30
assert_eq "/backups/db-20260106-220000.sql.gz" "$(selecionar)" "mais novo pelo nome entre os elegíveis"
```

- [ ] **Step 2: Rodar** `testar_na_vps.sh t2_selecao` — esperado: FALHOU.
- [ ] **Step 3: Implementar `selecionar_arquivo`** com `find "$dir" -maxdepth 1 -name 'db-[0-9]*.sql.gz' -mmin +"$idade"` ordenado por nome, o último.
- [ ] **Step 4: Rodar** — esperado: OK (t1 continua OK).
- [ ] **Step 5: Commit** — `feat(indicadores): loader seleciona o backup de producao elegivel`.

---

### Task 3: Loader — restore, schema base, checagem e troca atômica

**Files:**
- Modify: `indicadores/loader/carregar.sh`
- Create: `indicadores/loader/loop.sh`, `indicadores/sql/10_api_base.sql`
- Test: `indicadores/tests/t3_carga.sh`

**Interfaces:**
- Consumes: `selecionar_arquivo` (Task 2).
- Produces: `api.carga(arquivo text, iniciado_em timestamptz, concluido_em timestamptz, status text check (status in ('ok','falha')), erro text, dados_ate timestamptz)` — sem PK, ordenada por `iniciado_em`.
- Produces: view `api.meta` (uma linha, da última carga `ok`): `arquivo`, `backup_em` (timestamptz do nome do arquivo, em `America/Fortaleza`), `carregado_em`, `dados_ate`, `ultima_falha_em`, `ultima_falha_erro` (falha mais recente **posterior** à última ok; null se não houver). `GRANT SELECT` só para `ind_leitor`; `api.carga` sem grant para ele.
- Produces: `sql/*.sql` são aplicados em ordem alfabética, com `ON_ERROR_STOP`, no banco `scale_new`; views criadas sob `SET ROLE ind_dono`. Task 4 só acrescenta arquivo.
- Produces: o loader roda `select count(*) from api.<view>` como `ind_leitor` em **todas** as views com grant para ele (descobertas via `information_schema.role_table_grants`), então a Task 4 não mexe no loader.

Fluxo de `carregar.sh` (spec 8.2), sob `flock -n /tmp/carga.lock` (outra execução em curso → sai 0 com aviso):
1. `selecionar_arquivo /backups $IDADE_MIN_MINUTOS`; nada → sai 0.
2. Se `scale` existe e há linha `ok` em `api.carga` com esse `arquivo` → sai 0 ("já carregado").
3. `gzip -t`; falha → registra falha, sai 1.
4. `DROP DATABASE IF EXISTS scale_new WITH (FORCE)`; `CREATE DATABASE scale_new`.
5. `gunzip -c | psql -v ON_ERROR_STOP=1 -q -d scale_new`.
6. Aplica `sql/*.sql`.
7. Copia o histórico de `scale.api.carga` (se existir) para `scale_new` (`\copy … to stdout | \copy … from stdin`) e insere a linha `ok` atual com `dados_ate = (select max(data_hora) from public.registro_pesagem)`.
8. Checagens: `dados_ate` não nulo; `dados_ate` ≥ o da última `ok` anterior; `count(*)` de cada view como `ind_leitor`. Falha → `DROP DATABASE scale_new`, registra falha, sai 1.
9. Troca: `ALTER DATABASE scale ALLOW_CONNECTIONS false`; `pg_terminate_backend` das conexões de `scale`; `scale → scale_old`; `scale_new → scale`; `DROP DATABASE scale_old WITH (FORCE)`; `NOTIFY pgrst, 'reload schema'` em `scale`. Sem `scale` anterior: só renomeia.

"Registra falha" = insere linha `falha` (com `erro`) em `scale.api.carga`, se `scale` existir; sempre loga em stdout no formato `carga arquivo=<nome> status=<ok|falha> duracao=<s>s erro=<msg>`.

`loop.sh`: `while true; do /app/carregar.sh; sleep "$INTERVALO_SEGUNDOS"; done` (falha não encerra o loop).

- [ ] **Step 1: Escrever `tests/t3_carga.sh`**

```bash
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
assert_eq "1" "$(sql scale "select count(*) from api.carga where status='falha' and erro like '%dados_ate%'")" "falha registrada"
rm "$BACKUPS/db-20260106-220000.sql.gz"

printf 'lixo' > "$BACKUPS/db-20260107-220000.sql.gz"; touch -d '-60 min' "$BACKUPS/db-20260107-220000.sql.gz"
carregar || true
assert_eq "db-20260105-220000.sql.gz" "$(sql_leitor "select arquivo from api.meta")" "gzip corrompido não troca"
assert_eq "t" "$(sql_leitor "select ultima_falha_erro is not null from api.meta")" "meta mostra a falha"
rm "$BACKUPS/db-20260107-220000.sql.gz"

montar_backup dados_c db-20260108-220000.sql.gz
carregar
assert_eq "db-20260108-220000.sql.gz|2026-01-07 10:00:00-03|" "$(sql_leitor "select arquivo, dados_ate, ultima_falha_erro from api.meta")" "nova carga troca e zera falha"
assert_eq "ok,falha,falha,ok" "$(sql scale "select string_agg(status, ',' order by iniciado_em) from api.carga")" "histórico preservado"
assert_eq "f" "$(sql postgres "select exists(select 1 from pg_database where datname in ('scale_new','scale_old'))")" "sem bancos sobrando"
! sql_leitor "select 1 from api.carga" 2>/dev/null || { echo "leitor leu api.carga"; exit 1; }
```

- [ ] **Step 2: Rodar** `testar_na_vps.sh t3_carga` — esperado: FALHOU.
- [ ] **Step 3: Implementar** `sql/10_api_base.sql`, o fluxo de `carregar.sh` e `loop.sh`.
- [ ] **Step 4: Rodar** `testar_na_vps.sh` (todos) — esperado: t1–t3 OK.
- [ ] **Step 5: Commit** — `feat(indicadores): carga diaria com troca atomica e historico`.

---

### Task 4: Views de indicadores e isolamento de `public`

**Files:**
- Create: `indicadores/sql/20_indicadores.sql`
- Test: `indicadores/tests/t4_indicadores.sh`

**Interfaces:**
- Consumes: aplicação de `sql/*.sql` e checagem automática das views (Task 3).
- Produces: em `10_api_base.sql` ou aqui, `GRANT USAGE ON SCHEMA public TO ind_dono` + `SELECT` **só** em `registro_balanca, registro_produto, registro_materiaprima, registro_ordemproducao, registro_itemop, registro_pesagem`. Views com `security_barrier`, dono `ind_dono`, `SELECT` para `ind_leitor`. `dia = (data_hora at time zone 'America/Fortaleza')::date`.

| View | Colunas (nesta ordem) | Grão |
|---|---|---|
| `api.pesagens_dia` | `dia, balanca_id, balanca, produto_id, produto, pesador, pesagens, liquido_total_g, liquido_medio_g` | dia × balança × produto (da OP) × pesador |
| `api.consumo_mp_dia` | `dia, materia_prima_id, materia_prima, codigo_interno, pesagens, consumido_g` | dia × matéria-prima (do ItemOP) |
| `api.ops_status` | `dia_criacao, status, produto_id, produto, ops, horas_media_conclusao` | dia de `criada_em` × status × produto; horas = média de `concluida_em − criada_em` em horas, `round(...,2)`, null sem concluídas |
| `api.aderencia_item` | `item_op_id, op_id, op_numero, lote, op_status, produto, materia_prima_id, materia_prima, unidade, necessario_g, pesado_g, desvio_g, desvio_pct, fora_tolerancia` | um por `ItemOP`; `desvio_pct = round(100*desvio/necessario, 2)`; necessário 0 → `desvio_pct` e `fora_tolerancia` null |

`liquido_medio_g` com `round(…, 3)`.

- [ ] **Step 1: Escrever `tests/t4_indicadores.sh`** (carrega `dados_a` antes)

```bash
q() { sql_leitor "$1"; }
assert_eq "2026-01-05|Balança A|Produto X|ana|2|1000.000000|500.000
2026-01-05|Balança B|Produto X|bruno|1|9.000000|9.000" \
  "$(q "select dia,balanca,produto,pesador,pesagens,liquido_total_g,liquido_medio_g from api.pesagens_dia order by balanca")" "pesagens por dia local (21:30 fica em 05/01)"
assert_eq "2026-01-05|Açúcar|2|1000.000000
2026-01-05|Vitamina B12|1|9.000000" "$(q "select dia,materia_prima,pesagens,consumido_g from api.consumo_mp_dia order by materia_prima")" "consumo por MP"
assert_eq "2026-01-05|concluida|1|4.00
2026-01-05|em_andamento|1|" "$(q "select dia_criacao,status,ops,horas_media_conclusao from api.ops_status order by status")" "ops por status"
assert_eq "1|0.000000|0.00|f
2|-1.000000|-10.00|t
3|-500.000000|-100.00|t
4|0.000000||" "$(q "select item_op_id,desvio_g,desvio_pct,fora_tolerancia from api.aderencia_item order by 1")" "aderência e necessário zero"
for t in auth_user registro_pesagem; do
  ! q "select 1 from public.$t" 2>/dev/null || { echo "leitor leu public.$t"; exit 1; }
done
assert_eq "0" "$(sql scale "select count(*) from information_schema.role_table_grants where grantee='ind_dono' and table_name='auth_user'")" "dono não lê auth_user"
```

(Os decimais exatos seguem o tipo `numeric` da produção; se o schema real tiver outra escala, ajustar o texto esperado, não o arredondamento definido acima.)

- [ ] **Step 2: Rodar** `testar_na_vps.sh t4_indicadores` — esperado: FALHOU.
- [ ] **Step 3: Implementar** `sql/20_indicadores.sql`.
- [ ] **Step 4: Rodar** todos — esperado: t1–t4 OK.
- [ ] **Step 5: Commit** — `feat(indicadores): views de pesagens, consumo, OPs e aderencia`.

---

### Task 5: PostgREST, JWT interno e `ind_proxy` com chave de API

**Files:**
- Modify: `indicadores/compose.yml` (serviços `ind_api`, `ind_proxy`), `indicadores/compose.test.yml` (serviço `ind_teste`)
- Create: `indicadores/proxy/default.conf.template`, `indicadores/scripts/gerar_jwt.sh`, `indicadores/scripts/nova_chave.sh`, `indicadores/scripts/revogar_chave.sh`
- Test: `indicadores/tests/t5_http.sh`

**Interfaces:**
- Consumes: papéis (Task 1), views (Tasks 3–4).
- Produces: `ind_api` — `postgrest/postgrest:v12.2.3`; `PGRST_DB_URI=postgres://ind_autenticador:${IND_AUTH_PASSWORD}@ind_db:5432/scale`, `PGRST_DB_SCHEMAS=api`, **sem** `PGRST_DB_ANON_ROLE`, `PGRST_JWT_SECRET=${IND_JWT_SECRET}`, `PGRST_DB_MAX_ROWS=10000`.
- Produces: `ind_proxy` — `nginx:1.27-alpine`, `ports: 127.0.0.1:8093:80`, template em `/etc/nginx/templates/`, `./proxy/chaves.map:/etc/nginx/chaves.map:ro`, env `IND_JWT`. Configuração:
  - `map $http_x_api_key $consumidor { default ""; include /etc/nginx/chaves.map; }` — linhas `"<chave>" "<nome>";`
  - sem consumidor → 401 `{"erro":"chave de API ausente ou inválida"}`
  - métodos ≠ GET/HEAD → 405
  - `limit_req_zone $consumidor zone=ind:1m rate=5r/s;` `burst=20 nodelay`, `limit_req_status 429`
  - `proxy_set_header Authorization "Bearer ${IND_JWT}"`, `proxy_set_header X-Api-Key ""`
  - `log_format` com `$consumidor` e `$http_x_forwarded_for`; nunca `$http_x_api_key`
- Produces: `scripts/gerar_jwt.sh` → imprime JWT HS256 `{"role":"ind_leitor"}` (sem `exp`; revogação = trocar `IND_JWT_SECRET`), calculado no `ind_db` com pgcrypto: `b64url(x) = translate(encode(x,'base64'), E'+/=\n', '-_')`, assinatura `hmac(header || '.' || payload, secret, 'sha256')`.
- Produces: `scripts/nova_chave.sh <consumidor>` → gera 32 bytes aleatórios em hex (`od -An -tx1 -N32 /dev/urandom | tr -d ' \n'`), recusa nome repetido, acrescenta em `proxy/chaves.map` (`chmod 600`), `docker compose exec ind_proxy nginx -s reload`, imprime a chave uma única vez. `revogar_chave.sh <consumidor>` remove a linha e recarrega.

- [ ] **Step 1: Escrever `tests/t5_http.sh`** (`.env.test` traz um `IND_JWT` gerado com o segredo de teste; `compose.test.yml` monta `tests/fixtures/chaves.map`, versionado, com `"chave-teste" "teste";`; carrega `dados_a`)

```bash
assert_eq "401" "$(http /pesagens_dia)" "sem chave"
assert_eq "401" "$(http /pesagens_dia -H 'X-API-Key: errada')" "chave errada"
assert_eq "401" "$(http /pesagens_dia -H 'Authorization: Bearer forjado')" "JWT do cliente sem chave"
assert_eq "200" "$(http /pesagens_dia -H 'X-API-Key: chave-teste')" "chave certa"
assert_eq "200" "$(http /meta -H 'X-API-Key: chave-teste' -H 'Authorization: Bearer forjado')" "JWT do cliente descartado"
assert_eq "405" "$(http /pesagens_dia -X POST -H 'X-API-Key: chave-teste')" "POST"
assert_eq "404" "$(http /auth_user -H 'X-API-Key: chave-teste')" "public invisível"
assert_eq "401" "$(docker compose exec -T ind_teste curl -s -o /dev/null -w '%{http_code}' http://ind_api:3000/meta)" "PostgREST direto sem JWT"
# Review Focus 5: troca de banco sem reiniciar a API
montar_backup dados_c db-20260108-220000.sql.gz; carregar
assert_eq '"db-20260108-220000.sql.gz"' "$(docker compose exec -T ind_teste curl -s -H 'X-API-Key: chave-teste' -H 'Accept: application/vnd.pgrst.object+json' http://ind_proxy/meta | sed -E 's/.*"arquivo":("[^"]+").*/\1/')" "API segue após a troca"
# 40 requisições numa única chamada de curl, para passar de 5 r/s
codigos=$(docker compose exec -T ind_teste curl -s -o /dev/null -w '%{http_code}\n' -H 'X-API-Key: chave-teste' $(printf 'http://ind_proxy/meta %.0s' $(seq 40)) | sort -u | tr '\n' ' ')
[[ "$codigos" == *429* ]] || { echo "limite não aplicado: $codigos"; exit 1; }
```

- [ ] **Step 2: Rodar** `testar_na_vps.sh t5_http` — esperado: FALHOU.
- [ ] **Step 3: Implementar** serviços, template e scripts. Gerar o `IND_JWT` do `.env.test` com `gerar_jwt.sh`.
- [ ] **Step 4: Rodar** todos — esperado: t1–t5 OK. Se o PostgREST não reconectar após a troca, adicionar ao loader uma espera de `/ready` (porta admin `PGRST_ADMIN_SERVER_PORT=3001`) antes de encerrar, e repetir o teste.
- [ ] **Step 5: Commit** — `feat(indicadores): PostgREST com proxy de chave de API`.

---

### Task 6: Produção — deploy na VPS, nginx do host e guia do consumidor

**Files:**
- Create: `indicadores/deploy/nginx-host.conf`, `indicadores/README.md`

**Interfaces:**
- Consumes: tudo acima.
- Produces: `deploy/nginx-host.conf` — `server_name indicadores-scale.laboratoriosobral.com.br`, `proxy_pass http://127.0.0.1:8093`, `X-Forwarded-For`/`X-Real-IP`, bloco `# allow <IP da empresa>; deny all;` comentado, porta 80 só (o certbot acrescenta o 443).
- Produces: `README.md` em duas partes. **Operação:** subir, ver logs, rodar carga manual (`docker compose exec ind_loader /app/carregar.sh`), criar/revogar chave, trocar segredo do JWT, onde ver falhas (`/meta`, `docker compose logs ind_loader`). **Consumo (para o SBR-custos):** URL base, cabeçalho `X-API-Key`, as 5 rotas com colunas e unidades (g, horário de Fortaleza), filtros PostgREST (`?dia=gte.2026-11-01&dia=lt.2026-12-01`, `select=`, `order=`), paginação (`limit`/`offset`, máximo 10000 por resposta, `Prefer: count=exact` → total no `Content-Range`), códigos 401/405/429, regra de defasagem (cópia do backup das 22:00; alertar se `dados_ate` tiver mais de 36 h), exemplo `curl`.

- [ ] **Step 1: Escrever** `deploy/nginx-host.conf` e `README.md`.
- [ ] **Step 2: Merge** `feat/indicadores-api` em `producao`, push, e na VPS `cd ~/projetos/Projeto-scale && git pull` (só traz `indicadores/` e docs; o Scale não é rebuildado).
- [ ] **Step 3: Configurar** em `~/projetos/Projeto-scale/indicadores`: `.env` com segredos novos (`openssl rand -hex 32` para senhas e `IND_JWT_SECRET`), `IND_JWT` via `scripts/gerar_jwt.sh`, `touch proxy/chaves.map && chmod 600 proxy/chaves.map`.
- [ ] **Step 4: Subir** `docker compose up -d` e forçar a 1ª carga: `docker compose exec ind_loader /app/carregar.sh`. Esperado no log: `status=ok`. Registrar a duração e `docker exec` + `select pg_size_pretty(pg_database_size('scale'))` (meta da fase 1 do spec).
- [ ] **Step 5: Conferir** contra a produção (só leitura): total de pesagens e soma de `liquido` do dia anterior em `scale_db` = soma de `pesagens`/`liquido_total_g` em `api.pesagens_dia` para o mesmo dia.
- [ ] **Step 6: Criar a chave** `scripts/nova_chave.sh sbr-custos` e testar local: `curl -s -H "X-API-Key: <chave>" http://127.0.0.1:8093/meta` → 200 com o arquivo do dia.
- [ ] **Step 7: Passar ao usuário** (exige sudo e DNS, não executar): registro DNS `indicadores-scale` → IP da VPS; `sudo cp deploy/nginx-host.conf /etc/nginx/sites-available/indicadores-scale && sudo ln -s ../sites-available/indicadores-scale /etc/nginx/sites-enabled/ && sudo nginx -t && sudo systemctl reload nginx && sudo certbot --nginx -d indicadores-scale.laboratoriosobral.com.br`. Depois: `curl -s -o /dev/null -w '%{http_code}' https://indicadores-scale.laboratoriosobral.com.br/meta` → 401 sem chave, 200 com.
- [ ] **Step 8: No dia seguinte**, conferir que a carga das ~22:10 rodou sozinha (`/meta.arquivo` = `db-<hoje>-22*.sql.gz`).
- [ ] **Step 9: Commit** — `docs(indicadores): deploy e guia de consumo da API`.
