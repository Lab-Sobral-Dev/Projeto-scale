# API de indicadores do Scale

API HTTP **somente leitura** com indicadores do Scale, servida a partir de uma
**cópia restaurada do backup diário de produção**. O Scale não é alterado nem
consultado por ela.

Design: `docs/superpowers/specs/2026-12-08-api-leitura-copia-backup-design.md`.

```
backup das 22:00 (Scale) ─▶ ind_loader ─▶ ind_db (banco "scale", schema api)
SBR-custos ─HTTPS + X-API-Key─▶ nginx do host ─▶ ind_proxy ─JWT─▶ ind_api (PostgREST) ─▶ ind_db
```

---

## Parte 1 — Consumo (para o SBR-custos)

**URL base:** `https://indicadores-scale.laboratoriosobral.com`

**Autenticação:** cabeçalho `X-API-Key: <chave>` em toda requisição.

```bash
curl -s -H "X-API-Key: $CHAVE" \
  "https://indicadores-scale.laboratoriosobral.com/pesagens_dia?dia=gte.2026-11-01&dia=lt.2026-12-01&order=dia"
```

Respostas são **arrays JSON**. Números saem como número; massa sempre em **gramas**;
datas no horário de **Fortaleza** (`-03:00`).

### Rotas

| Rota | Uma linha por | Colunas |
|---|---|---|
| `GET /meta` | — (uma linha só) | `arquivo`, `backup_em`, `carregado_em`, `dados_ate`, `ultima_falha_em`, `ultima_falha_etapa` |
| `GET /pesagens_dia` | dia × balança × produto × pesador | `dia`, `balanca_id`, `balanca`, `produto_id`, `produto`, `pesador`, `pesagens`, `liquido_total_g`, `liquido_medio_g` |
| `GET /consumo_mp_dia` | dia × matéria-prima | `dia`, `materia_prima_id`, `materia_prima`, `codigo_interno`, `pesagens`, `consumido_g` |
| `GET /ops_status` | dia de criação × status × produto | `dia_criacao`, `status` (`aberta`, `em_andamento`, `concluida`, `cancelada`), `produto_id`, `produto`, `ops`, `horas_media_conclusao` (null sem OP concluída) |
| `GET /ops` | OP | `op_id`, `op_numero`, `lote`, `status`, `produto_id`, `produto`, `criada_em`, `primeira_pesagem_em`, `ultima_pesagem_em` (null sem pesagem), `concluida_em`, `pesagens`, `pesado_total_g` |
| `GET /aderencia_item` | item de OP | `item_op_id`, `op_id`, `op_numero`, `lote`, `op_status`, `produto`, `materia_prima_id`, `materia_prima`, `unidade`, `necessario_g`, `pesado_g`, `desvio_g`, `desvio_pct`, `fora_tolerancia` (desvio > 5%; null quando o necessário é 0) |

### Filtros, colunas e ordem (sintaxe PostgREST)

| Quero | Parâmetro |
|---|---|
| intervalo de datas | `?dia=gte.2026-11-01&dia=lt.2026-12-01` |
| igual a | `?status=eq.concluida` |
| vários valores | `?produto_id=in.(1,2,3)` |
| só algumas colunas | `?select=dia,consumido_g` |
| ordenar | `?order=dia.desc` |
| um objeto em vez de array | cabeçalho `Accept: application/vnd.pgrst.object+json` (útil em `/meta`) |

### Paginação

No máximo **10 000 linhas por resposta**. Para ler tudo: `?limit=10000&offset=0`,
depois `offset=10000`, … até vir menos que o limite. Com o cabeçalho
`Prefer: count=exact`, o total vem em `Content-Range` (ex.: `0-9999/23517`):
confira que leu todas as linhas.

### Até quando o dado vale

A cópia é do **backup das 22:00** e fica disponível por volta das **22:10–23:00**.
`GET /meta` diz qual backup está publicado (`backup_em`) e a última pesagem
presente (`dados_ate`). **Alerte se `backup_em` tiver mais de 27 h** ou se
`ultima_falha_etapa` vier preenchido (a carga mais recente falhou e a API segue com
a cópia anterior). Não use `dados_ate` para alertar: não há pesagem à noite, em
fins de semana nem feriados, então ele envelhece mesmo com a cópia em dia.

### Códigos de resposta

