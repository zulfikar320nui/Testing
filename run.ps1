$ErrorActionPreference = "Continue"

# 1. Install & Connect Tailscale
Write-Host "Menginstall Tailscale..."
Invoke-WebRequest -Uri "https://pkgs.tailscale.com/stable/tailscale-setup-latest-amd64.msi" -OutFile "tailscale.msi"
Start-Process msiexec.exe -ArgumentList "/i tailscale.msi /qn /norestart" -Wait
Start-Sleep -Seconds 5

$tsExe = "C:\Program Files\Tailscale\tailscale.exe"
& $tsExe up --authkey="$env:TS_AUTHKEY" --hostname="gh-rdp-$(Get-Random -Maximum 9999)" --unattended
Start-Sleep -Seconds 8
$tsIP = (& $tsExe ip -4).Trim()

# 2. Setup RDP, Firewall & Profil Asli administrator1
Set-ItemProperty -Path 'HKLM:\System\CurrentControlSet\Control\Terminal Server' -Name "fDenyTSConnections" -Value 0
Enable-NetFirewallRule -DisplayGroup "Remote Desktop"
New-NetFirewallRule -DisplayName "Allow Estafet HTTP 8888" -Direction Inbound -Protocol TCP -LocalPort 8888 -Action Allow -ErrorAction SilentlyContinue | Out-Null

net user administrator1 "$env:RDP_PASSWORD" /add /Y
net localgroup Administrators administrator1 /add
net localgroup "Remote Desktop Users" administrator1 /add

$pass = ConvertTo-SecureString "$env:RDP_PASSWORD" -AsPlainText -Force
$cred = New-Object System.Management.Automation.PSCredential ("administrator1", $pass)
Start-Process -FilePath "cmd.exe" -ArgumentList "/c exit" -Credential $cred -LoadUserProfile -Wait

$desktopPath = "C:\Users\administrator1\Desktop"
icacls "C:\Users\administrator1" /grant "administrator1:(OI)(CI)F" /T /Q | Out-Null

# 3. Lapor IP Baru ke Desktop VM Lama & Sedot Backup 2 Tahap
$backupUrl = $env:BACKUP_URL
if (-not [string]::IsNullOrWhiteSpace($backupUrl)) {
    # --- Kirim IP RDP Baru ke Desktop VM Lama (ip_baru.txt) ---
    for ($r = 1; $r -le 10; $r++) {
        curl.exe -sSf --connect-timeout 10 "http://$backupUrl/set_ip?ip=$tsIP" | Out-Null
        if ($LASTEXITCODE -eq 0) {
            Write-Host "IP baru ($tsIP) berhasil dikirim ke Desktop VM lama (ip_baru.txt)."
            break
        }
        Start-Sleep -Seconds 5
    }

    # --- TAHAP 1: Sedot node_modules.tar ---
    $nmDownloaded = $false
    for ($i = 1; $i -le 15; $i++) {
        Write-Host "[Tahap 1] Percobaan ke-$i menyedot node_modules.tar dari http://$backupUrl/node_modules.tar ..."
        curl.exe -sSf --connect-timeout 15 --max-time 600 "http://$backupUrl/node_modules.tar" -o "C:\nm_in.tar"
        if ($LASTEXITCODE -eq 0 -and (Test-Path "C:\nm_in.tar")) {
            $nmDownloaded = $true
            break
        }
        Start-Sleep -Seconds 10
    }

    if ($nmDownloaded) {
        New-Item -ItemType Directory -Force -Path "C:\restore_nm" | Out-Null
        tar -xf "C:\nm_in.tar" -C "C:\restore_nm"
        Remove-Item "C:\nm_in.tar" -Force
        if (Test-Path "C:\restore_nm\desktop") {
            robocopy "C:\restore_nm\desktop" $desktopPath /E /NFL /NDL /NJH /NJS | Out-Null
        }
        Remove-Item "C:\restore_nm" -Recurse -Force
        Write-Host "[Tahap 1] node_modules.tar selesai di-restore! Menunggu VM lama masuk menit ke-5 jam 50 menit untuk scripts.tar..."
    }

    # --- TAHAP 2: Tunggu & Sedot scripts.tar (polling tiap 15 detik hingga 35 menit) ---
    $scDownloaded = $false
    for ($j = 1; $j -le 140; $j++) {
        curl.exe -sSf --connect-timeout 10 --max-time 180 "http://$backupUrl/scripts.tar" -o "C:\scripts_in.tar" 2>$null
        if ($LASTEXITCODE -eq 0 -and (Test-Path "C:\scripts_in.tar")) {
            $scDownloaded = $true
            break
        }
        Start-Sleep -Seconds 15
    }

    if ($scDownloaded) {
        New-Item -ItemType Directory -Force -Path "C:\restore_sc" | Out-Null
        tar -xf "C:\scripts_in.tar" -C "C:\restore_sc"
        Remove-Item "C:\scripts_in.tar" -Force
        if (Test-Path "C:\restore_sc\desktop") {
            robocopy "C:\restore_sc\desktop" $desktopPath /E /NFL /NDL /NJH /NJS | Out-Null
        }
        Remove-Item "C:\restore_sc" -Recurse -Force
        icacls "C:\Users\administrator1" /grant "administrator1:(OI)(CI)F" /T /Q | Out-Null
        Write-Host "[Tahap 2] scripts.tar berhasil di-restore!"
    } else {
        Write-Host "PERINGATAN: scripts.tar tidak kunjung muncul setelah 35 menit."
    }
}

