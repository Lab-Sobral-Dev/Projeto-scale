#!/usr/bin/env bash
# Processo do ind_loader: tenta a carga a cada $INTERVALO_SEGUNDOS. Falha não encerra o loop.
trap 'exit 0' TERM INT
while true; do
  bash /app/carregar.sh || true
  sleep "${INTERVALO_SEGUNDOS:-3600}" & wait $!
done
