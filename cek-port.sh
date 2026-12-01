#!/bin/sh
# Cek di server k3s: apakah port masih bebas.  sh cek-port.sh 8085 8086
# Port LoadBalancer k3s tidak tampil di `ss`, jadi Service k3s ikut diperiksa.
set -u

if [ "$#" -eq 0 ]; then
  echo "Pemakaian: sh $0 <port> [port...]" >&2
  exit 1
fi

bentrok=0
for port in "$@"; do
  echo "== Port $port"

  if sudo ss -tlnp | grep -E ":$port\b" >/dev/null; then
    echo "   terpakai di host:"; sudo ss -tlnp | grep -E ":$port\b"; bentrok=1
  fi

  if sudo docker ps --format '{{.Names}} {{.Ports}}' | grep -E "[:>]$port[-/>]" >/dev/null; then
    echo "   terpakai container Docker:"
    sudo docker ps --format '{{.Names}} {{.Ports}}' | grep -E "[:>]$port[-/>]"; bentrok=1
  fi

  if sudo k3s kubectl get svc -A | grep -E "[: ]$port[:/ ]" >/dev/null; then
    echo "   terpakai Service k3s:"
    sudo k3s kubectl get svc -A | grep -E "[: ]$port[:/ ]"; bentrok=1
  fi

  if sudo k3s kubectl get pods -A \
       -o jsonpath='{range .items[*]}{.metadata.namespace}/{.metadata.name} {.spec.containers[*].ports[*].hostPort}{"\n"}{end}' \
       | grep -E " ($port| .*\b$port\b)" >/dev/null; then
    echo "   terpakai hostPort pod"; bentrok=1
  fi
done

if [ "$bentrok" -eq 0 ]; then
  echo "Semua port bebas. Catat di PANDUAN.md."
else
  echo "Ada port yang bentrok." >&2
  exit 1
fi
