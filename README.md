# k8s-template

Template deployment Kubernetes (Kustomize) dan GitLab CI untuk layanan baru. Mendukung tag image berbasis commit SHA, rolling update tanpa downtime, rollback otomatis, serta pemisahan konfigurasi untuk lingkungan `development`, `staging`, dan `production`.

> Mulai pengujian dari lingkungan `development` terlebih dahulu, lalu lanjutkan ke `staging` dan `production` setelah aplikasi serta probe berjalan stabil.

## Struktur Direktori

```text
k8s/
├── base/           # Deployment dan Service dasar (ClusterIP)
├── ha/             # Komponen high-availability (HPA, PDB, anti-affinity, preStop)
├── hardening/      # Komponen keamanan (non-root, read-only root filesystem)
├── development/    # Overlay development (1 replica, lite)
├── staging/        # Overlay staging (base + ha)
└── production/     # Overlay production (base + ha + hardening)
Dockerfile.go       # Contoh Dockerfile Go dengan BuildKit cache
Dockerfile.node     # Contoh Dockerfile Node.js/pnpm dengan BuildKit cache
gitlab-ci.example.yml  # Contoh pipeline deploy GitLab CI
init.sh             # Skrip inisialisasi manifest k8s/ & .gitlab-ci.yml ke repo aplikasi
cek-port.sh         # Skrip bantu cek port bebas di server k3s/Docker
PANDUAN.md          # Penjelasan alur end-to-end, rolling update, BuildKit, dan checklist
```

Untuk gambaran alur kerja lengkap dari `git push` hingga pod berjalan, lihat bagian **Alur end-to-end** di [PANDUAN.md](PANDUAN.md).

## Cara Penggunaan

### 1. (Opsional) Cek port bebas di server

Jika cluster belum menggunakan Ingress controller dan masih memakai Service `LoadBalancer` dengan port tetap, pastikan port yang akan dipakai belum bentrok:

```sh
sh cek-port.sh 8085 8086 8087
```

### 2. Inisialisasi ke repo aplikasi

Jalankan `init.sh` untuk menyalin folder `k8s/` dan `gitlab-ci.example.yml` (sebagai `.gitlab-ci.yml`) sekaligus mengisi placeholder aplikasi, prefix namespace, dan port:

```sh
sh init.sh ../my-app my-app my-project 8080 8085 8086 8087
#          <repo>    <app>  <prefix>   <cport> <dev> <stg> <prod>
```

Perintah tersebut akan membuat:
- `<repo>/k8s/` dengan namespace `<prefix>-dev`, `<prefix>-staging`, dan `<prefix>-prod`
- `<repo>/.gitlab-ci.yml` (tidak menimpa jika file sudah ada)

### 3. Siapkan Dockerfile

Salin `Dockerfile.go` atau `Dockerfile.node` ke `<repo>/Dockerfile`, lalu sesuaikan versi runtime, perintah build, dan `EXPOSE` port bila perlu.

### 4. Sesuaikan konfigurasi aplikasi dan CI

Di repo aplikasi, periksa dan sesuaikan hal berikut:
- **Health probe** di `k8s/base/deployment.yaml` (`/health/livez` dan `/health/readyz`).
- **Tag GitLab Runner** di `.gitlab-ci.yml` (`your-dev-runner` dan `your-prod-runner`).
- **Container Registry** (opsional): isi variabel `IMAGE_REPO` (misalnya `$CI_REGISTRY_IMAGE` atau `your-registry/my-app`) di `.gitlab-ci.yml` bila ingin push/pull lewat registry; jika dikosongkan, pipeline memakai mode impor image lokal (`docker save` + `k3s ctr images import`).
- **Secret konfigurasi** (opsional): atur variabel CI `SECRET_NAME` dan `SECRET_FILE` bila aplikasi membaca file konfigurasi dari Secret Kubernetes.

### 5. Validasi manifest sebelum deploy

Jalankan pemeriksaan lokal/cluster untuk memastikan seluruh placeholder telah terganti dan manifest valid:

```sh
grep -rnE "my-service|my-prefix|__[A-Z_]+__" k8s/ .gitlab-ci.yml   # harus kosong
kubectl kustomize k8s/production
kubectl apply -k k8s/development --dry-run=server
```

### 6. Deploy

Push perubahan ke branch `development` untuk memicu deploy ke lingkungan `development`, lalu ke branch `production` setelah siap.

## Ringkasan Lingkungan

| Fitur | `development` | `staging` | `production` |
|---|---|---|---|
| Komposisi | `base` | `base` + `ha` | `base` + `ha` + `hardening` |
| Replica | 1 | 2 | 2 (HPA 2–6) |
| HPA, PDB, spread, `preStop` | – | ✅ | ✅ |
| Non-root & read-only rootfs | – | – | ✅ |

## Prasyarat Aplikasi & Catatan

- **Penanganan `SIGTERM`**: aplikasi harus berhenti menerima koneksi baru dan menyelesaikan request yang sedang berjalan sebelum grace period berakhir (30 detik di development, 45 detik di staging/production).
- **Hardening di production**: overlay `production` mengaktifkan `runAsNonRoot: true` dan `readOnlyRootFilesystem: true` (hanya `/tmp` yang writable lewat `emptyDir`). Pastikan Dockerfile memakai `USER` numerik non-root dan aplikasi tidak menulis ke direktori lain tanpa volume tambahan.
- **Kapasitas node**: periksa alokasi resource node (`kubectl describe node`) sebelum menambah layanan baru agar pod tidak tertahan dengan status `Pending` (`Insufficient cpu`/`memory`).
- **Manajemen Secret**: Secret bawaan Kubernetes hanya di-encode base64; batasi akses RBAC atau gunakan solusi eksternal seperti Sealed Secrets, External Secrets, atau Vault untuk lingkungan production.
- **Kebutuhan cluster multi-node & observabilitas**: konfigurasi single-node tidak melindungi dari kegagalan node; tambahkan backup database, logging terpusat, metrik, alert, serta Ingress controller sesuai kebutuhan infrastruktur Anda.