| Código | Significado |
|---|---|
| 200 | ok |
| 401 | chave ausente ou inválida |
| 404 | rota inexistente |
| 405 | método diferente de GET/HEAD |
| 429 | mais de 5 requisições/s (rajada de até 20); aguarde e repita |
| 503 | cópia sendo trocada (segundos, por volta das 22:10); repita |

---

## Parte 2 — Operação (VPS)

Pasta: `~/projetos/Projeto-scale/indicadores`. **Todos os comandos daqui, nunca na
raiz do `Projeto-scale`** — lá é o compose do Scale.

| Serviço | Papel |
|---|---|
| `ind_db` | Postgres 15 da cópia; sem porta publicada |
| `ind_loader` | a cada hora procura backup novo `db-[0-9]*.sql.gz`, restaura, valida e troca |
| `ind_api` | PostgREST sobre o schema `api`; sem acesso anônimo |
| `ind_proxy` | valida `X-API-Key`, limita requisições, injeta o JWT; `127.0.0.1:8093` |

### Primeira instalação

```bash
cd ~/projetos/Projeto-scale/indicadores
cp .env.example .env && chmod 600 .env
# preencher POSTGRES_PASSWORD, IND_AUTH_PASSWORD e IND_JWT_SECRET com: openssl rand -hex 32
touch proxy/chaves.map && chmod 600 proxy/chaves.map
docker compose up -d ind_db
bash scripts/gerar_jwt.sh            # colar a saída em IND_JWT no .env
docker compose up -d
docker compose exec ind_loader bash /app/carregar.sh   # 1ª carga sem esperar a hora
```

### Dia a dia

| Tarefa | Comando |
|---|---|
| estado | `docker compose ps` |
| log das cargas | `docker compose logs --tail=50 ind_loader` (linhas `carga arquivo=… status=…`) |
| forçar carga | `docker compose exec ind_loader bash /app/carregar.sh` |
| recarregar o mesmo backup (após mudar `sql/`) | `docker compose exec -e FORCAR=1 ind_loader bash /app/carregar.sh` |
| histórico de cargas | `docker compose exec ind_db psql -U ind_admin -d scale -c "select * from api.carga order by iniciado_em desc limit 20"` |
| acessos | `docker compose logs --tail=50 ind_proxy` (mostra o consumidor, nunca a chave) |
| atualizar código | `git pull` na raiz do repositório, depois `docker compose up -d` **aqui** |

### Chaves de API

```bash
bash scripts/nova_chave.sh sbr-custos      # imprime a chave uma única vez
bash scripts/revogar_chave.sh sbr-custos   # efeito imediato
```

Para trocar uma chave: revogar e criar de novo. Não é preciso reiniciar nada.

### Trocar o segredo do JWT interno

O JWT nunca sai da VPS; trocar só se o `.env` vazar.
Novo `IND_JWT_SECRET` no `.env` → `bash scripts/gerar_jwt.sh` → novo `IND_JWT` no
`.env` → `docker compose up -d ind_api ind_proxy`.

### Publicar o endereço (exige sudo)

1. DNS: registro `A` de `indicadores-scale.laboratoriosobral.com` → IP da VPS.
2. No host:
   ```bash
   sudo cp deploy/nginx-host.conf /etc/nginx/sites-available/indicadores-scale
   sudo ln -s /etc/nginx/sites-available/indicadores-scale /etc/nginx/sites-enabled/
   sudo nginx -t && sudo systemctl reload nginx
   sudo certbot --nginx -d indicadores-scale.laboratoriosobral.com
   ```
3. Conferir: sem chave → 401; com chave → 200.

### Se a carga falhar

A API continua no ar com a cópia anterior; `/meta` mostra `ultima_falha_etapa`
(`gzip`, `restore`, `sql`, `historico`, `checagem`, `regressao`, `troca`…). O texto
completo do erro fica só em `api.carga.erro` e no log — nunca na API, porque pode
conter linhas do dump.
A próxima tentativa é automática em até 1 h. Falha em `gzip -t` ou no restore
significa que **o backup do Scale não serve para recuperação** — tratar como
incidente do backup, não só da API.

### Testes

Rodam na VPS, num projeto Docker isolado (`scale-ind-test`), com dados fictícios:

```bash
bash indicadores/scripts/testar_na_vps.sh            # da máquina de desenvolvimento
bash indicadores/scripts/testar_na_vps.sh t3_carga   # um teste
```
