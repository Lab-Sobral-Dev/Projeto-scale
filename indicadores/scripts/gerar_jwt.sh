#!/usr/bin/env bash
# Imprime o JWT interno (HS256, {"role":"ind_leitor"}, sem exp) assinado com IND_JWT_SECRET.
# Calculado no ind_db com pgcrypto. Colar o resultado em IND_JWT no .env e recriar o ind_proxy.
# Revogar = trocar IND_JWT_SECRET, gerar de novo e recriar ind_api e ind_proxy.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/_comum.sh
segredo=$(grep '^IND_JWT_SECRET=' "$ENV_FILE" | cut -d= -f2-)
[[ ${#segredo} -ge 32 ]] || { echo "IND_JWT_SECRET ausente ou com menos de 32 caracteres em $ENV_FILE" >&2; exit 1; }
$COMPOSE_CMD exec -T ind_db sh -c 'psql -X -U "$POSTGRES_USER" -d postgres -Atq -v ON_ERROR_STOP=1 -v s="$1"' _ "$segredo" <<'SQL'
WITH b64 AS (
  SELECT translate(encode(convert_to('{"alg":"HS256","typ":"JWT"}', 'UTF8'), 'base64'), E'+/=\n', '-_') AS h,
         translate(encode(convert_to('{"role":"ind_leitor"}', 'UTF8'), 'base64'), E'+/=\n', '-_') AS p
)
SELECT h || '.' || p || '.' ||
       translate(encode(hmac(h || '.' || p, :'s', 'sha256'), 'base64'), E'+/=\n', '-_')
FROM b64;
SQL
