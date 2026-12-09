# API de leitura sobre cópia restaurada do backup — Design

Data: 2026-12-08
Status: aprovado em 2026-12-09
Substitui: `2026-12-03-api-leitura-indicadores-design.md` (abordagem A)

---

## 1. Intenção e motivo

Outro projeto precisa dos dados do Scale para montar indicadores. A proposta de
03/12 resolvia isso **dentro** do Scale (papel `integracao`, namespace
`/api/indicadores/`, correção de permissão). Restrição nova do solicitante:
**o estado atual do projeto não pode ser alterado.**

Nova abordagem: restaurar diariamente o backup de produção, que já é gerado,
em um banco **separado**, e expor a API de leitura a partir desse banco.
O Scale não recebe nenhuma linha de código nem de configuração.

## 2. Decisões já tomadas

| Pergunta | Resposta |
|---|---|
| Defasagem de até 1 dia é aceitável para o consumidor? | Sim |
| Onde roda a cópia? | Mesma VPS do Scale |
| O Scale pode ser alterado? | Não |
| Quem consome? | SBR-custos, servidor interno da empresa (fora da VPS) |
| Autenticação | Chave de API no cabeçalho `X-API-Key`, validada pelo `ind_proxy` |
| Endereço | `indicadores-scale.laboratoriosobral.com.br` |
| Horário do backup de produção | 22:00 (Fortaleza), diário — alterado em 2026-12-09 só por configuração (`BackupConfig`), sem código |

## 3. Objetivos

- Sistema externo lê dados do Scale via HTTP + JSON.
- Zero alteração no código, no `docker-compose.yml` e no banco do Scale.
- Credencial da integração sem nenhum caminho até o banco de produção.
- Somente leitura garantida **pelo banco**, não só pela aplicação.
- Consumidor sempre sabe até quando o dado vale.

## 4. Não-objetivos

- Dado em tempo real (defasagem de até 1 dia aceita).
- Escrita de qualquer natureza.
- Executor de SQL arbitrário.
- Corrigir a brecha de `POST` em `IsOperatorCreateOrSupervisorEdit` —
  continua registrada para quando o Scale puder ser alterado (ver seção 11).

## 5. Anti-objetivos

- Restaurar o backup de **homologação** por engano e publicar número errado.
- Expor hash de senha, tokens ou auditoria do Scale pela API.
- API fora do ar ou vazia porque o restore do dia falhou no meio.
- Restore competindo com a produção em horário de pesagem.

## 6. O que já existe e será reaproveitado (sem alteração)

Levantado em `backend/` e `docker-compose.yml`:

| Item | Situação | Onde |
|---|---|---|
| Backup automático | task Celery `registro.auto_backup`, faz `default` e `hml` | `registro/tasks.py` |
| Agenda do backup | configurável em `BackupConfig` (horário do dia ou intervalo em horas), via django-celery-beat | `registro/backup_config.py` |
| Formato | `pg_dump --no-owner --no-privileges`, SQL puro + gzip | `registro/services/backup_db.py` |
| Nome do arquivo prod | `db-AAAAMMDD-HHMMSS.sql.gz` | idem, `prefix = "db"` |
| Nome do arquivo hml | `db-hml-AAAAMMDD-HHMMSS.sql.gz` | idem, `prefix = f"db-{alias}"` |
| Local | volume Docker `backups_volume` → `/var/backups/scale` | `docker-compose.yml` |
| Versão do Postgres | `postgres:15` | `docker-compose.yml` |
| Retenção | `_clean_old_backups()` apaga além de `retention_days` | `registro/tasks.py` |

**Armadilha de nome:** o glob `db-*.sql.gz` casa também com `db-hml-*`. O
carregador precisa usar `db-[0-9]*.sql.gz` para pegar só produção.

**Arquivo em escrita:** o backup grava o `.sql` e depois compacta para
`.sql.gz`. Um `.sql.gz` pode existir ainda incompleto. O carregador valida com
`gzip -t` e ignora arquivos modificados há menos de 10 minutos.

## 7. Abordagens consideradas para a camada HTTP

### A. PostgREST sobre views SQL — **escolhida**

PostgREST lê o schema `api` da cópia e publica cada view como endpoint GET.

- **A favor:** nenhum código de aplicação; indicadores ficam em SQL versionado;
  o PostgREST só faz o que o papel do banco permite; JWT nativo; contagem
  exata via `Prefer: count=exact`; `numeric` sai como número no JSON.
- **Contra:** formato da resposta é o do PostgREST (array JSON), não o
  envelope proposto em 03/12; filtro é na sintaxe dele (`?dia=gte.2026-11-01`).

