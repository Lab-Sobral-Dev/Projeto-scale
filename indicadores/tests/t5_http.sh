# API HTTP: chave de API no ind_proxy, JWT interno, PostgREST sem anônimo (spec 8.5, 8.6).
limpar_backups; sql postgres "drop database if exists scale with (force)" 2>/dev/null
montar_backup dados_a db-20260105-220000.sql.gz
carregar >/dev/null
export COMPOSE_CMD="${DC[*]}" ENV_FILE=tests/.env.test MAPA=tests/fixtures/chaves.map
CHAVE='X-API-Key: chave-teste'
esperar_api() { for _ in $(seq 30); do [[ "$(http /meta -H "$CHAVE")" == 200 ]] && return 0; sleep 1; done; }
esperar_api

assert_eq "$(grep '^IND_JWT=' tests/.env.test | cut -d= -f2-)" "$(bash scripts/gerar_jwt.sh)" "gerar_jwt.sh reproduz o JWT do .env.test"
assert_eq "401" "$(http /pesagens_dia)" "sem chave"
assert_eq "401" "$(http /pesagens_dia -H 'X-API-Key: errada')" "chave errada"
assert_eq "401" "$(http /pesagens_dia -H 'Authorization: Bearer forjado')" "JWT do cliente sem chave"
assert_eq "200" "$(http /pesagens_dia -H "$CHAVE")" "chave certa"
assert_eq "200" "$(http /meta -H "$CHAVE" -H 'Authorization: Bearer forjado')" "JWT do cliente descartado"
assert_eq "405" "$(http /pesagens_dia -X POST -H "$CHAVE")" "POST"
assert_eq "404" "$(http /auth_user -H "$CHAVE")" "public invisível"
assert_eq "401" "$("${DC[@]}" exec -T ind_teste curl -s -o /dev/null -w '%{http_code}' http://ind_api:3000/meta)" "PostgREST direto sem JWT"

# chave nova e revogação, sem reiniciar nada
nova=$(bash scripts/nova_chave.sh outro-sistema | tail -n 1)
assert_eq "200" "$(http /meta -H "X-API-Key: $nova")" "chave criada funciona"
bash scripts/revogar_chave.sh outro-sistema >/dev/null
assert_eq "401" "$(http /meta -H "X-API-Key: $nova")" "chave revogada recusada"
assert_eq "200" "$(http /meta -H "$CHAVE")" "outras chaves seguem valendo"

# Review Focus 5: troca de banco sem reiniciar a API
montar_backup dados_c db-20260108-220000.sql.gz; carregar >/dev/null
assert_eq '"db-20260108-220000.sql.gz"' \
  "$("${DC[@]}" exec -T ind_teste curl -s -H "$CHAVE" -H 'Accept: application/vnd.pgrst.object+json' http://ind_proxy/meta | sed -E 's/.*"arquivo":("[^"]+").*/\1/')" \
  "API segue após a troca"

# limite: 40 requisições numa única chamada de curl, para passar de 5 r/s
codigos=$("${DC[@]}" exec -T ind_teste curl -s -w '%{http_code}\n' -H "$CHAVE" $(printf -- '-o /dev/null http://ind_proxy/meta %.0s' $(seq 40)) | sort -u | tr '\n' ' ')
[[ "$codigos" == *429* ]] || { echo "  FALHOU: limite não aplicado: $codigos"; exit 1; }
echo "  ok: limite de requisições ($codigos)"
assert_eq '{"erro":"limite de requisições excedido"}' \
  "$("${DC[@]}" exec -T ind_teste sh -c 'for i in $(seq 30); do curl -s -H "X-API-Key: chave-teste" http://ind_proxy/meta; echo; done' | grep -m1 '^{"erro"')" \
  "429 em JSON"
