# SCALE — proposta de mudança para módulo de Registro de Pesagem

**Data:** 11/11/2026
**Situação:** proposta de mudança. Nenhuma alteração foi aplicada ao sistema até esta data.
**Documento técnico de apoio:** `docs/2026-11-10-impactos-pesagem-em-gramas.md`

---

## 1. Objetivo

Hoje o operador digita o peso em quilogramas e o sistema converte para gramas antes de
gravar. A proposta é que o operador passe a digitar **em gramas**, que é a unidade em que
o sistema já exibe tudo — eliminando a conversão e a troca de unidade entre o que se lê na
tela e o que se digita.

---

## 2. Motivo da mudança

O sistema **já trabalha em gramas em praticamente tudo**: a estrutura do produto, a
quantidade necessária da ordem de produção, o saldo, a tolerância, os relatórios, a
etiqueta e o histórico são calculados e exibidos em gramas. O quilograma sobrevive apenas
no campo que o operador digita e em dois campos de armazenamento (bruto e tara).

Isso cria uma troca de unidade no ponto mais sensível do processo: o operador **lê em
gramas** na tela e **digita em quilogramas** no campo logo abaixo.

Foi exatamente essa troca que originou o incidente de setembro de 2026 com a Vitamina
B12 — o operador copiou para o campo de peso o valor que lia em gramas no campo
"Necessário". Unificar as duas unidades **elimina essa classe inteira de erro**, e esse é
o principal ganho operacional da mudança.

---

## 3. O que muda na prática para quem opera

### 3.1 Telas afetadas

| Tela | Mudança visível |
|---|---|
| Nova Pesagem | Campos "Tara" e "Peso Líquido" passam a ser em **g**; o bruto calculado e a confirmação acompanham |
| Editar Pesagem | Mesmos campos e mesmas validações, agora em g |
| Detalhe da Pesagem | Sem mudança visível (já exibe em g) |
| Histórico | Sem mudança visível (já exibe em g) |
| Etiqueta (pré-visualização) | Passa a exibir os mesmos valores da etiqueta impressa |
| Cadastro de Balanças | Os textos de unidade passam a indicar g onde hoje indicam kg |
| Logs de Auditoria | Os rótulos "Bruto (kg)" e "Tara (kg)" deixam de valer para os registros novos — ver item 5.1 |

### 3.2 Exemplo de digitação, antes e depois

| Insumo | Tela mostra (Necessário) | Hoje o operador digita | Passará a digitar |
|---|---|---|---|
| Glicerina | 73.000 g | 73 | 73000 |
| Excipiente | 250 g | 0,250 | 250 |
| Vitamina B12 | 0,01548 g | 0,00001548 | 0,01548 |

O que o operador lê na tela e o que ele digita passam a ser o mesmo número.

---

## 4. O que NÃO muda

- **Peso líquido gravado no banco:** já está em gramas desde sempre e não será tocado.
- **Estrutura do produto, quantidade necessária, saldo e conclusão da OP:** já em gramas.
- **Tolerância de ±5%:** a regra e os limites permanecem idênticos.
- **Relatórios, exportações (CSV e PDF) e etiqueta impressa:** já apresentam os valores em
  gramas, no formato pt-BR; a apresentação final não muda.
- **Capacidade máxima e divisão da balança** (dados de cadastro, cópia da ficha técnica do
  fabricante): recomenda-se mantê-los em kg, como consta na documentação dos equipamentos.
- **Pesagens já registradas:** continuam representando os mesmos pesos reais; apenas a
  unidade de armazenamento de bruto e tara é convertida.

---

## 5. Pontos que dependem de parecer da Validação

### 5.1 Trilha de auditoria: registros antigos permanecem em kg

A trilha de auditoria é evidência imutável e **não será reescrita**. Como consequência, a
tela de Logs passará a exibir, sob o mesmo rótulo, valores antigos em kg e novos em g.

Três caminhos possíveis, e **a escolha é da Validação, não da engenharia**:

| Opção | Descrição |
|---|---|
| A | Rotular os registros pela data, usando a data e hora exatas do corte |
| B | Registrar um evento de auditoria de "mudança de unidade" no momento do deploy |
| C | Documentar o corte apenas no dossiê e manter os rótulos como estão |

O que a engenharia garante em qualquer cenário: **a data e a hora exatas do corte serão
registradas**, nos dois ambientes, e a trilha anterior permanece íntegra.

### 5.2 Restauração de backups anteriores ao corte

Restaurar um backup gerado **antes** do corte traz bruto e tara de volta em kg, sem aviso.
A função de restauração está disponível dentro da aplicação, no console de backups.

Controle proposto: marcar os backups anteriores ao corte e bloquear — ou exigir
confirmação formal — a restauração direta deles. Pede-se parecer sobre a forma do
controle: bloqueio total ou confirmação registrada.

---

## 6. Observação sobre o projeto de integração das balanças

O projeto de leitura automática das balanças (em desenho) prevê que o equipamento envie o
peso em quilogramas. Se a mudança para gramas for feita **antes**, o custo é revisar um
documento de desenho. Se for feita **depois**, o custo é retrabalho em software já
construído — justamente no caminho da balança Ohaus ARD110, que reporta em gramas e é a
única com precisão compatível com micro-ingredientes.

Recomenda-se, portanto, concluir esta mudança antes de iniciar a integração.
