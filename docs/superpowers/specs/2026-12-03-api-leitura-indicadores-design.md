# API de leitura para indicadores externos — Design

Data: 2026-12-03
Status: substituída por `2026-12-08-api-leitura-copia-backup-design.md` (restrição: o Scale não pode ser alterado)

---

## 1. Intenção e motivo

Outro projeto precisa dos dados do Scale para montar indicadores. Hoje a única
porta de entrada é o JWT de usuário comum, e qualquer credencial entregue a um
sistema externo carrega junto poder de escrita.

A referência trazida pelo solicitante é o *Guia Geral de Uso de API REST* da ponte
para o SAP HANA: uma camada HTTP somente leitura, que devolve JSON e dispensa o
consumidor de driver de banco, pool de conexão e credencial de Postgres.

Queremos o mesmo papel — ponte de leitura — mas autenticada com o **JWT que o
projeto já usa** (decisão do solicitante), não com `x-api-key`.

## 2. Objetivos

- Permitir que um sistema externo leia dados do Scale via HTTP + JSON.
- Entregar números **agregados e já calculados**, em tipo numérico.
- Usar o JWT existente (`/api/usuarios/auth/login/`), sem novo mecanismo de credencial.
- Garantir que a credencial de integração **não consiga escrever nada**.
- Manter rastreabilidade: as leituras da integração aparecem na auditoria.

## 3. Não-objetivos

- Escrita de qualquer natureza a partir do consumidor.
- Executor de SQL arbitrário (ver Abordagem C, descartada).
- Substituir `/api/reports/`, que continua servindo humanos com CSV/PDF.
- Construir dashboard dentro do Scale — os indicadores são do outro projeto.

## 4. Anti-objetivos

Coisas que fariam isso falhar mesmo funcionando:

- Uma credencial de integração que, por descuido de permissão, consiga gravar
  em produção.
- Indicador calculado no consumidor a partir de string formatada
  (`"1.234,5"`), como acontece hoje em `/api/reports/`.
- O consumidor ler sem querer o banco de homologação e publicar número errado.

## 5. Restrições do que já existe

Levantado em `backend/`:

| Item | Situação hoje | Onde |
|---|---|---|
| Autenticação | JWT SimpleJWT, access 60min, refresh 7d com rotação + blacklist | `conf/settings.py:157` |
| Papéis | apenas `operador`, `supervisor`, `admin` | `usuarios/models.py:35` |
| Leitura em `/api/registro/` | liberada a **qualquer** autenticado (SAFE_METHODS) | `usuarios/permissions.py` |
| `/api/reports/` | exige `admin` ou `supervisor` | `reports/permissions.py` |
| Auditoria | exige `admin` | `registro/views.py:873` |
| Banco prod/hml | escolhido pelo claim `env` do JWT | `registro/middleware_env.py` |
| Throttle | `user: 2000/dia` | `conf/settings.py:150` |
| Paginação | 50 por página, `?page_size=` até 1000 | `conf/pagination.py` |
| `x-api-key` | não existe nada | — |

**Buraco de escrita identificado:** `IsOperatorCreateOrSupervisorEdit`
(`usuarios/permissions.py`) libera `POST` para **qualquer perfil existente**, sem
checar o papel. Um papel novo herdaria esse POST em `/api/registro/pesagens/`.
Precisa ser fechado antes de qualquer conta de integração existir.

## 6. Abordagens consideradas

### A. Papel `integracao` + namespace `/api/indicadores/` — **escolhida**

Conta de serviço com papel novo que não passa em nenhuma permissão de escrita, e
um conjunto de endpoints agregados próprios para consumo externo.

- **A favor:** credencial sem poder de escrita; contrato estável, independente do
  schema; agregação feita no Postgres, não trafegando milhares de linhas;
  auditável por usuário.
- **Contra:** exige código novo (papel, migration, permission, views) e cada
  indicador novo é um ajuste no backend.

### B. Conta `supervisor` dedicada, só com os endpoints atuais

