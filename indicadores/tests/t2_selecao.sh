# Seleção do backup de produção elegível (spec 6 e 8.2 passo 1).
selecionar() {
  "${DC[@]}" exec -T -e CARREGAR_SO_FUNCOES=1 ind_loader \
    bash -c 'source /app/carregar.sh && selecionar_arquivo /backups 10' || true
}
limpar_backups
assert_eq "" "$(selecionar)" "diretório vazio: nada"
montar_backup dados_a db-20260105-220000.sql.gz 60
montar_backup dados_a db-hml-20260108-220000.sql.gz 60
assert_eq "/backups/db-20260105-220000.sql.gz" "$(selecionar)" "ignora hml mais novo"
montar_backup dados_c db-20260107-220000.sql.gz 3
assert_eq "/backups/db-20260105-220000.sql.gz" "$(selecionar)" "ignora arquivo com menos de 10 min"
montar_backup dados_c db-20260106-220000.sql.gz 30
assert_eq "/backups/db-20260106-220000.sql.gz" "$(selecionar)" "mais novo pelo nome entre os elegíveis"
