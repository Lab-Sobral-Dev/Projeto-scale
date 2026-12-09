-- Fixture de teste (dados fictícios). Valores esperados nos testes t3–t5.
INSERT INTO public.auth_user (id, password, last_login, is_superuser, username, first_name, last_name, email, is_staff, is_active, date_joined)
VALUES (1, 'pbkdf2_sha256$NAO_EXPOR', NULL, true, 'admin', '', '', '', true, true, '2026-01-01 00:00:00-03');

INSERT INTO public.registro_balanca (id, nome, identificador, tipo_conexao, porta_serial, localizacao, protocolo, ativo, criado_em, atualizado_em, frequencia_calibracao_dias, calibracao_realizada, casas_decimais) VALUES
 (1, 'Balança A', 'BAL-A', 'tcp', '', 'Sala 1', 'padrao', true, '2026-01-01 00:00:00-03', '2026-01-01 00:00:00-03', 30, true, 2),
 (2, 'Balança B', 'BAL-B', 'tcp', '', 'Sala 2', 'padrao', true, '2026-01-01 00:00:00-03', '2026-01-01 00:00:00-03', 30, true, 5);

INSERT INTO public.registro_produto (id, nome, codigo_interno, ativo) VALUES (1, 'Produto X', 'PX', true);

INSERT INTO public.registro_materiaprima (id, nome, codigo_interno, ativo) VALUES
 (1, 'Açúcar', 'MP1', true),
 (2, 'Vitamina B12', 'MP2', true);

INSERT INTO public.registro_estruturaproduto (id, descricao, ativo, produto_id) VALUES (1, 'Estrutura X', true, 1);

INSERT INTO public.registro_ordemproducao (id, numero, lote, status, observacoes, criada_em, concluida_em, estrutura_id, produto_id) VALUES
 (1, 'OP-1', 'L1', 'concluida', '', '2026-01-05 08:00:00-03', '2026-01-05 12:00:00-03', 1, 1),
 (2, 'OP-2', 'L2', 'em_andamento', '', '2026-01-05 09:00:00-03', NULL, 1, 1);

INSERT INTO public.registro_itemop (id, quantidade_necessaria, quantidade_pesada, unidade, materia_prima_id, op_id) VALUES
 (1, 1000, 1000, 'g', 1, 1),
 (2, 10, 9, 'g', 2, 1),
 (3, 500, 0, 'g', 1, 2),
 (4, 0, 0, 'g', 2, 2);

INSERT INTO public.registro_pesagem (id, pesador, data_hora, bruto, tara, liquido, codigo_interno, balanca_id, item_op_id, op_id, lote_mp) VALUES
 (1, 'ana', '2026-01-05 09:00:00-03', 0.76, 0.16, 600, 'MP1', 1, 1, 1, 'LMP1'),
 (2, 'ana', '2026-01-05 10:00:00-03', 0.56, 0.16, 400, 'MP1', 1, 1, 1, 'LMP1'),
 (3, 'bruno', '2026-01-05 21:30:00-03', 0.169, 0.16, 9, 'MP2', 2, 2, 1, 'LMP2'),
 (4, 'ana', '2026-01-07 10:00:00-03', 0.21, 0.16, 50, 'MP1', 1, 1, 1, 'LMP1');
