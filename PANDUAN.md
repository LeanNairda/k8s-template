# Panduan

## Alur end-to-end

### 1. Dari push sampai berjalan

Diagram Mermaid ini tampil otomatis di GitLab.

```mermaid
flowchart TD
    A["Developer push ke branch development"] --> B["GitLab membuat pipeline"]
    B --> C["Runner inspira-shell di server siupdev"]
    C --> D["Build image dengan BuildKit<br/>tag = commit SHA, cache Go dan pnpm"]
    D --> E{"IMAGE_REPO terisi?"}
    E -- "tidak (mode lokal)" --> F["docker save lalu impor ke k3s"]
    E -- "ya (mode registry)" --> G["docker push ke registry"]
    F --> H["kubectl apply -k k8s/development"]
    G --> H
    H --> I["Rolling update: pod baru naik, pod lama diganti"]
    I --> J{"Rollout sehat<br/>dalam batas waktu?"}
    J -- "ya" --> K["Selesai, simpan 3 image terakhir"]
    J -- "tidak" --> L["rollout undo otomatis, job merah"]
```

Siapa melakukan apa:

| Pelaku | Tugas |
|---|---|
| Developer | Push kode. Memastikan SIGTERM, probe, dan migrasi aman |
| GitLab | Menjalankan pipeline sesuai branch |
| Runner (siupdev) | Build, kirim image, `kubectl apply -k`, menunggu rollout, rollback |
| Kubernetes (k3s) | Menjalankan pod, rolling update, dan menjaganya hidup |

### 2. Saat berjalan

```mermaid
flowchart LR
    U["Pengguna"] --> P["Proxy domain (infra)"]
    P --> S
    subgraph K["Cluster k3s (node siupdev)"]
        S["Service LoadBalancer"] --> D1["Pod 1"]
        S --> D2["Pod 2 (staging dan production)"]
        DEP["Deployment: jaga jumlah pod"] --> D1
        DEP --> D2
        HPA["HPA: tambah atau kurangi pod"] -.-> DEP
        PDB["PDB: minimal 1 pod tersedia"] -.-> DEP
        SEC["Secret: config"] -.-> D1
        SEC -.-> D2
    end
    D1 --> DB["Postgres, Redis, RabbitMQ<br/>(Docker, di luar k3s)"]
    D2 --> DB
```

Yang menjaga tetap hidup:

| Kejadian | Yang memperbaiki |
|---|---|
| Pod mati atau terhapus | Deployment membuat pod baru |
| Proses macet (hang) | `livenessProbe` me-restart kontainer |
| Pod belum siap atau bermasalah | `readinessProbe` mengeluarkannya dari Service |
| Beban naik (staging, production) | HPA menambah pod |
| Node di-drain atau di-upgrade | PDB menjaga minimal 1 pod tetap melayani |
| Versi baru gagal naik | CI menjalankan `rollout undo` |

## Lingkungan

| | development | staging | production |
|---|---|---|---|
| Isi | `base` | `base` + `ha` | `base` + `ha` + `hardening` |
| Replica | 1 | 2 | 2 (HPA 2–6) |
| HPA, PDB, spread, preStop | – | ✅ | ✅ |
| Non-root, filesystem read-only | – | – | ✅ |

Folder `k8s/`: `base` (Deployment, Service), `ha` (ketahanan), `hardening`
(keamanan), dan satu folder per lingkungan yang menyusunnya.

## Self-healing

- Pod mati dibuat ulang Deployment.
- `startupProbe` memberi waktu start; `livenessProbe` me-restart proses yang macet
  (`/health/livez`, jangan libatkan database); `readinessProbe` mengeluarkan pod
  yang belum siap dari Service (`/health/readyz`).
- `requests`/`limits` mencegah satu pod menjatuhkan node.
- Rollout gagal di-rollback otomatis oleh CI.
- Staging/production: 2 replica, HPA, PDB, node mati dievakuasi dalam 60 dtk.
- Batas: satu node melindungi dari crash proses, bukan dari matinya node.

Uji di dev atau staging:

```sh
kubectl delete pod -l app=<app> -n <ns>            # dibuat ulang
kubectl exec <pod> -n <ns> -- sh -c 'kill 1'       # RESTARTS bertambah
```

## Rolling update tanpa downtime

Pod baru naik dulu, pod lama diganti setelah pengganti siap (`maxUnavailable: 0`,
`maxSurge: 1`). Tag image unik per commit yang memicunya.

Syarat di aplikasi:

1. **Tangani SIGTERM**: berhenti menerima koneksi, selesaikan request berjalan,
   keluar sebelum grace period (30/45 dtk) habis.
