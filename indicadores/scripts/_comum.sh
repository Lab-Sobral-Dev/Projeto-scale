# Usado pelos scripts de operação. Rodar a partir de indicadores/ (o próprio script faz cd).
# COMPOSE_CMD, ENV_FILE e MAPA podem ser trocados (os testes usam o projeto scale-ind-test).
COMPOSE_CMD=${COMPOSE_CMD:-docker compose}
ENV_FILE=${ENV_FILE:-.env}
MAPA=${MAPA:-proxy/chaves.map}
recarregar_proxy() { $COMPOSE_CMD exec -T ind_proxy nginx -s reload >/dev/null; }