# 4. Auto-Start start.bat sebagai Administrator (Highest)
$startScript = "C:\Users\administrator1\Desktop\start.bat"
if (Test-Path $startScript) {
    schtasks.exe /Create /TN "AutoStartDesktop" /TR "cmd.exe /c `"$startScript`"" /SC ONCE /ST 00:00 /RU "administrator1" /RP "$env:RDP_PASSWORD" /RL HIGHEST /F
    schtasks.exe /Run /TN "AutoStartDesktop"
    Write-Host "start.bat berhasil dijalankan dalam mode Administrator (HIGHEST)."
}

# 5. Kirim Info RDP ke Telegram
Write-Host "RDP TAILSCALE AKTIF! IP: $tsIP | User: administrator1"
if (-not [string]::IsNullOrWhiteSpace($env:TG_BOT_TOKEN) -and -not [string]::IsNullOrWhiteSpace($env:TG_CHAT_ID)) {
    $msg = "RDP Tailscale Aktif!`nIP: $tsIP`nUser: administrator1`nPass: $($env:RDP_PASSWORD)"
    Invoke-RestMethod -Uri "https://api.telegram.org/bot$($env:TG_BOT_TOKEN)/sendMessage" -Method Post -Body @{ chat_id = $env:TG_CHAT_ID; text = $msg }
}

# 6. Tunggu 320 menit (5 jam 20 menit) -> Masuk TAHAP 1 Estafet
Start-Sleep -Seconds (320 * 60)

New-Item -ItemType Directory -Force -Path "C:\transfer_out\nm_pack\desktop" | Out-Null
"ready" | Out-File "C:\transfer_out\nm_pack\nm_marker.txt"

Get-ChildItem -Path $desktopPath -Directory -Recurse -Filter "node_modules" -ErrorAction SilentlyContinue | Where-Object { $_.FullName -notmatch '\\node_modules\\.*\\node_modules' } | ForEach-Object {
    $relPath = $_.FullName.Substring($desktopPath.Length)
    $destPath = "C:\transfer_out\nm_pack\desktop$relPath"
    robocopy $_.FullName $destPath /E /NFL /NDL /NJH /NJS | Out-Null
}

tar -cf "C:\transfer_out\node_modules.tar" -C "C:\transfer_out\nm_pack" .

# Server HTTP Multi-Thread: Serve file transfer + terima laporan IP baru ke Desktop
@'
import http.server, socketserver, urllib.parse, os

