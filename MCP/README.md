# Private ipmlxd MCP bridge (experimental)

A private single-user bridge for ChatGPT to inspect the currently open UIKit/Swift project, read source chunks, save new/updated sources with revision checks and backups, typecheck Swift, build locally and read the result. It does not execute built apps, sign/install IPA, read credentials or arbitrary filesystem paths, or control other apps. Explicit read-only or edit/build permission is selected on the phone. No changes to native Swift toolchain required.

## Run on your PC

Use a private trusted Wi-Fi network; no public ports. Python 3.11+ and OpenSSL (e.g. installed locally) are required. Run from the MCP directory:

    python -m venv .venv

Activate the environment (Windows PowerShell: .venv\Scripts\Activate.ps1; macOS/Linux: source .venv/bin/activate), then:

    python -m pip install -r requirements.txt
    python -m unittest -v test_relay

Find your PC private IPv4 address (Windows ipconfig). Replace 192.168.1.10 with that actual address. Generate a short-lived, local certificate with an IP subject alternative name:

    openssl req -x509 -newkey rsa:2048 -sha256 -days 7 -nodes -keyout relay-key.pem -out relay-cert.pem -subj "/CN=192.168.1.10" -addext "subjectAltName=IP:192.168.1.10" -addext "extendedKeyUsage=serverAuth"
    python relay.py --bind 192.168.1.10 --cert relay-cert.pem --key relay-key.pem

Keep the key private; never upload it. The relay displays its HTTPS URL, random session token and certificate fingerprint locally. Enter these in ipmlxd Settings > ChatGPT / MCP, choose permissions. The app uses a pinned local TLS certificate with hostname/validity evaluation. Allow the local-network permission if prompted. Keep the phone unlocked and the MCP screen open. It disconnects when the app loses foreground. Stop the relay when done. Don't share the token in ChatGPT.

## Connect ChatGPT

Use OpenAI's Secure MCP Tunnel on the same PC, following https://developers.openai.com/api/docs/guides/secure-mcp-tunnels . Configure the private MCP target http://127.0.0.1:8765/mcp; do not publish this loopback MCP endpoint or forward port 8765. The relay uses a dedicated single-owner, local tunnel trust boundary, not a public multi-user OAuth server. Ensure that the tunnel is associated only with your own authorized workspace/account and access is restricted; do not share it. Runtime API credentials are entered locally per official instructions. ChatGPT custom MCP server and tunnel availability depend on account/workspace access. In ChatGPT web Plugins > + > Add custom MCP server > Tunnel, select your tunnel, configure required auth for your workspace, create and install the plugin. No-auth is appropriate only if the private tunnel is access-restricted to the owner; do not use it for public or shared access. ChatGPT cannot connect until the user creates/authorizes the tunnel and plugin.

Use ChatGPT on the PC or another device while ipmlxd remains foreground on iPhone. Call device_status, then command_result(ticket) until done. Each tool returns a ticket rather than keeping a long MCP request open. Only one command is active at a time; no repeated delivery. list_files returns SHA256; read_file accepts UTF-16 ranges. write_file requires the current full-file SHA256 (or 'new' only for a new file). build_project runs the same IDE compile action; command_result returns diagnostics. read_build_log only returns logs from this session.

## Limits and security

- No public hosting, automatic connector installation or tunnel setup from GitHub Actions. The owner must run the relay and register the private tunnel.
- No remote deletion, shell, arbitrary paths, signing credentials or external-app control. Source text itself may contain private data: connect only the intended project. The owner approves write/build permission per session.
- Session data and queue live in relay memory. A stopped foreground session cannot execute new commands. In-flight builds may finish locally. Results expire after ten minutes or inactivity. Reconnect by restarting the relay if another session has not expired.
- TLS certificate and token are never stored by the app. Do not expose the device API to the internet. A compromised local PC is outside this trust model.
- Device integration and actual ChatGPT tunnel call still require validation. This is not a public OAuth-enabled MCP service.
