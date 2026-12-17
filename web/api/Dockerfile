FROM golang:1.26.3-bookworm AS build
WORKDIR /api
COPY go.mod go.sum ./
RUN go mod download
COPY . .
RUN CGO_ENABLED=1 go build -trimpath -ldflags="-s -w" -o /server ./cmd/server
FROM debian:bookworm-slim
COPY --from=build /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/
COPY --from=build /server /server
WORKDIR /data
RUN chown 65532:65532 /data
USER 65532:65532
EXPOSE 8080
ENTRYPOINT ["/server"]