### B. Serviço próprio (FastAPI ou Django mínimo)

- **A favor:** controle total do formato e dos filtros.
- **Contra:** mais um código para manter, testar e versionar, para entregar o
  que o PostgREST entrega pronto.

### C. Consumidor acessa a cópia direto via Postgres

- **A favor:** zero camada intermediária.
- **Contra:** exige driver e credencial de banco no consumidor e abre a porta
  do Postgres para fora da VPS — exatamente o que o guia do HANA evita.

**Escolhida: A.**

## 8. O desenho

### 8.1 Isolamento

Projeto Docker Compose **separado** do Scale (ex.:
`~/projetos/scale-indicadores`), com seus próprios containers:

| Serviço | Papel |
|---|---|
| `ind_db` | `postgres:15`, banco da cópia; volume próprio; sem porta publicada |
| `ind_loader` | roda o script de carga (cron); monta o volume de backups **somente leitura** |
| `ind_api` | PostgREST, ligado apenas a `ind_db`; sem acesso anônimo |
| `ind_proxy` | nginx que valida a chave de API e repassa ao `ind_api` com JWT interno |

- O volume de backups do Scale entra como volume `external` e `:ro`. O nome
  real precisa ser conferido na VPS com `docker volume ls` (o Compose prefixa
  com o nome do projeto, ex.: `projeto-scale_backups_volume`).
- Rede Docker própria. Nenhum container do projeto novo enxerga `scale_db`.
- Limites de CPU e memória em `ind_db` e `ind_loader` (`deploy.resources`),
  para o restore não disputar recurso com a produção.

### 8.2 Carga diária (`ind_loader`)

Script idempotente, rodando de hora em hora; só age quando aparece backup novo.

1. Seleciona o `db-[0-9]*.sql.gz` mais recente com mais de 10 minutos.
2. Se o nome for igual ao último carregado (gravado em `api.carga`), encerra.
3. `gzip -t` no arquivo. Falhou → registra erro e encerra.
4. `DROP DATABASE IF EXISTS scale_new; CREATE DATABASE scale_new`.
5. `gunzip -c arquivo | psql -v ON_ERROR_STOP=1 -d scale_new`.
6. Aplica `sql/api.sql` (schema `api`, views, permissões — seção 8.3).
7. Grava em `api.carga`: arquivo, `carregado_em` e `dados_ate`
   (maior data de pesagem presente na cópia).
8. Checagem mínima: views retornam sem erro e `dados_ate` não regrediu.
   Falhou → descarta `scale_new` e encerra; a API segue com a cópia anterior.
9. Troca: encerra conexões, `scale` → `scale_old`, `scale_new` → `scale`,
   `DROP DATABASE scale_old`. O PostgREST reconecta sozinho.

Efeito colateral bom: o backup de produção passa a ser **restaurado de
verdade todo dia**. Falha no passo 3, 5 ou 8 é um alerta de que o backup não
serve para recuperação.

### 8.3 Somente leitura e dados sensíveis

O dump traz o banco inteiro, inclusive `auth_user` (hash de senha), tabelas de
token e `registro_auditlog`. A proteção é por schema:

- Tabelas restauradas ficam em `public`. **Nenhum** papel da API tem
  `USAGE` em `public`.
- Schema `api` contém apenas views agregadas (com `security_barrier`) e a
  tabela `api.carga`.
- Papel `ind_autenticador` (login do PostgREST, sem privilégio próprio) e papel
  `ind_leitor` com `USAGE` em `api` e `SELECT` nas views. Nada além disso.
- O dono das views é um papel separado, que lê `public` — o `ind_leitor` só
  enxerga o resultado agregado.
- PostgREST com `db-schemas = api`: `public` não existe para a API.
- Banco da cópia em `default_transaction_read_only = on` para `ind_leitor`.

### 8.4 Indicadores (views em `api`)

Mesma lista da proposta de 03/12, agora como views:

| View / rota | Entrega |
|---|---|
| `GET /meta` | arquivo carregado, `carregado_em`, `dados_ate` (de `api.carga`) |
| `GET /pesagens_dia` | contagem, massa líquida total e média por dia, balança, produto e pesador |
| `GET /ops_status` | contagem por status, tempo médio `criada_em → concluida_em` |
| `GET /aderencia_item` | por `ItemOP`: pesado vs. necessário e fora da tolerância de 5% |
| `GET /consumo_mp_dia` | soma de consumo por matéria-prima e dia |

Regras herdadas da proposta anterior:

