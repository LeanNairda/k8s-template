#!/bin/sh
# Membuat k8s/ dan .gitlab-ci.yml untuk layanan baru.
#
#   sh init.sh <repo-aplikasi> <nama-app> <prefix> <port-container> <port-dev> <port-staging> <port-prod>
#
# Contoh: sh init.sh ../inspira-be ms-inspira-be inspira 8080 8083 8085 8086
# Namespace menjadi <prefix>-dev, <prefix>-staging, <prefix>-prod.
# Cek port bebas dulu: sh cek-port.sh 8085 8086
set -eu

if [ "$#" -ne 7 ]; then
  sed -n '2,7p' "$0" >&2
  exit 1
fi

TARGET=$1; APP=$2; PREFIX=$3; CPORT=$4; DEV=$5; STG=$6; PRD=$7
ROOT=$(cd "$(dirname "$0")" && pwd)

[ -d "$TARGET" ] || { echo "Folder $TARGET tidak ada" >&2; exit 1; }
[ ! -e "$TARGET/k8s" ] || { echo "$TARGET/k8s sudah ada" >&2; exit 1; }

for p in "$CPORT" "$DEV" "$STG" "$PRD"; do
  case $p in ''|*[!0-9]*) echo "Port harus angka: $p" >&2; exit 1 ;; esac
done

cp -R "$ROOT/k8s" "$TARGET/k8s"
FILES=$(find "$TARGET/k8s" -type f -name '*.yaml')

# .gitlab-ci.yml yang sudah ada tidak ditimpa.
if [ -e "$TARGET/.gitlab-ci.yml" ]; then
  echo "Lewati .gitlab-ci.yml (sudah ada); salin isi gitlab-ci.example.yml secara manual."
else
  cp "$ROOT/gitlab-ci.example.yml" "$TARGET/.gitlab-ci.yml"
  FILES="$FILES
$TARGET/.gitlab-ci.yml"
fi

echo "$FILES" | while read -r f; do
  sed -e "s/my-service/$APP/g" \
      -e "s/my-prefix/$PREFIX/g" \
      -e "s/__CONTAINER_PORT__/$CPORT/g" \
      -e "s/__DEV_PORT__/$DEV/g" \
      -e "s/__STAGING_PORT__/$STG/g" \
      -e "s/__PROD_PORT__/$PRD/g" \
      "$f" > "$f.tmp"
  mv "$f.tmp" "$f"
done

echo "Selesai. Berikutnya:"
echo "  1. Salin Dockerfile.go atau Dockerfile.node ke $TARGET/Dockerfile dan sesuaikan"
echo "  2. Cek path probe di $TARGET/k8s/base/deployment.yaml"
echo "  3. Cek tag runner di $TARGET/.gitlab-ci.yml"
