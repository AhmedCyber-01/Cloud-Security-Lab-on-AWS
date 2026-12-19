# Cloud & Kubernetes Security Lab on AWS

![AWS](https://img.shields.io/badge/AWS-EC2_%7C_CloudTrail-232F3E?logo=amazonwebservices&logoColor=white)
![K3s](https://img.shields.io/badge/K3s-Kubernetes-326CE5?logo=kubernetes&logoColor=white)
![Trivy](https://img.shields.io/badge/Trivy-image_scanning-1904DA)
![Falco](https://img.shields.io/badge/Falco-runtime_detection-00AEC7)
![MITRE ATT&CK](https://img.shields.io/badge/MITRE_ATT%26CK-mapped-C0392B)

I built this small lab on AWS to get hands-on with cloud and Kubernetes security instead of just reading about it.

The setup is deliberately simple: one Ubuntu server on EC2 running K3s, a small Nginx frontend and backend app, and a few security tools around it. Then I tested the controls, tried things that shouldn't be allowed, watched what the tools caught, and wrote it all up.

This is a lab, not a production deployment. Every result below comes from tests I ran myself, with screenshots and command output from the lab.

---

## Architecture

```mermaid
flowchart TB
    ME["Me · laptop<br/>SSH + AWS console"]
    subgraph AWS["AWS account · us-east-1"]
        direction TB
        CT["CloudTrail<br/>records every API call"]
        subgraph EC2["EC2 instance · Ubuntu 24.04"]
            direction TB
            subgraph TOOLS["Host security tools"]
                direction LR
                FA["Falco<br/>runtime alerts"]
                TR["Trivy<br/>image scans"]
            end
            subgraph NS["K3s · namespace security-lab"]
                direction LR
                FE["Frontend<br/>nginx:1.27-alpine"] -->|"NetworkPolicy:<br/>only path allowed"| BE["Backend<br/>http-echo"]
                RB["RBAC<br/>analyst-sa · developer-sa"]
            end
            TOOLS -.->|"watch + scan"| NS
        end
    end
    ME -->|SSH| EC2
    ME -.->|"console actions logged"| CT
```

| Layer | Tool | What it does here |
|---|---|---|
| Cloud | **CloudTrail** | Logs who did what in the AWS account |
| Cluster access | **RBAC** | Two service accounts with only the permissions they need |
| Network | **NetworkPolicy** | Only the frontend can talk to the backend |
| Images | **Trivy** | Finds known vulnerabilities in the container images |
| Runtime | **Falco** | Alerts on suspicious behaviour inside running containers |

---

## Results at a glance

| Area | What I tested | Result |
|---|---|---|
| RBAC | What two service accounts can and can't do | Analyst can read pods but not delete them. Developer can create deployments but not delete them |
| NetworkPolicy | Connecting to the backend from a random BusyBox pod | Worked before the policy, refused after |
| Secrets | Created a test Secret and read its value back | Only base64-encoded, not encrypted |
| Trivy | Scanned both container images | `nginx` had 137 findings, `http-echo` had 72 |
| Falco | Opened a shell and read `/etc/shadow` in a test container | Two alerts within milliseconds |
| CloudTrail | My own security group change and EC2 launch | Both recorded, both showing the `root` user |

---

## Image scanning with Trivy

### What the first scan found

| Image | Total | Critical | High | Medium | Low |
|---|---:|---:|---:|---:|---:|
| `nginx:1.27-alpine` | 137 | 2 | 38 | 57 | 40 |
| `hashicorp/http-echo:latest` | 72 | – | – | – | – |

For `http-echo`, only 1 finding was in the OS packages (`tzdata`). The other 71 were in the **Go binary itself**, meaning the app was compiled with an old Go version. Updating the base image alone wouldn't fix those. The binary has to be rebuilt.

<p align="center">
  <img src="images/trivy-nginx-before.png" width="49%" alt="Trivy: nginx:1.27-alpine, 137 findings">
  <img src="images/trivy-http-echo-before.png" width="49%" alt="Trivy: http-echo, 1 OS + 71 Go binary findings">
</p>

### Remediation

| Image | Problem | Fix |
|---|---|---|
| Frontend | Old nginx release with many known CVEs, runs as root | Switch to `nginxinc/nginx-unprivileged:alpine`: current release, runs as a non-root user |
| Backend | Go binary built with an outdated toolchain | Rebuild from source with current Go, on a distroless non-root base ([Dockerfile](remediation/http-echo/Dockerfile)) |

The non-root part matters beyond the CVE count. In Investigation 1 below, the test container ran as `root`, which is exactly what let it read `/etc/shadow`.

### After remediation

I ran the before and after scans side by side on my laptop with Trivy in Docker, using [`rescan.ps1`](remediation/rescan.ps1). Both "before" numbers are from the same day as the "after" numbers, so the comparison is fair.

| Image | Before | After | Change |
|---|---|---|---:|
| **Frontend**<br/><sub>`nginx:1.27-alpine` → `nginx-unprivileged:alpine`</sub> | **238**<br/><sub>3 critical · 77 high</sub> | **119**<br/><sub>1 critical · 32 high</sub> | **−50%** |
| **Backend**<br/><sub>`http-echo:latest` → rebuilt `http-echo-hardened`</sub> | **94**<br/><sub>2 critical · 34 high</sub> | **4**<br/><sub>0 critical · 0 high</sub> | **−96%** |

**Backend.** Rebuilding the Go binary with a current toolchain did exactly what I hoped. Of the original 94 findings, 91 were in the binary, and none of those came back. The 4 left are Debian advisories for `ca-certificates` and `tzdata` in the base image. All four already have fixed versions, so rebuilding on a newer distroless base should clear them.

![Trivy before/after summary](images/trivy-rescan-summary.png)

**Frontend.** Moving to a current, non-root nginx halved the findings and dropped the critical count from 3 to 1. That's a real improvement, but 119 is still a lot. I haven't gone through the remaining ones yet. That's the next step, mainly to check which have a fixed version available and which are still waiting on an upstream patch.

**Something I didn't expect:** in September, `nginx:1.27-alpine` had **137** findings. When I scanned the exact same image again in December, it had **238**. The image didn't change. What changed is how many vulnerabilities are now publicly known in the packages it ships. Leaving an old image running doesn't keep it "as secure as it was." It quietly gets worse, which is why re-scanning regularly matters.

Full details: [remediation/README.md](remediation/README.md) · Raw Trivy output: [remediation/results/](remediation/results/)

---

## Investigation 1: Shell and password file read inside a container

**Severity:** Medium · **Detected by:** Falco · **When:** 2026-09-28, 11:08 UTC · **Where:** temporary Alpine pod `falco-test` in `security-lab`

I started a temporary pod and ran a shell command that tried to read `/etc/shadow`. Falco raised two alerts:

- **Notice:** a shell was spawned in a container with a terminal attached
- **Warning:** a sensitive file (`/etc/shadow`) was opened by a non-trusted program

Falco also showed the parent process (`containerd-shim`) and the container ID (`8d6bd396b35b`).

![Falco alerts](images/falco-alerts.png)

**One limitation:** Falco showed the container and pod names as `<NA>`, because it wasn't pulling Kubernetes metadata. I matched the alert back to my test using the command, container ID, and timestamp. In a real cluster I'd want that metadata enrichment set up, because "container 8d6bd396b35b" is a lot harder to act on than a pod name.

### What it would mean for real

This was my own test, so there was no attacker. In a real environment, the same alerts could mean someone got shell access to a container, or that someone with permission to create pods is poking around.

### Response

I deleted the test pod afterwards. In a real incident I'd isolate the workload, restrict its network access, remove the pod if appropriate, and find out who created or accessed it.

The preventive fixes are tighter RBAC on who can create or exec into pods, and not running containers as root unless there's a real reason (see the remediation above).

**MITRE ATT&CK:** [T1059.004](https://attack.mitre.org/techniques/T1059/004/) Command and Scripting Interpreter: Unix Shell · [T1003.008](https://attack.mitre.org/techniques/T1003/008/) OS Credential Dumping: /etc/passwd and /etc/shadow

---

## Investigation 2: Verifying RBAC permissions

**Severity:** Low · **Checked with:** `kubectl auth can-i` · **When:** 2026-09-28 · **Where:** `security-lab`

I wanted to confirm the two service accounts really were limited to what I'd intended, so I asked Kubernetes directly what each one could do:

| Account | Action | Allowed? |
|---|---|---|
| `analyst-sa` | Delete pods | No |
| `analyst-sa` | Get pods | Yes |
| `developer-sa` | Delete deployments | No |
| `developer-sa` | Create deployments | Yes |

Exactly what I expected: the analyst can look but not delete, and the developer can deploy but not tear things down.

![kubectl auth can-i results](images/rbac-can-i.png)

**Limitation:** this was a permission check, not an attack. I also haven't turned on Kubernetes audit logging yet, so if one of these accounts *did* try something, there'd be no audit event showing who did it and when. That's next on my list.

**MITRE ATT&CK (what this control limits):** [T1609](https://attack.mitre.org/techniques/T1609/) Container Administration Command · [T1610](https://attack.mitre.org/techniques/T1610/) Deploy Container

---

## Investigation 3: Firewall change and EC2 launch recorded as root

**Severity:** Medium · **Detected by:** AWS CloudTrail · **Region:** `us-east-1`

This was the most useful finding in the lab, because CloudTrail caught *me*. Going through the event history, I found two of my own setup actions:

| Event | Time (IST) | User | Source IP | Result |
|---|---|---|---|---|
| `AuthorizeSecurityGroupIngress` | 2026-09-28, 15:04:22 | root | My home IP | Success |
| `RunInstances` | 2026-09-28, 15:06:39 | root | My home IP | Success |

Both were done by the **root user** with temporary console credentials. I knew not to use root for everyday work, and here it was in the logs anyway. That was a useful reminder that knowing the rule and following it aren't the same thing.

<p align="center">
  <img src="images/cloudtrail-authorize-sg.png" width="49%" alt="CloudTrail AuthorizeSecurityGroupIngress by root">
  <img src="images/cloudtrail-run-instances.png" width="49%" alt="CloudTrail RunInstances by root">
</p>

### What I'd change in a real account

- Stop using root for day-to-day tasks
- Turn on MFA for root
- Use an IAM identity with only the permissions needed
- Alert on any root activity

**MITRE ATT&CK:** [T1078.004](https://attack.mitre.org/techniques/T1078/004/) Valid Accounts: Cloud Accounts · [T1562.007](https://attack.mitre.org/techniques/T1562/007/) Impair Defenses: Disable or Modify Cloud Firewall · [T1578.002](https://attack.mitre.org/techniques/T1578/002/) Modify Cloud Compute Infrastructure: Create Cloud Instance

---

## Problems I ran into

Not everything went smoothly. Some of these had nothing to do with security, but fixing them was part of getting the lab working.

### K3s node went NotReady

The instance had 1 GB of RAM and K3s ran out of memory. Adding a swap file brought the node back to `Ready`.

![K3s node NotReady](images/not-ready.png)

### Trivy ran out of disk space

The default 8 GB disk filled up while pulling and scanning images. I grew the volume to 20 GB and the scans finished.

![No space left on device](images/no-space.png)

### SSH refused my private key

Windows had extra users (`Authenticated Users`) on the `.pem` file's permissions, so SSH refused to use it. I locked it down with `icacls` and connected normally.

![SSH private key permission error](images/private-key-error.png)

---

## What I learned

- **Installing a security tool isn't the same as using it.** Falco only became useful once I triggered something and saw the alert myself.
- **Small instances hit limits fast.** Memory and disk both ran out before I got deep into the security testing.
- **CloudTrail makes it very clear who did what.** Here it caught my own root-account habit.
- **Kubernetes Secrets aren't encrypted just because they're called Secrets.** Base64 is encoding, not encryption.
- **Test both sides.** Controls made a lot more sense once I checked what should be allowed *and* what should be blocked.
- **Vulnerability counts go up on their own.** The same nginx image went from 137 to 238 findings in three months without me touching it.

---

## What I'd add next

- **Kubernetes audit logging**, so actions by service accounts are actually recorded
- **Encryption at rest for Secrets**, or an external secrets manager
- **Go through the 119 remaining nginx findings** and sort fixable from not-yet-fixed
- **Redeploy the cluster with the hardened images** (so far I've scanned them, not deployed them)
- **Pod security settings** on every deployment: `runAsNonRoot`, read-only root filesystem, dropped capabilities
- **Falco with Kubernetes metadata**, so alerts show pod and namespace names instead of `<NA>`
- **An IAM user with MFA** instead of root, plus a CloudTrail alert on root activity

---

## Repo layout

```text
├── README.md          This write-up
├── images/            Screenshots from the lab
└── remediation/       Fixed images + script to re-run the Trivy scans
    ├── http-echo/Dockerfile
    ├── rescan.ps1
    ├── results/       Raw before/after Trivy output
    └── README.md
```
