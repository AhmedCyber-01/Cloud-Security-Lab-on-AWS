# Remediation: before/after image scans

[← Back to README](../README.md)

The first Trivy scan showed 137 findings in the frontend image and 72 in the backend. This folder has the fixes and a script that scans the old and new images side by side.

| Image | Before | After |
|---|---|---|
| Frontend | `nginx:1.27-alpine` | `nginxinc/nginx-unprivileged:alpine` (current release, non-root) |
| Backend | `hashicorp/http-echo:latest` | `http-echo-hardened:1.0`, rebuilt from source ([Dockerfile](http-echo/Dockerfile)) |

## Why these fixes

- **Frontend:** most of the nginx findings came from old packages in an old release. Moving to a current release fixes the ones that have been patched upstream. The unprivileged variant also runs as a normal user instead of root.
- **Backend:** 71 of the 72 findings were in the Go binary, not the OS, so a newer base image wouldn't help. The Dockerfile rebuilds `http-echo` with a current Go toolchain and runs it on a distroless image (no shell, no package manager) as a non-root user.

## Running it

You need Docker Desktop running. Nothing else to install, since Trivy runs in a container.

```powershell
cd remediation
.\rescan.ps1
```

It pulls the images, builds the hardened backend, scans all four, and saves the output to `remediation/results/`. At the end it prints the `Total:` line for each one.

## Notes

- Results will vary a little depending on when you scan. New CVEs get published all the time and Trivy's database updates daily.
- Anything still left after the re-scan is usually a CVE with no fix released yet. That's normal, and it gets documented rather than ignored.
