<p align="center">
  <img src="docs/assets/hero.svg" width="100%" alt="freebox-vm: Arch Linux ARM on a Freebox, running one Docker Compose stack behind Traefik">
</p>

Infrastructure for an Arch Linux ARM VM on a Freebox that runs one Docker Compose stack behind Traefik. `STACK_DOMAIN` itself redirects to the GitHub Pages site named in `stack/compose.yaml`.

| Service | Address | Role |
|---|---|---|
| 🔀 Traefik | Ports 80 and 443 | Reverse proxy; certificates from Let's Encrypt |
| 🗂️ Forgejo | `https://git.STACK_DOMAIN`, SSH on port 2222 | Git server |
| 🔁 forgejo-mirror | None | Hourly private mirrors of GitHub repositories in Forgejo |
| 🤖 Hermes Agent | `https://hermes.STACK_DOMAIN` | Agent that runs on your Claude subscription through Claude Code |
| 📈 Grafana | `https://grafana.STACK_DOMAIN` | Logs of the GPU server's cluster; runs on the GPU server, routed when `LLAMA_SERVER_IP` is set |
| 🐙 Argo CD | `https://argo.STACK_DOMAIN` | GitOps for the GPU server's cluster; runs on the GPU server, routed when `LLAMA_SERVER_IP` is set |
| 🏭 Factories | `https://factories.STACK_DOMAIN` | Live diagram of the software factories on the GPU server's cluster; sign in as `factories` with `FACTORIES_PASSWORD`; routed when `LLAMA_SERVER_IP` is set |
| 📊 alchiviz | `https://viz.STACK_DOMAIN` | Built from its GitHub `main`; rebuilt within 5 minutes of a push |
| 📁 FileBrowser Quantum | `https://files.STACK_DOMAIN` | File manager for `/opt/stack/files` and the Freebox share |
| 📋 It's a Plan | `https://plan.STACK_DOMAIN` | Issue tracker, its api under `/api`; the first account registered becomes the instance admin |
| 🎵 music-agent | Port 30020 (Soulseek) | Watches a Spotify playlist; downloads, normalizes and tags its tracks into the Freebox share, and shares them and `Musiques` on Soulseek. Built from the GitHub `main` of `music-agent-pi-durable` |

## How it is built

<p align="center">
  <img src="docs/assets/architecture.svg" width="100%" alt="image/ builds the disk, terraform/ creates the VM on the Freebox, ansible/ deploys the Compose stack to the VM">
</p>

| Directory | Role |
|---|---|
| `image/` | Builds the VM disk with mkosi |
| `terraform/` | Creates the VM and network objects on the Freebox, and the DuckDNS record |
| `ansible/` | Deploys `stack/` to `/opt/stack` on the VM |
| `stack/` | Docker Compose stack with the services above |

## 1. Prepare

Before the first apply, enable Full Stack IP in the Freebox settings; the provider docs say the full port range needs it.

1. Build the VM image, about 2 min (needs Docker).

   ```sh
   image/build.sh
   ```

2. Install Terraform.

   ```sh
   brew install hashicorp/tap/terraform
   ```

