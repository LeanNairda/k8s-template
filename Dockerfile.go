# Contoh Dockerfile Go untuk BuildKit (bawaan template CI). Cache modul dan hasil
# kompilasi disimpan di cache BuildKit milik server, bukan di image, sehingga build
# ulang hanya mengompilasi paket yang berubah. Sesuaikan versi Go dan port.
ARG GO_VERSION=1.24

FROM golang:${GO_VERSION}-alpine AS build
WORKDIR /src

# Repo ber-vendor/: hapus tiga baris di bawah dan tambahkan -mod=vendor pada build.
COPY go.mod go.sum ./
RUN --mount=type=cache,target=/go/pkg/mod go mod download

COPY . .
RUN --mount=type=cache,target=/go/pkg/mod \
    --mount=type=cache,target=/root/.cache/go-build \
    CGO_ENABLED=0 GOOS=linux go build -trimpath -ldflags "-s -w" -o /out/app .

FROM alpine:3.20
RUN apk --no-cache add ca-certificates tzdata
WORKDIR /app
COPY --from=build /out/app ./app
# UID numerik, dibutuhkan runAsNonRoot di k8s/hardening.
USER 10001:10001
EXPOSE 8080
ENTRYPOINT ["./app"]