2. **`/health/readyz` jujur**: `200` hanya bila siap.
3. **Migrasi kompatibel mundur**: versi lama dan baru berjalan bersamaan, dan
   rollback tidak mengembalikan database. Ubah skema dalam dua rilis:

   | Perubahan | Aman |
   |---|---|
   | Ganti nama kolom | Tambah kolom baru, isi keduanya; hapus yang lama di rilis berikutnya |
   | Hapus kolom | Kode berhenti memakainya dulu; `DROP` di rilis berikutnya |
   | Kolom `NOT NULL` baru | Pakai `DEFAULT`, atau nullable dulu |
   | Ubah tipe | Kolom baru, salin data, ganti pemakaian, hapus yang lama |

Rollback manual:

```sh
kubectl rollout history deployment/<app> -n <ns>
kubectl rollout undo deployment/<app> -n <ns> [--to-revision=N]
```

Image versi lama harus masih ada di node. Jangan jalankan `k3s crictl rmi --prune`.

## Build cepat (BuildKit)

CI memakai BuildKit (`DOCKER_BUILDKIT=1`). Builder lama menyimpan satu layer per
instruksi dan tidak punya cache kompilasi, sehingga build kecil pun memakan
menit. Pada Inspira (node 2 CPU yang dibagi banyak proyek), build lama: backend
5:27 (89% kompilasi Go), frontend 5:01 (±68% overhead builder dan penyalinan
`node_modules`).

Yang dipakai di Dockerfile contoh:

| Teknik | Fungsi |
|---|---|
| `RUN --mount=type=cache` (Go: `/root/.cache/go-build`, pnpm: store) | Cache kompilasi dan paket disimpan di server, bukan di image. Bila dibersihkan, build tetap benar, hanya lambat sekali |
| `--mount=type=secret` untuk token | Token tidak masuk layer atau riwayat image. Jangan memakai `ARG` untuk token |
| Image akhir hanya dependensi produksi | Menghemat penyalinan, `docker save`, dan impor |

Hal yang perlu dijaga:

- **Deploy pertama setelah perubahan tetap lambat** karena mengisi cache; manfaat
  terlihat mulai deploy kedua.
- **Cache bertambah terus.** Bersihkan berkala di server runner:
  `docker builder prune --keep-storage 5GB`.
- **Dockerfile dengan `--mount` tidak jalan di builder lama.** Semua job yang
  memakainya harus ber-`DOCKER_BUILDKIT=1`. Jangan menimpa variabel itu ke `0`.
- Setelah `pnpm prune --prod`, uji bahwa aplikasi masih termuat tanpa dependensi
  dev (di build, bukan di cluster). Pakai `--ignore-scripts`: tanpa itu `prune`
  menjalankan skrip `prepare` (husky) yang sudah dibuang dan build gagal.
- Token privat (`GITLAB_TOKEN`) dikirim lewat berkas sementara di luar folder
  proyek (`/tmp/gitlab-token-$CI_JOB_ID`), dihapus di `after_script`. Contohnya
  ada di header `gitlab-ci.example.yml`.

## Port server siupdev (per 2026-11-18)

Cek dulu dengan `sh cek-port.sh <port>`, lalu perbarui tabel. Satu port untuk satu
layanan; layanan baru mulai dari 8085.

| Port | Pemakai |
|---:|---|
| 3000 | ms-morgan-fe (k3s) |
| 8080 / 8081 / 8082 | morgan-dev / morgan-staging / upereats-dev (k3s) |
| 8083 / 8084 | ms-inspira-be / ms-inspira-fe (k3s) |
| 5438, 6383, 5676, 15676 | Postgres, Redis, RabbitMQ inspira (Docker) |
| 8025, 8027, 8028 | docker-proxy (proyek lain) |
| 8004, 8005 | apache2 |

## Checklist production

- [ ] Tag commit SHA dan rollback otomatis (sudah dari template)
- [ ] Probe dengan path benar; `requests`/`limits` sesuai beban nyata
- [ ] Aplikasi menangani SIGTERM; migrasi kompatibel mundur
- [ ] Image non-root dengan UID numerik (Dockerfile contoh)
- [ ] Build memakai BuildKit; token build lewat `--secret`, cache dibersihkan berkala
- [ ] Rahasia tidak ada di Git, image, atau manifest; variabel CI masked
- [ ] Secret Kubernetes hanya base64: batasi akses; pertimbangkan Sealed Secrets,
      External Secrets, atau Vault
- [ ] Backup database terjadwal dan uji pemulihan
- [ ] Log terstruktur, metrik, dan alert (error rate, latensi)
- [ ] Timeout, retry, dan circuit breaker pada panggilan keluar
- [ ] Domain, TLS, dan redirect SSO siap

## Nanti: Ingress

Bila cluster sudah punya Ingress controller (NGINX), biarkan Service `ClusterIP`
(hapus patch LoadBalancer di overlay) dan tambahkan:

```yaml
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: my-service
  annotations:
    nginx.ingress.kubernetes.io/limit-rps: "10"
    nginx.ingress.kubernetes.io/ssl-redirect: "true"
spec:
  ingressClassName: nginx
  tls:
    - hosts: [my-service.example.ac.id]
      secretName: my-service-tls
  rules:
    - host: my-service.example.ac.id
      http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: my-service
                port:
                  name: http
```
