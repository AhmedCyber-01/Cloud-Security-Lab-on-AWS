# Rebuilt backend image for the remediation step.
#
# Most of the http-echo findings (71 of 72) were in the Go binary itself,
# because the published image was compiled with an old Go toolchain.
# Rebuilding it with a current Go version, on a minimal base that runs as
# non-root, should remove most of them. The re-scan shows how many are left.

# Stage 1: build http-echo from source with a current Go toolchain
FROM golang:1-alpine AS build
RUN CGO_ENABLED=0 go install -ldflags="-s -w" github.com/hashicorp/http-echo@latest

# Stage 2: minimal runtime image (no shell, no package manager, non-root user)
FROM gcr.io/distroless/static-debian12:nonroot
COPY --from=build /go/bin/http-echo /http-echo
USER nonroot:nonroot
EXPOSE 5678
ENTRYPOINT ["/http-echo"]
CMD ["-listen=:5678", "-text=hello from the backend"]