os.chdir(r"C:\transfer_out")

class Handler(http.server.SimpleHTTPRequestHandler):
    def do_GET(self):
        parsed = urllib.parse.urlparse(self.path)
        if parsed.path == "/set_ip":
            qs = urllib.parse.parse_qs(parsed.query)
            ip = qs.get("ip", [""])[0].strip()
            if ip:
                with open(r"C:\Users\administrator1\Desktop\ip_baru.txt", "w", encoding="utf-8") as f:
                    f.write(ip)
            self.send_response(200)
            self.end_headers()
            self.wfile.write(b"OK")
            return
        return super().do_GET()

socketserver.ThreadingTCPServer.allow_reuse_address = True
with socketserver.ThreadingTCPServer(("0.0.0.0", 8888), Handler) as httpd:
    httpd.serve_forever()
'@ | Out-File -FilePath "C:\transfer_out\srv.py" -Encoding utf8

Start-Process -FilePath "python" -ArgumentList "C:\transfer_out\srv.py" -NoNewWindow
Start-Sleep -Seconds 3
$backupHost = "$($tsIP):8888"

# Trigger sesi estafet berikutnya sekarang agar VM baru langsung lapor IP & sedot node_modules.tar
$headers = @{ Authorization = "Bearer $($env:GH_PAT)"; Accept = "application/vnd.github.v3+json" }
$ghUri = "https://api.github.com/repos/$($env:GITHUB_REPO)/actions/workflows/estafet.yml/dispatches"
$payload = @{ ref = "main"; inputs = @{ backup_url = $backupHost } } | ConvertTo-Json
Invoke-RestMethod -Uri $ghUri -Method Post -Headers $headers -Body $payload

if (-not [string]::IsNullOrWhiteSpace($env:TG_BOT_TOKEN) -and -not [string]::IsNullOrWhiteSpace($env:TG_CHAT_ID)) {
    $notif1 = "Estafet Tahap 1 (5j 20m)!`nVM baru menyedot node_modules.tar dari $backupHost.`nFile ip_baru.txt akan muncul di Desktop VM lama."
    Invoke-RestMethod -Uri "https://api.telegram.org/bot$($env:TG_BOT_TOKEN)/sendMessage" -Method Post -Body @{ chat_id = $env:TG_CHAT_ID; text = $notif1 }
}

# 7. Tunggu 30 menit lagi (Total 350 menit = 5 jam 50 menit) -> Masuk TAHAP 2 Estafet
Start-Sleep -Seconds (30 * 60)

taskkill /F /IM node.exe /T 2>$null
Start-Sleep -Seconds 3

New-Item -ItemType Directory -Force -Path "C:\transfer_out\sc_pack\desktop" | Out-Null
robocopy $desktopPath "C:\transfer_out\sc_pack\desktop" /E /XF desktop.ini *.lnk ip_baru.txt /XD .git __pycache__ node_modules | Out-Null

# Pack ke .tmp dulu lalu rename ke scripts.tar agar VM baru tidak menyedot file setengah jadi
tar -cf "C:\transfer_out\scripts.tar.tmp" -C "C:\transfer_out\sc_pack" .
Rename-Item -Path "C:\transfer_out\scripts.tar.tmp" -NewName "scripts.tar" -Force

if (-not [string]::IsNullOrWhiteSpace($env:TG_BOT_TOKEN) -and -not [string]::IsNullOrWhiteSpace($env:TG_CHAT_ID)) {
    $notif2 = "Estafet Tahap 2 (5j 50m)!`nscripts.tar (tanpa node_modules) siap disedot VM baru."
    Invoke-RestMethod -Uri "https://api.telegram.org/bot$($env:TG_BOT_TOKEN)/sendMessage" -Method Post -Body @{ chat_id = $env:TG_CHAT_ID; text = $notif2 }
}

# Tunggu 5 menit untuk memastikan VM baru selesai menyedot scripts.tar, lalu logout
Start-Sleep -Seconds (5 * 60)
& $tsExe logout
