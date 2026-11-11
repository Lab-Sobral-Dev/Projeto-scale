# Pesagem diretamente em gramas — relatório para o setor de Validação

**Data:** 11/11/2026
**Sistema:** SCALE — módulo de Registro de Pesagem
**Situação:** proposta de mudança. Nenhuma alteração foi aplicada ao sistema até esta data.
**Documento técnico de apoio:** `docs/2026-11-10-impactos-pesagem-em-gramas.md`

---

## 1. Em uma frase

Hoje o operador digita o peso em quilogramas e o sistema converte para gramas antes de
gravar. A proposta é que o operador passe a digitar **em gramas**, que é a unidade em que
o sistema já exibe tudo — eliminando a conversão e a troca de unidade entre o que se lê na
tela e o que se digita.

---

## 2. Por que mudar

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
| Etiqueta (pré-visualização) | Passa a exibir os valores corretos — ver item 5.1 |
| Cadastro de Balanças | Os textos de unidade passam a indicar g onde hoje indicam kg |
| Logs de Auditoria | Os rótulos "Bruto (kg)" e "Tara (kg)" deixam de valer para os registros novos — ver item 6.2 |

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

## 5. Correções que a mudança traz junto

### 5.1 Divergência entre a etiqueta na tela e a etiqueta impressa (desvio atual)

Hoje a pré-visualização da etiqueta na tela exibe bruto e tara **mil vezes menores** que o
real — uma tara de 0,080 kg aparece como "0 g". O PDF gerado para impressão está correto.
Ou seja, **a etiqueta impressa e a pré-visualização divergem hoje**, antes de qualquer
mudança.

A migração para gramas corrige essa divergência automaticamente. Recomenda-se registrar no
dossiê que o desvio **existe desde antes do corte** e tem origem independente deste
projeto.

### 5.2 Manual de operação com unidades incorretas (desvio atual)

O `MANUAL_OPERACAO_E_ESPECIFICACOES.md` afirma que tara, líquido e bruto são armazenados
em gramas. Isso é verdade apenas para o líquido. É uma não-conformidade documental já
existente, que será sanada na mesma entrega.

### 5.3 Importação de estruturas

A rotina de importação de estruturas aceita planilhas com unidade em kg e grava o número
sem converter. Não é atingida pela mudança, mas é a mesma classe de problema e será
fechada no mesmo escopo.

---

## 6. Pontos que dependem de parecer da Validação

### 6.1 A mudança sozinha **não** resolve o caso da Vitamina B12

Dos cinco bloqueios levantados no incidente de 16/09/2026, a entrada em gramas resolve
três. Restam dois, que são de **precisão**, não de unidade:

- o campo que acumula o peso já pesado na OP guarda apenas 3 casas decimais, truncando
  qualquer valor abaixo de 1 mg;
- o limite de casas decimais configurável por balança equivale hoje a 1 mg, e 0,01548 g
  exige 5 casas.

Ambos serão corrigidos na mesma entrega, mas é importante que a Validação saiba que
**"passar para gramas" e "conseguir pesar 15,48 mg" são duas mudanças distintas**,
executadas juntas.

### 6.2 Trilha de auditoria: registros antigos permanecem em kg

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

### 6.3 Restauração de backups anteriores ao corte

Restaurar um backup gerado **antes** do corte traz bruto e tara de volta em kg, sem aviso.
A função de restauração está disponível dentro da aplicação, no console de backups.

Controle proposto: marcar os backups anteriores ao corte e bloquear — ou exigir
confirmação formal — a restauração direta deles. Pede-se parecer sobre a forma do
controle: bloqueio total ou confirmação registrada.

### 6.4 Existe balança analítica separada?

Esta pergunta está em aberto desde setembro e é **bloqueante**: não se sabe se a pesagem
de 15,48 mg de B12 ocorre na mesma balança que pesa 73 kg de glicerina.

Se for a mesma, **nenhuma mudança de software entrega o resultado** — uma balança de
100 kg com divisão de 20 g não mede 15 mg. A resposta precisa vir **antes** da
implementação, porque define o que pode ser prometido à Validação.

### 6.5 Treinamento e comunicação à produção

O operador tem memória muscular de digitar "0,250". A partir do corte, o mesmo item exige
"250". Medidas previstas:

