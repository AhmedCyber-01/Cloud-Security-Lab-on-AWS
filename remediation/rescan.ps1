# Before/after Trivy scans for the remediation step.
# I ran this from the remediation folder with Docker Desktop running:
#   cd remediation
#   .\rescan.ps1
#
# Results are saved to remediation\results\ as text files.

$ErrorActionPreference = "Stop"
# Save output as UTF-8 so the table borders display properly on GitHub
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$PSDefaultParameterValues["Out-File:Encoding"] = "utf8"
New-Item -ItemType Directory -Force -Path results | Out-Null

# Trivy runs in a container, so nothing needs to be installed.
# The cache volume stops it re-downloading its database on every scan.
function Scan($image, $outFile) {
    Write-Host "`n=== Scanning $image ===" -ForegroundColor Cyan
    docker run --rm `
        -v /var/run/docker.sock:/var/run/docker.sock `
        -v trivy-cache:/root/.cache/ `
        aquasec/trivy:latest image --scanners vuln $image |
        Tee-Object -FilePath "results\$outFile"
}

# 1. Frontend: original image vs. current non-root nginx
docker pull nginx:1.27-alpine
docker pull nginxinc/nginx-unprivileged:alpine
Scan "nginx:1.27-alpine"                   "nginx-before.txt"
Scan "nginxinc/nginx-unprivileged:alpine"  "nginx-after.txt"

# 2. Backend: original image vs. rebuilt image
docker pull hashicorp/http-echo:latest
docker build -t http-echo-hardened:1.0 .\http-echo
Scan "hashicorp/http-echo:latest" "http-echo-before.txt"
Scan "http-echo-hardened:1.0"     "http-echo-after.txt"

# 3. Quick summary of the "Total:" lines
Write-Host "`n=== Summary ===" -ForegroundColor Green
Get-ChildItem results\*.txt | ForEach-Object {
    Write-Host "`n$($_.Name)"
    Select-String -Path $_.FullName -Pattern "^Total:" | ForEach-Object { "  " + $_.Line }
}
