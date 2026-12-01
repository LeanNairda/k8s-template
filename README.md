# k8s-template

Template deploy Kubernetes (k3s) + GitLab CI untuk layanan baru. Tag image =
commit SHA, rolling update tanpa downtime, rollback otomatis. Development lite,
production diperkuat.

> Terbukti baru di development Inspira. Baca **Status** di bawah sebelum dipakai
> di proyek lain, dan mulai dari development.

## Isi

```
k8s/                   semua manifest Kubernetes
Dockerfile.go          contoh Dockerfile Go
Dockerfile.node        contoh Dockerfile Node
gitlab-ci.example.yml  pipeline deploy siap pakai
init.sh                menyiapkan layanan baru
cek-port.sh            cek port bebas di server
PANDUAN.md             cara kerja (diagram end-to-end), aturan, checklist
```

Untuk gambaran menyeluruh dari push sampai berjalan, lihat bagian **Alur
end-to-end** di `PANDUAN.md` (diagram tampil otomatis di GitLab).

## Layanan baru

1. Cek port di server: `sh cek-port.sh 8085 8086 8087`
2. Siapkan repo aplikasi:
   ```sh
   sh init.sh ../repo-aplikasi ms-contoh contoh 8080 8085 8086 8087
   #          repo             nama-app  prefix port  dev  stg  prod
   ```
   Hasilnya `k8s/` dan `.gitlab-ci.yml` di repo aplikasi.
3. Salin `Dockerfile.go` atau `Dockerfile.node` ke `Dockerfile` di repo aplikasi.
4. Cek path probe di `k8s/base/deployment.yaml` dan tag runner di `.gitlab-ci.yml`.
5. Push ke `development`; setelah sehat, `production`.

## Uji (di server k3s)

```sh
sudo k3s kubectl kustomize k8s/production
sudo k3s kubectl apply -k k8s/development --dry-run=server
grep -rnE "my-service|my-prefix|__[A-Z_]+__" k8s/ .gitlab-ci.yml   # harus kosong
```

## Status

**Terbukti** (Inspira BE dan FE, development): base dan overlay development, tag
commit SHA, mode image lokal, probe, Secret config, rollout dengan rollback
otomatis.

**Belum terbukti:**
- Staging dan production (HPA, PDB, topologySpread, hardening non-root dan
  filesystem read-only). Hardening bisa merusak aplikasi yang menulis ke disk.
- `init.sh` dari nol pada proyek baru, serta render dan dry-run di atas.
- Percepatan build BuildKit: belum ada perbandingan waktu dua deploy berurutan.

**Celah yang masih ada:** tanpa registry (rollback bergantung pada image di
node), Secret hanya base64, tanpa backup, metrik, dan alert bawaan, SIGTERM harus
ditangani aplikasi, satu node (tidak tahan matinya server).

## Sebelum dipakai di proyek lain

1. Cek kapasitas node: `sudo k3s kubectl describe node | grep -A8 'Allocated resources'`.
   Di siupdev requests CPU sudah sekitar 96%; pod baru bisa `Pending` dengan
   `Insufficient cpu`.
2. Cek aplikasi: path probe, SIGTERM, migrasi kompatibel mundur, lokasi config.
3. Jalankan `cek-port.sh` dan `init.sh`, lalu render dan dry-run (bagian Uji).
4. Mulai dari development saja; staging dan production setelah development sehat.
5. `PANDUAN.md` memuat bagian khusus siupdev dan Inspira (runner, tabel port,
   contoh waktu build). Sesuaikan untuk server atau proyek lain.
