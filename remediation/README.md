# Remediation: before/after image scans

[← Back to README](../README.md)

My first Trivy scan found 137 vulnerabilities in the frontend image and 72 in the backend. This folder has the fixes I made and the script I used to scan the old and new images side by side.

## What I changed

| Image | Before | After |
|---|---|---|
| Frontend | `nginx:1.27-alpine` | `nginxinc/nginx-unprivileged:alpine`: current release, runs as non-root |
| Backend | `hashicorp/http-echo:latest` | `http-echo-hardened:1.0`: rebuilt from source ([Dockerfile](http-echo/Dockerfile)) |

**Frontend.** Most of the nginx findings came from old packages in an old release, so I switched to a current one. I picked the unprivileged variant so it also runs as a normal user instead of root. That ties back to the Falco test, where running as root is what let the container read `/etc/shadow`.

**Backend.** 71 of the original 72 findings were inside the Go binary, not the operating system, so swapping the base image wouldn't have fixed them. I wrote a Dockerfile that rebuilds `http-echo` from source with a current Go toolchain, then copies just the binary into a distroless image. That means no shell, no package manager, and a non-root user.

## How I ran the scans

I ran everything on my laptop with Docker Desktop. Trivy runs as a container, so there was nothing extra to install.

```powershell
cd remediation
.\rescan.ps1
```

The script pulls the original images, builds the hardened backend, scans all four, and saves the full output to `results/`.

The first attempt failed because I ran it from the project root instead of the `remediation` folder. PowerShell couldn't find the script.

## Results

| Image | Before | After | Change |
|---|---|---|---:|
| Frontend | 238 (3 critical, 77 high, 109 medium, 49 low) | 119 (1 critical, 32 high, 26 medium, 60 low) | −50% |
| Backend | 94 (2 critical, 34 high, 51 medium, 4 low, 3 unknown) | 4 (all unknown) | −96% |

![Trivy before/after summary](../images/trivy-rescan-summary.png)

For the backend "before", 3 findings were in the Debian OS packages and 91 were in the Go binary. After the rebuild, Trivy reported the Go binary as clean (0). The 4 left are Debian advisories for `ca-certificates` (1) and `tzdata` (3) in the distroless base. All of them already have fixed versions, so a rebuild on a newer base image should clear them.

Raw output for all four scans:

| File | Image |
|---|---|
| [`nginx-before.txt`](results/nginx-before.txt) | `nginx:1.27-alpine` |
| [`nginx-after.txt`](results/nginx-after.txt) | `nginxinc/nginx-unprivileged:alpine` |
| [`http-echo-before.txt`](results/http-echo-before.txt) | `hashicorp/http-echo:latest` |
| [`http-echo-after.txt`](results/http-echo-after.txt) | `http-echo-hardened:1.0` |

## What I noticed

- **Rebuilding beats re-tagging.** For Go apps, the vulnerabilities live in the compiled binary. A newer base image does nothing for them. Recompiling is the fix.
- **The same image got worse over time.** `nginx:1.27-alpine` had 137 findings when I scanned it in September and 238 in December. Nothing about the image changed, only the number of publicly known CVEs. So these numbers are a snapshot. Running the scan on a different day will give slightly different totals.
- **Some findings remain.** The frontend still has 119. I haven't sorted those yet into ones with a fix available and ones still waiting on an upstream patch. That's next.