3. Create `.env`, then fill it in; see [Configuration](#configuration).

   ```sh
   cp .env.example .env
   ```

4. Load the variables.

   ```sh
   set -a; . ./.env; set +a
   ```

5. Create the Terraform inputs, then edit them.

   ```sh
   cp terraform/terraform.tfvars.example terraform/terraform.tfvars
   ```

## 2. Create the VM

6. Serve the image on the LAN at `image_server_url`, in a second terminal, until step 8 finishes.

   ```sh
   python3 -m http.server -d image/out 8000
   ```

7. Initialise Terraform.

   ```sh
   terraform -chdir=terraform init
   ```

8. Create the VM, disk, DHCP lease, port forwards and DuckDNS record.

   ```sh
   terraform -chdir=terraform apply
   ```

9. Set `FREEBOX_VM_HOST` to the `vm_lan_ip` output, then repeat step 4.

## 3. Deploy the stack

10. Install Ansible.

    ```sh
    brew install ansible
    ```

11. Install the collections.

    ```sh
    ansible-galaxy collection install -r ansible/requirements.yml
    ```

12. Enter the directory.

    ```sh
    cd ansible
    ```

13. Apply both playbooks, in this order.

    ```sh
    ansible-playbook playbooks/update.yml playbooks/stack.yml
    ```

14. Log Claude Code in to your Claude subscription, once.

    ```sh
    ssh -t <user>@<vm> sudo docker compose --project-directory /opt/stack exec -u 10000 hermes /opt/data/claude-cli/bin/claude auth login
    ```

| Playbook | Effect |
|---|---|
| `ansible/playbooks/update.yml` | `pacman -Syu`, reboot if the running kernel was replaced |
| `ansible/playbooks/stack.yml` | Deploys `stack/` to `/opt/stack`, mounts the Freebox share at `/<FREEBOX_SMB_SHARE>`, creates the Forgejo admin, installs the alchiviz update timer, Claude Code, the Hermes Claude subscription plugin, a 2 GiB swap file, and music-agent's spogo cookies and llama.cpp certificate |

## Configuration

### Freebox, VM and DNS

| Variable | Meaning |
|---|---|
| `FREEBOX_ENDPOINT`, `FREEBOX_APP_ID`, `FREEBOX_TOKEN` | Freebox API address, app ID and app token; read by Terraform. Get the ID and token from the provider's `authorize` mode, then approve the app on the Freebox screen |
| `DUCKDNS_TOKEN` | DuckDNS account token; read by the update script, never stored in Terraform state |
| `FREEBOX_VM_HOST`, `FREEBOX_VM_SSH_KEY` | VM address and path to the SSH private key |
| `STACK_DOMAIN` | Public DNS name, for example `example.duckdns.org`; `hermes.`, `git.`, `viz.`, `files.` and `plan.` must resolve too |
| `terraform/terraform.tfvars` | Non-secret Terraform inputs: `ssh_public_key`, `duckdns_subdomain`, `image_server_url`, and optional `hostname`, `freebox_storage_dir`, `lan_ip`, `freebox_public_ipv4`, sizing |

### Services

| Variable | Meaning |
|---|---|
| `HERMES_USER`, `HERMES_PASSWORD`, `HERMES_SESSION_SECRET` | Hermes Webapp sign-in; secret from `openssl rand -hex 32` |
| `FORGEJO_ADMIN_USER`, `FORGEJO_ADMIN_PASSWORD`, `FORGEJO_ADMIN_EMAIL`, `FORGEJO_SECRET_KEY` | Forgejo admin account; secret from `openssl rand -hex 32` |
| `FILEBROWSER_ADMIN_PASSWORD` | Password of the FileBrowser user `admin` |
| `FREEBOX_SMB_SHARE`, `FREEBOX_SMB_USER`, `FREEBOX_SMB_PASSWORD` | Windows share of the Freebox, for example `NVME`, mounted by `stack.yml` at `/<FREEBOX_SMB_SHARE>` on the VM and bound into FileBrowser and music-agent at `/freebox`; its login comes from the Freebox file-sharing settings |
| `FREEBOX_SMB_HIDDEN_DIR` | Folder of that share hidden from FileBrowser: the first folder of `freebox_storage_dir`, which holds the VM disk |
| `MUSIC_AGENT_PLAYLIST` | Spotify playlist music-agent downloads, for example `spotify:playlist:<id>` |
| `MUSIC_AGENT_HARNESS_TOKEN` | Bearer token of music-agent's status API; from `openssl rand -hex 24` |
| `SLSK_USERNAME`, `SLSK_PASSWORD` | Soulseek account |
| `ACOUSTID_API_KEY`, `MUSICBRAINZ_CONTACT`, `DISCOGS_TOKEN` | Track identification services |
| `SPOGO_COOKIES` | Path on this machine of spogo's cookie file, written by `spogo auth import` |
| `ITSAPLAN_POSTGRES_PASSWORD`, `ITSAPLAN_AUTH_SECRET`, `ITSAPLAN_ENCRYPTION_KEY`, `ITSAPLAN_S3_SECRET_KEY` | It's a Plan database password, session secret, key of the stored credentials and attachment store secret; each from `openssl rand -hex 32`. A new `ITSAPLAN_ENCRYPTION_KEY` makes the stored credentials unreadable |

### Optional

| Variable | Meaning |
|---|---|
| `GITHUB_MIRROR_TOKEN` | Read-only GitHub token (`Contents: read`, `Metadata: read` on all repositories); `forgejo-mirror` creates an hourly, private Forgejo pull mirror of every owned, non-fork, non-archived repository, and starts only when the token is set |
| `LLAMA_SERVER_IP` | LAN address of the GPU server; when set, Hermes gets a `gpu-server` provider for its llama.cpp API, using `llama-api-keys/hermes` and `llama-tls.crt` from the repository root, and Traefik routes `grafana.STACK_DOMAIN` to its Grafana on port 3000 , `argo.STACK_DOMAIN` to its Argo CD on port 8081, `factories.STACK_DOMAIN` to the factories view on port 8091 and `nemeton.STACK_DOMAIN` to the Nemeton app on port 8090 |
| `FACTORIES_PASSWORD` | Password of the user `factories` on `factories.STACK_DOMAIN`; required when `LLAMA_SERVER_IP` is set |

### Ports

| Port | Service |
|---|---|
| 80, 443 | Traefik; certificates from Let's Encrypt (TLS-ALPN challenge) |
| 2222 | Forgejo SSH |
| 30020 | music-agent's Soulseek client |

## Limits

### VM and Terraform

- The remote user is `freebox` and needs passwordless `sudo`.
- The image sets no root password and no console login; access is SSH with the cloud-init key only.
- Terraform state is local at `terraform/terraform.tfstate` and is gitignored. Back it up; without it, the Freebox objects must be imported by hand.
- `terraform plan` reads `image/out/freebox-vm.qcow2` to compute its checksum; build the image first.
- `freebox_storage_dir` starts with a disk that must already exist on the Freebox (for example an attached SSD); Terraform creates only the folders below it.
- `disk_size_gib` defaults to 16; raising it makes Terraform recreate the VM on the same disk, and cloud-init grows the root filesystem at boot.
- The Freebox gives VMs 2 CPUs and 2048 MB in total; `vcpus` and `memory_mb` cannot go higher.

### Network and DNS

- Let's Encrypt must reach ports 80 and 443 on both names; a shared Freebox IPv4 cannot forward them.
- The DuckDNS record is updated only on `terraform apply`. If the Freebox public IPv4 changes, apply again. Leave `freebox_public_ipv4` empty only when applying from the home network, because DuckDNS then records the requesting address.

### Forgejo and mirrors

- Forgejo reserves the user name `admin`; pick another `FORGEJO_ADMIN_USER`.
- Forgejo stores `GITHUB_MIRROR_TOKEN` with each mirror of a private GitHub repository; use a read-only, fine-grained token.
- New mirrors are created private. An existing Forgejo repository with the same name is never modified; if it is public, `forgejo-mirror` logs it, and you make it private in its Forgejo settings.
- Mirrors are never deleted: a repository removed, archived or turned into a fork on GitHub stays in Forgejo.

### FileBrowser

- FileBrowser manages `/opt/stack/files`, which shares the VM disk with the system, and the Freebox share mounted at `/<FREEBOX_SMB_SHARE>`, read-write, except `FREEBOX_SMB_HIDDEN_DIR`.
- `FREEBOX_SMB_USER` and `FREEBOX_SMB_PASSWORD` must not contain a comma, `$`, `#`, a quote or a space.
- `stack.yml` writes the share login to `/etc/freebox-smb-credentials` and its `/etc/fstab` entry; after changing a `FREEBOX_SMB_` variable, rerun `stack.yml`.
- After changing `stack/filebrowser/config.yaml`, restart FileBrowser with `docker compose restart filebrowser` in `/opt/stack`.

### Hermes and Claude

- Hermes runs on the Claude subscription through Claude Code. `extra_usage: stop` with a 97 % reserve refuses requests near the plan limit, but one request can still cross it and bill usage credits; turn usage credits off in the Claude account settings to rule out extra charges.
- Hermes runs one Claude Code process at a time (`max_concurrent: 1`); each one uses about 250 MB of RAM. The stack peaks near 2 GB and leans on the swap file.

### It's a Plan

- Registration is open until the first account exists; register it right after the first deploy, then set the registration mode to invite only in god mode under **Authentication**.
- The release is `itsaplan_version` in `ansible/playbooks/stack.yml`; raise it and rerun `stack.yml` to upgrade. `itsaplan-migrate` dumps the database to the `stack_itsaplan-backups` volume before applying a release's migrations.
- Data lives in the volumes `stack_itsaplan-postgres` (database) and `stack_itsaplan-rustfs` (attachments).
- Its five running containers use about 640 MB of RAM; when memory runs out, the kernel kills music-agent first.
- The Telegram bot service is not deployed, so Telegram account links and notifications do not work.

### music-agent

- music-agent writes to `Loseless Tracks` and `Losy Tracks` at the root of `FREEBOX_SMB_SHARE`, and shares them and `Musiques`; the three folders must exist.
- Its review step calls the GPU server's llama.cpp with `llama-api-key` and `llama-tls.crt` from the repository root; set `LLAMA_SERVER_IP`.
- One Soulseek account allows one client: stop every other client of `SLSK_USERNAME` before the stack starts.
- Delete any router forward of port 30020 to another machine before `terraform apply`; the Freebox refuses a second forward of the same port.
- spogo's cookies expire; after `spogo auth import` on this machine, rerun `stack.yml`.
- soulseek-rs has no web UI. Its TUI attaches to the running daemon:

  ```sh
  ssh -t freebox@<vm> sudo docker exec -it stack-music-agent-1 soulseek-rs --daemon /data/slsk/daemon.sock
  ```