- **A favor:** zero código, funciona hoje.
- **Contra:** a credencial pode criar, editar e concluir OP, cadastrar produto,
  alterar balança. Fere o anti-objetivo principal. Além disso, os dados viriam
  formatados como texto em `/api/reports/`, ou linha a linha e paginados de 1000
  em 1000 em `/api/registro/`, com a agregação recaindo no consumidor.

### C. Executor de SQL via query param, no molde do guia do HANA

- **A favor:** flexibilidade total; o consumidor cria indicador novo sem mexer no
  Scale.
- **Contra:** o guia funciona porque o HANA é um ERP de terceiros, com N views
  imprevisíveis, e o próprio documento admite que o SQL no query param abre
  espaço para injeção. Aqui o banco é nosso e o schema é conhecido, então o
  risco não compra flexibilidade que não possamos entregar de outro jeito. Além
  disso contraria `skills/security/api-hardening.md` ("SQL: ORM, sem
  concatenação com input") e acoplaria o consumidor ao schema interno, que
  seguiria mudando por migration.

**Escolhida: A.** B é descartada pelo poder de escrita; C pelo risco de injeção
e pelo acoplamento ao schema.

## 7. O desenho

### 7.1 Papel `integracao`

Adicionar em `PerfilUsuario`:

```python
PAPEL_INTEGRACAO = "integracao"
```

Pontos de atenção na implementação:

- Entra em `PAPEL_CHOICES` + migration de alteração do campo.
- `sync_roles_with_papel()` tem o conjunto de papéis-base **hardcoded**
  (`usuarios/models.py`, `base_names_to_remove`); precisa incluir o papel novo,
  senão o role-base fica incoerente ao trocar de papel.
- Seed de um `Role` homônimo `integracao`, sem nenhuma `Screen` — a conta não
  enxerga tela alguma no frontend.

### 7.2 Fechar o buraco de escrita

Em `IsOperatorCreateOrSupervisorEdit`, trocar o ramo do `POST`:

```python
# hoje: return True   (qualquer perfil)
# passa a ser:
return perfil.papel in {perfil.PAPEL_OPERADOR,
                        perfil.PAPEL_SUPERVISOR,
                        perfil.PAPEL_ADMIN}
```

Com isso, `integracao` fica sem **nenhuma** rota de escrita: todas as demais já
checam `papel in {supervisor, admin}` ou `IsAdmin`.

Teste obrigatório: uma conta `integracao` recebe 403 em POST/PUT/PATCH/DELETE de
cada ViewSet de `registro/`.

### 7.3 Permissão de leitura da integração

Nova classe em `usuarios/permissions.py`:

```python
class IsIntegracaoReadOnly(BasePermission):
    """Somente GET/HEAD/OPTIONS, para integracao, supervisor ou admin."""
```

Aplicada apenas no namespace novo. As views existentes não mudam de permissão —
só a correção do item 7.2.

Decisão: `integracao` **não** recebe acesso a `/api/reports/` nem à auditoria.
Relatório é superfície de humano; auditoria é dado sensível de admin.

### 7.4 Endpoints

Namespace novo `/api/indicadores/`, app `indicadores` (ou dentro de `reports/`,
a critério do implementador — ver seção 9).

| Rota | Entrega |
|---|---|
| `GET /api/indicadores/meta/` | lista os indicadores disponíveis, filtros aceitos e o `env` do token |
| `GET /api/indicadores/pesagens/` | contagem, massa líquida total e média, agrupadas por `dia`, `balanca`, `produto` ou `pesador` |
| `GET /api/indicadores/ops/` | contagem por status, tempo médio `criada_em → concluida_em`, % concluídas |
| `GET /api/indicadores/aderencia/` | por `ItemOP`: pesado vs. necessário, e quantos ficaram fora da tolerância de 5% |
| `GET /api/indicadores/consumo-mp/` | soma de consumo por matéria-prima no período |

Filtros comuns: `de`, `ate` (ISO-8601, obrigatórios nos que varrem período),
mais `produto`, `materia_prima`, `balanca`, `status` conforme o caso.

Tudo via `annotate`/`aggregate` do ORM — a agregação roda no Postgres.

### 7.5 Formato da resposta

Envelope único, inspirado no padrão contagem + busca do guia do HANA:

```json
{
  "indicador": "pesagens",
  "env": "prod",
  "gerado_em": "2026-12-03T10:15:00-03:00",
  "filtros": { "de": "2026-11-01", "ate": "2026-11-30", "group_by": "balanca" },
  "total": 3,
  "dados": [
    { "balanca": "Balança 01", "pesagens": 420, "liquido_g": 1835420.5 }
  ]
}
```

Regras:

- Números saem como **número**, nunca string formatada. Massa sempre em gramas,
  coerente com a regra do projeto (`ItemOP`: "todas as quantidades aqui em g").
- `total` é a contagem de linhas em `dados`, para o consumidor conferir leitura
  completa — o mesmo papel do `SELECT COUNT(*)` do guia.
- Erro no padrão de `skills/backend/rest-api-design.md`:
  `{"error": {"code": "...", "message": "..."}}`, com 400 para filtro inválido,
  401 sem token, 403 sem papel, 429 no throttle.
- Datas em ISO-8601 com fuso (`America/Fortaleza`).

### 7.6 Autenticação, na prática

Sem código novo de auth. O consumidor:

1. `POST /api/usuarios/auth/login/?env=prod` com usuário e senha da conta de
   integração → recebe `access` e `refresh`.
2. Guarda o `access` em memória e usa `Authorization: Bearer <access>`.
3. Ao receber 401, faz login de novo.

Decisão minha, e o motivo: o fluxo de `refresh` tem `ROTATE_REFRESH_TOKENS=True`
com blacklist, o que obriga o cliente a **persistir o refresh novo a cada
renovação** — frágil para um job automatizado, que quebraria em 7 dias no
primeiro deslize. Refazer o login é mais simples e igualmente barato nessa
frequência. Revogar o acesso é desativar o usuário no admin.

O `?env=prod` no login é obrigatório e precisa estar destacado na documentação:
sem ele o claim `env` do token pode apontar para homologação e os indicadores
sairiam do banco errado (anti-objetivo da seção 4).

### 7.7 Throttle

`user: 2000/dia` é pouco para um consumidor que atualiza painel. Criar escopo
próprio com `ScopedRateThrottle` nas views de indicadores, valor vindo de env
(`THROTTLE_INTEGRACAO`, sugestão inicial `20000/day`), e devolver `Retry-After`
no 429.

### 7.8 CORS

Se o consumidor for backend, nada muda. Se for frontend no browser, a origem
precisa entrar em `CORS_ALLOWED_ORIGINS` — o regex atual já cobre
`*.laboratoriosobral.com.br`.

### 7.9 Auditoria

`AuditRequestMiddleware` já registra requisições quando `AUDIT_ENABLED`. Como a
integração tem usuário próprio, o acesso fica rastreável sem trabalho extra.
Vale confirmar que o volume da integração não vai inflar a tabela de auditoria a
ponto de atrapalhar — se inflar, excluir o namespace do log de request.

## 8. Entrega em fases

1. Papel `integracao` + correção do buraco de escrita + testes de 403.
2. Namespace `/api/indicadores/` com `meta/` e `pesagens/`.
3. Demais indicadores (`ops/`, `aderencia/`, `consumo-mp/`).
4. Throttle próprio e documentação de consumo (equivalente ao guia do HANA).

A fase 1 tem valor sozinha: fecha uma brecha de permissão que existe hoje,
independente da integração.

## 9. O que fica a critério de quem implementar

- App Django novo (`indicadores/`) ou módulo dentro de `reports/`.
- Nomes exatos dos campos no JSON, desde que numéricos e em gramas.
- Como o `meta/` é montado (estático ou derivado das views registradas).
- Estratégia de cache, se o tempo de resposta pedir.

## 10. Em aberto para o solicitante

Os indicadores da seção 7.4 são a minha leitura do que o Scale tem de mais
óbvio para medir — produtividade de pesagem, andamento de OP, aderência à
fórmula e consumo de matéria-prima. Se a lista real do outro projeto for outra,
é ela que manda, e a seção 7.4 muda antes do plano de implementação.
