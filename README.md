Local VS Code Web over HTTPS (Caddy + mkcert)

This project sets up a fully local, LAN-only HTTPS endpoint for VS Code Web with trusted certificates for iPad and other devices. No external tunnels or relays.

What you get
- Caddy reverse proxy on port 443 (or 8443 on macOS when not root) serving a certificate issued by mkcert.
- code-server running locally on 127.0.0.1:3100.
- iPad can browse https://<your-ip> and "Add to Home Screen" for an app-like UX.

Prereqs
- Windows 11/10 with WSL2 (Ubuntu recommended) for the Windows script.
- macOS with Homebrew for the mac script.
- Your LAN IPs are fixed (as provided), e.g.:
  - Windows: 10.42.69.238
  - MacBook: 10.42.69.152

Windows setup
- Script: vscode-web-https-setup/windows/setup-vscode-web-https.ps1
- Run in elevated PowerShell (Administrator):
  - vscode-web-https-setup/windows/setup-vscode-web-https.ps1 -LanIp 10.42.69.238 -ProjectDir 'C:\\path\\to\\project' -Password 'StrongPassword!'
- What it does:
  - Installs mkcert and Caddy via winget.
  - Initializes mkcert root CA and issues a cert for 10.42.69.238 into C:\Caddy\certs.
  - Writes C:\Caddy\Caddyfile with a reverse proxy to 127.0.0.1:3100 and HTTP→HTTPS redirect.
  - Opens Windows Firewall for TCP 443.
  - Installs code-server in WSL (Ubuntu by default) and creates ~/.local/bin/run-code-server.sh to start it.
  - Optional: creates a Scheduled Task to auto-start code-server on logon.
- Start services:
  - Start code-server: wsl -e sh -lc '~/.local/bin/run-code-server.sh'
  - Start Caddy: caddy run --config C:\Caddy\Caddyfile

macOS setup
- Script: vscode-web-https-setup/macos/setup-vscode-web-https.sh
- Run in Terminal:
  - vscode-web-https-setup/macos/setup-vscode-web-https.sh 10.42.69.152 3100 'StrongPassword!' "$PWD"
- What it does:
  - Installs mkcert, caddy, and code-server via Homebrew.
  - Initializes mkcert root CA and issues a cert for 10.42.69.152 into <brew-prefix>/etc/caddy/certs.
  - Writes <brew-prefix>/etc/caddy/Caddyfile with reverse proxy to 127.0.0.1:3100 and HTTP→HTTPS redirect.
  - Writes ~/.config/code-server/config.yaml and starts code-server + caddy via brew services.

iPad trust
- You must trust each machine's mkcert root CA on the iPad once (Windows and Mac will each have a different local CA):
  - On Windows: copy $(mkcert -CAROOT)\rootCA.pem to the iPad and install the profile; then enable full trust (Settings → General → About → Certificate Trust Settings).
  - On macOS: copy $(mkcert -CAROOT)/rootCA.pem to the iPad and trust similarly.

Using it
- From iPad Safari, visit:
  - Windows: https://10.42.69.238
  - Mac:     https://10.42.69.152:8443 (or 443 if you run the mac script with sudo and HTTPS_PORT=443)
- Log in with the password you set. Add to Home Screen for a full-screen PWA-like app.

Notes
- Change the default password! Use a strong value per machine.
- If you prefer a hostname (e.g., code.local), add a local DNS record on your router and reissue certs: mkcert code.local 10.42.69.238 (and update the Caddyfile site label).
- If macOS firewall prompts on first use, allow incoming connections for caddy.
