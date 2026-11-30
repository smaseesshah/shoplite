# Stage 1: Build environment
FROM golang:1.26-alpine AS builder
WORKDIR /app
# Cache dependencies
COPY go.mod go.sum ./
RUN go mod download
# Compile the binary securely without C bindings
COPY main.go ./
RUN CGO_ENABLED=0 GOOS=linux go build -o inventory .

# Stage 2: Minimal production environment
FROM alpine:3.20
# Create a dedicated non-root user
RUN adduser -D appuser
USER appuser
WORKDIR /app

# Pull only the compiled binary from Stage 1
COPY --from=builder /app/inventory .

EXPOSE 8081
HEALTHCHECK --interval=30s --timeout=3s \
  CMD wget -qO- http://localhost:8081/health || exit 1

CMD ["./inventory"]