- Massa sempre em **gramas**, tipo numérico.
- Datas em `America/Fortaleza`.
- Views agregam no menor grão útil (dia); o consumidor filtra e soma.

Os nomes exatos de tabela e coluna saem do schema do dump na hora de escrever
`sql/api.sql` — não do código, que pode estar à frente da produção.

### 8.5 Autenticação

O consumidor envia **chave de API** no cabeçalho `X-API-Key`. O PostgREST só
entende JWT, então a chave é trocada por JWT no `ind_proxy`:

```
SBR-custos ─HTTPS + X-API-Key─▶ nginx do host (TLS) ─▶ ind_proxy ─JWT─▶ ind_api ─▶ ind_db
```

- `ind_proxy` confere a chave numa lista (`chave → nome do consumidor`), fora
  do Git. Ausente ou inválida: 401. Válida: repassa com
  `Authorization: Bearer <JWT interno>`, descartando qualquer `Authorization`
  que o cliente tenha mandado.
- O JWT interno (`role: ind_leitor`) nunca sai da VPS. Assinado com
  `jwt-secret` exclusivo da cópia — o `SECRET_KEY` do Scale não é usado.
- **Falha fechada:** o PostgREST roda sem papel anônimo. Requisição que chegue
  sem passar pelo `ind_proxy` recebe 401.
- Criar ou revogar chave: editar a lista e recarregar o `ind_proxy` (sem sudo).
- O nome do consumidor vai para o log de acesso; a chave, não.

Descartado: validar a chave dentro do banco (`db-pre-request`). Exigiria papel
anônimo com leitura — um erro na função abriria os dados — e a lista de chaves
teria de ser regravada a cada carga, porque o banco é recriado todo dia.

### 8.6 Exposição

`ind_proxy` publica só em `127.0.0.1:8093`. O nginx do host atende
`indicadores-scale.laboratoriosobral.com.br` com HTTPS (certbot) e encaminha
para essa porta. A configuração do host exige `sudo` e fica com quem tem a
senha; o arquivo vai pronto no repositório.

- Limite de requisições por consumidor no `ind_proxy` (`limit_req`).
- Só `GET` e `HEAD`; demais métodos: 405.
- Restrição ao IP público de saída da empresa: prevista, aplicada quando o IP
  for informado.

### 8.7 Observabilidade

- Log de cada carga (arquivo, duração, sucesso/falha) em `api.carga` e stdout.
- `GET /meta` permite ao consumidor alertar quando `dados_ate` passar de
  ~36 h de idade.

## 9. Entrega em fases

1. Compose separado com `ind_db` e `ind_loader`; carga manual do último backup;
   medir tempo de restore e tamanho do banco.
2. Cron, troca atômica (`scale_new` → `scale`) e checagens do passo 8.
3. Schema `api`, papéis e `/meta` + `/pesagens_dia`.
4. PostgREST, JWT próprio, proxy no host.
5. Demais views e documentação de consumo para o outro projeto.

## 10. Levantamento na VPS (2026-12-09)

| Item | Valor |
|---|---|
| Volume de backups | `projeto-scale_backups_volume` (arquivos `644`, legíveis em `:ro`) |
| Agenda | Era intervalo de 24 h caindo às 15:24, no meio do expediente. `BackupConfig` não tinha linha. Criada em 2026-12-09: diário às **22:00**, retenção 30 dias |
| Pesagens por hora (60 dias) | 08h–17h; última às 17:52. Backup às 22:00 pega o dia completo |
| Retenção atual | 31 dumps prod + 31 hml |
| Tamanho | dump prod ~1,4 MB gz; banco `scale` 58 MB |
| Host | 2 vCPU, 7,8 GB RAM (~4,3 GB livres), sem swap; 55 GB livres em disco; VPS compartilhada com ~10 projetos |
| Proxy | nginx do host + certbot. `apiscale.laboratoriosobral.com.br` **já existe e aponta para o Scale** — a API de leitura precisa de outro nome |
| Acesso | SSH por chave; `sudo` exige senha (nginx/certbot ficam com quem tem a senha) |

Consequências: com dump de ~1,4 MB o restore leva segundos, então a
preocupação com disputa de recurso é pequena; a cópia fica disponível por volta
das 23:00 com o dia anterior completo.

Em aberto: IP público de saída da empresa, para restringir o acesso (8.6).

## 11. Fora do escopo, registrado

A brecha de `POST` em `IsOperatorCreateOrSupervisorEdit`
(`usuarios/permissions.py`) segue existindo no Scale. Ela não afeta esta
abordagem — nenhuma conta nova é criada lá —, mas deve ser corrigida quando o
projeto puder ser alterado.