- indicar a unidade "g" **dentro do próprio campo**, não apenas no rótulo;
- comunicar a produção com antecedência à data do corte;
- registrar o treinamento conforme o procedimento vigente.

---

## 7. Riscos e controles

| # | Risco | Grau | Controle previsto |
|---|---|---|---|
| 1 | Registros antigos (kg) e novos (g) convivendo no mesmo campo, indistinguíveis | Crítico | Conversão única e verificada de todo o histórico, relatório de conferência linha a linha e data/hora do corte no dossiê |
| 2 | Conversão aplicada ao ambiente errado (produção duas vezes, homologação nenhuma) | Crítico | Defeito já identificado no procedimento usado anteriormente; a rotina nova endereça explicitamente o ambiente de destino, e o relatório de conferência detecta o caso |
| 3 | Restauração de backup anterior ao corte | Alto | Item 6.3 |
| 4 | Rótulos da trilha de auditoria ambíguos | Alto (regulatório) | Item 6.2 |
| 5 | Erro de digitação do operador muda de natureza (números maiores) | Médio | Trava de +5% já existente, unidade dentro do campo e treinamento |
| 6 | Tela e servidor em versões diferentes durante o deploy | Alto | Tela e servidor **vão obrigatoriamente juntos na mesma versão**; o processo de deploy em uso já garante isso |
| 7 | Sete valores de vitaminas truncados na homologação desde antes da correção de outubro | Médio | Corrigir **antes** de validar o caso B12 ponta a ponta, para que o teste não meça dado errado |

**Verificação automática disponível:** após a conversão, o peso bruto deve ser exatamente
igual a tara + líquido em todas as linhas. Essa identidade só fecha se as três colunas
estiverem na mesma unidade — é uma verificação exata, aplicável a 100% dos registros, e
não por amostragem.

---

## 8. Evidências de verificação pós-corte

Lista a ser executada e registrada no dossiê, nos dois ambientes:

- [ ] Em 100% das pesagens, bruto = tara + líquido (verificação do item 7)
- [ ] Nenhuma pesagem com bruto menor que o líquido
- [ ] Soma do peso líquido por OP idêntica antes e depois (coluna não foi tocada)
- [ ] Peso já pesado das OPs em aberto idêntico antes e depois
- [ ] Etiqueta impressa e pré-visualização na tela exibindo os mesmos três valores
- [ ] Relatório de pesagens (tela, CSV e PDF) conferindo com a tela de detalhe
- [ ] Pesagem de 15,48 mg registrada, gravada e exibida sem arredondamento em todas as telas
- [ ] Trilha de auditoria anterior ao corte íntegra
- [ ] Data e hora exatas do corte registradas no dossiê, nos dois ambientes
- [ ] Backups anteriores ao corte marcados ou bloqueados para restauração direta

---

## 9. Sequência proposta

| Etapa | Conteúdo | Pré-requisito |
|---|---|---|
| 0 | Resposta ao item 6.4 (balança analítica) e parecer da Validação sobre 6.2 e 6.3 | **Bloqueante** |
| 1 | Teste automatizado reproduzindo a pesagem de 15,48 mg (falha hoje, deve passar ao fim) | — |
| 2 | Ampliação da precisão dos campos (item 6.1) | Etapa 0 |
| 3 | Conversão do histórico de bruto e tara, com relatório de conferência | Etapa 2 |
| 4 | Ajuste do servidor e das telas (entrega única) | Etapa 3 |
| 5 | Controle de restauração de backups | — |
| 6 | Atualização do manual e demais documentos | — |
| 7 | Homologação: deploy, conferência completa do item 8 e período de observação | Etapas 1 a 6 |
| 8 | Produção: janela sem OP em andamento, deploy e conferência do item 8 | Aprovação da homologação |

Ordens de produção em aberto no momento do corte **não são afetadas** — os saldos estão em
gramas desde sempre.

---

## 10. Observação sobre o projeto de integração das balanças

O projeto de leitura automática das balanças (em desenho) prevê que o equipamento envie o
peso em quilogramas. Se a mudança para gramas for feita **antes**, o custo é revisar um
documento de desenho. Se for feita **depois**, o custo é retrabalho em software já
construído — justamente no caminho da balança Ohaus ARD110, que reporta em gramas e é a
única com precisão compatível com micro-ingredientes.

Recomenda-se, portanto, concluir esta mudança antes de iniciar a integração.
