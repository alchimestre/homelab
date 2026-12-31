<p align="center">
  <img src="docs/assets/hero.svg" width="100%" alt="homelab: a GPU server running Qwen4 on the PolyStrata engine in k3s, and a Freebox VM running a Docker Compose stack, both rebuilt from this repository">
</p>

Infrastructure as code for a GPU server that serves Qwen4 35B on the PolyStrata engine from single-node k3s, and for a Freebox VM that runs a Docker Compose stack. GPU server commands run from a Mac; the network boot needs a boot server wired to the same network as the server.

| Part | Paths | What runs | Guide |
|---|---|---|---|
| 🖥️ GPU server | `provision/`, `bootstrap/`, `cluster/` | Ubuntu Server 24.04, k3s, Cilium, Argo CD, Kata Containers, cert-manager, Loki, NVIDIA GPU Operator, PolyStrata, llama.cpp, LiteLLM, PostgreSQL | This page |
| 📦 Freebox VM | `freebox-vm/` | Traefik, Forgejo, Hermes Agent, alchiviz, FileBrowser Quantum, It's a Plan | [`freebox-vm/README.md`](freebox-vm/README.md) |

## 🧠 Models

| Model | Engine | Runs on | Serves | Measured |
|---|---|---|---|---|
| Qwen4 35B A3B, abliterated UD-IQ2_XS GGUF | PolyStrata | RTX 3070, 8 GB; pictures on the CPU | Chat, pictures, tools and agents; 128k context, one request at a time, others wait their turn | 115–137 tokens/s generated, about 1,640 tokens/s read |
| Qwen2.5-Coder 1.5B, Q8 | llama.cpp | CPU, 4 threads | Code completion as you type | 0.3–0.6 s per suggestion |

Thinking defaults to effort `low`; send `"reasoning_effort": "none"` for answers about 5 times faster, as on a 1,700-token code review: 18 s instead of 101 s.

## 🏗️ How the GPU server is built

```mermaid
flowchart LR
  mac["Mac: Ansible"] -- "wake-on-LAN, PXE or USB key" --> ubuntu["Ubuntu Server 24.04"]
  mac -- "bootstrap/" --> argocd
  github["GitHub: cluster/"] --> argocd
  subgraph server["GPU server"]
    ubuntu --> k3s["k3s, Cilium"] --> argocd["Argo CD"]
    argocd --> platform["Kata, cert-manager, Loki"]
    argocd --> operator["NVIDIA GPU Operator"] --> polystrata["PolyStrata: Qwen4 35B on the GPU"]
    argocd --> proxy["llama-proxy: API keys, HTTPS on port 8080"]
    proxy --> polystrata
    proxy --> coder["llama.cpp: Qwen2.5-Coder on the CPU"]
    litellm["LiteLLM: HTTPS on port 4000"] --> proxy
    litellm --> db["PostgreSQL: LiteLLM logs and keys"]
  end
  clients["Mac, editors, agents, pods"] -- "API key" --> proxy
  clients -- "LiteLLM key" --> litellm
```

Ansible installs k3s, Cilium, Argo CD and its bootstrap secrets: the GitHub deploy key and the age key Argo CD decrypts SOPS secrets with. Argo CD applies the resources listed in `cluster/kustomization.yaml` from the `main` branch of GitHub, including the SOPS-encrypted Secrets in `cluster/secrets/` which it decrypts with KSOPS; a change takes effect once it is pushed.

## 1. 🔧 Firmware setup (once, at the server)

1. Disable Secure Boot.
2. Enable UEFI network boot and put it first in the boot order.
3. Enable wake-on-LAN.
4. Disable ErP and deep-sleep power saving.
5. Note the Ethernet MAC address.

## 2. 💿 Install or reinstall

1. Install the tools.

   ```sh
   brew bundle
   ```

2. Create the inventory, then set `mac_address` in it.

   ```sh
   cp provision/inventory.example.yml provision/inventory.yml
   ```

3. Power the server off if it is running.

   ```sh
   ssh ubuntu@gpu-server sudo poweroff
   ```

4. Install Ubuntu over the network; the playbook returns when the installed system has booted. To install from a USB key instead, follow [Install from a USB key](#install-from-a-usb-key), then continue at step 5.

   ```sh
   ansible-playbook provision/install.yml --ask-become-pass
   ```

5. Configure the server and deploy the workloads.

   ```sh
   ansible-playbook provision/configure.yml
   ```

6. Point `kubectl` at the cluster.

   ```sh
   export KUBECONFIG=$PWD/kubeconfig
   ```

## 📥 Fill the PolyStrata folder

Run on the GPU server as root, once after a fresh data disk; the `polystrata` pod does not serve until all three are there.

1. Put the PolyStrata source in place.

   ```sh
   cd /var/lib/rancher/k3s/storage/polystrata && git clone --depth 1 --branch v0.2.20-poly.12 https://github.com/simplexai-labs/PolyStrata src
   ```

2. Put a standalone Python 3.12 inside it, where `setup.sh` looks first.

   ```sh
   cd /var/lib/rancher/k3s/storage/polystrata/src/terminal && curl -fLo /tmp/python.tgz https://github.com/astral-sh/python-build-standalone/releases/download/20261009/cpython-3.12.15%2B20261009-x86_64-unknown-linux-gnu-install_only.tar.gz && echo "5864001bf969db329fadc2b654c4878c6027d170c6bd77e28f88666260bcaf63  /tmp/python.tgz" | sha256sum -c - && tar xzf /tmp/python.tgz
   ```

3. Download the model and its picture reader, then check them against the repository's `SHA256SUMS.txt`.

   ```sh
   mkdir -p /var/lib/rancher/k3s/storage/polystrata/models/qwen4-abliterated-UD-IQ2_XS && cd $_ && for f in UD-IQ2_XS/Qwen4-35B-A3B-abliterated-UD-IQ2_XS-00001-of-00002.gguf UD-IQ2_XS/Qwen4-35B-A3B-abliterated-UD-IQ2_XS-00002-of-00002.gguf mmproj-BF16.gguf; do curl -fLC - -o "$(basename $f)" "https://huggingface.co/SC117/Qwen4-35B-A3B-abliterated-UD-GGUF/resolve/main/$f"; done && sha256sum *.gguf
   ```

## 3. ⚡ Use the GPU

1. Trust the certificate in the login keychain, once per certificate, so browsers accept it.

   ```sh
   security add-trusted-cert -r trustRoot -k "$HOME/Library/Keychains/login.keychain-db" llama-tls.crt
   ```

2. Print your API key; each caller has its own, named after it in `llama-api-keys/`.

   ```sh
   cat llama-api-keys/mac
   ```

3. Call the OpenAI-compatible API.

   ```sh
   curl --cacert llama-tls.crt https://gpu-server:8080/v1/chat/completions -H "Authorization: Bearer $(cat llama-api-keys/mac)" -H 'Content-Type: application/json' -d '{"messages":[{"role":"user","content":"Hello"}]}'
   ```

4. Call the same model through LiteLLM.

   ```sh
   curl --cacert llama-tls.crt https://gpu-server:4000/v1/chat/completions -H "Authorization: Bearer $(cat litellm-master-key)" -H 'Content-Type: application/json' -d '{"model":"qwen4","messages":[{"role":"user","content":"Hello"}]}'
   ```

5. Check that the model sits in GPU memory.

   ```sh
   kubectl exec deploy/polystrata -- nvidia-smi
   ```

6. Print the Grafana password of user `admin`; Grafana is at `https://grafana.STACK_DOMAIN` once the Freebox VM sets `LLAMA_SERVER_IP`, see [`freebox-vm/README.md`](freebox-vm/README.md).

   ```sh
   cat grafana-admin-password
   ```

7. Print the Argo CD password of user `admin`; Argo CD is at `https://argo.STACK_DOMAIN` under the same condition.

   ```sh
   kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d
   ```

## 🔌 Connect a client

| Client | Base URL | API key | Model |
|---|---|---|---|
| OpenAI-compatible chat tool on the Mac | `https://gpu-server:8080/v1` | `llama-api-keys/mac` | Any name; PolyStrata answers with Qwen4 |
| Editor code completion, fill-in-the-middle | `https://gpu-server:8080/v1/completions` | `llama-api-keys/mac` | `ggml-org/Qwen2.5-Coder-1.5B-Q8_0-GGUF`, Qwen prompt format |
| OpenAI-compatible tool through LiteLLM | `https://gpu-server:4000/v1` | `litellm-master-key` | `qwen4`, or `ggml-org/Qwen2.5-Coder-1.5B-Q8_0-GGUF` |
| Pod in the cluster | `http://llama-proxy.default.svc:8090/v1` | The caller's own file in `llama-api-keys/` | Any name; send `X-Caller-Namespace` to split usage per namespace |

## 🔐 Secrets

Kubernetes Secrets are SOPS-encrypted in `cluster/secrets/*.sops.yaml` and listed in `cluster/secrets-generator.yaml`. `provision/configure.yml` installs the age key as the `sops-age` Secret in namespace `argocd`; Argo CD decrypts the files with KSOPS on each sync.

To change a secret, edit it with SOPS, then commit and push.

```sh
export SOPS_AGE_KEY_FILE="$HOME/.config/sops/age/keys.txt"
sops edit cluster/secrets/litellm-master-key.sops.yaml
git commit -am "Update LiteLLM master key"
git push
```

Keep the matching local untracked file in sync when local tools use the value.

## 🔐 LiteLLM Admin UI

Open `https://gpu-server:4000/ui` and sign in as `admin@gpu-server.local` with the password in `litellm-ui-admin-password`. The first sign-in asks for a new password. On a fresh database, create the user once with a password of at least 12 characters containing upper case, lower case, a digit and a symbol.

```sh
curl --cacert llama-tls.crt -X POST https://gpu-server:4000/user/new -H "Authorization: Bearer $(cat litellm-master-key)" -H 'Content-Type: application/json' -d '{"user_id":"admin","user_email":"admin@gpu-server.local","user_role":"proxy_admin","auto_create_key":false}'
jq -n --arg password "$(cat litellm-ui-admin-password)" '{user_id:"admin", password:$password}' | curl --cacert llama-tls.crt -X POST https://gpu-server:4000/user/update -H "Authorization: Bearer $(cat litellm-master-key)" -H 'Content-Type: application/json' -d @-
```

## 💾 Install from a USB key

1. Build the image.

   ```sh
   ansible-playbook provision/usb.yml
   ```

2. Find the key's disk number, `diskN`.

   ```sh
   diskutil list external physical
   ```

3. Unmount the key.

   ```sh
   diskutil unmountDisk /dev/diskN
   ```

4. Write the image; this erases the key.

   ```sh
   sudo dd if=provision/.cache/autoinstall-ubuntu-24.04.5-live-server-amd64.iso of=/dev/rdiskN bs=4m
   ```

5. Start the server from the key with its one-time boot menu, choosing the "UEFI:" entry of the key.
6. Type `yes` when the installer asks to continue with autoinstall.
7. Remove the key when the server restarts, then forget the SSH host key of the previous install.

   ```sh
   ssh-keygen -R "$(ansible-inventory --host gpu-server | jq -r '.ansible_host // "gpu-server"')"
   ```

## ⚙️ Settings

| Variable | File | Default | Meaning |
|---|---|---|---|
| host name | `provision/inventory.yml` | `gpu-server` | Hostname of the server; must resolve on the network, or add `ansible_host` with its IP address |
| `mac_address` | `provision/inventory.yml` | none | Ethernet MAC address of the server, lowercase |
| `ansible_user` | `provision/inventory.yml` | `ubuntu` | Login user, key-only SSH, passwordless sudo |
| `install_disk` | `provision/group_vars/all.yml` | `/dev/nvme0n1` | Disk erased by every install |
| `data_disk` | `provision/group_vars/all.yml`, or per server in `provision/inventory.yml` | `/dev/sda` | SATA disk formatted once, reused afterwards; `""` leaves every SATA disk untouched and keeps storage on the install disk |
| `ssh_public_key_file` | `provision/group_vars/all.yml` | `$HOME/.ssh/id_ed25519.pub` | Public key authorised for `ansible_user` |
| `lan_cidr` | `provision/group_vars/all.yml` | `192.168.1.0/24` | Network allowed through the server's ufw firewall; SSH stays rate-limited |
| `boot_server` | `provision/group_vars/all.yml`, or per server in `provision/inventory.yml` | `localhost` | Inventory host that answers the network boot; a Linux host also needs `cache_dir`, a writable folder with 3 GB free |
| `gpu_time_slicing` | `provision/group_vars/all.yml` | `false` | Share the GPU between pods, in as many shares as `replicas` in `cluster/gpu-operator.yaml`; rerun `provision/configure.yml` after changing it |
| `sops_age_key_file` | `provision/configure.yml` | `$HOME/.config/sops/age/keys.txt` | age private key `provision/configure.yml` installs as the `sops-age` Secret in namespace `argocd`; Argo CD decrypts `cluster/secrets/*.sops.yaml` with it |
| `argocd_domain` | `provision/group_vars/all.yml`, or per server in `provision/inventory.yml` | `argocd.example.com` | Public name of Argo CD, used in the links it generates |
| `argocd_repo_url`, `argocd_revision` | `provision/group_vars/all.yml` | `git@github.com:alchimestre/homelab.git`, `main` | Repository and branch Argo CD reads `cluster/` from |
| `argocd_http_port` | `provision/group_vars/all.yml` | `8081` | Port of the server that publishes the Argo CD UI over HTTP; equals `argocd_port` in `freebox-vm/ansible/playbooks/stack.yml` |

## 📁 Files

### Provisioning

| Path | Purpose |
|---|---|
| `provision/install.yml` | Wakes the server and installs Ubuntu Server 24.04 unattended; erases the install disk |
| `provision/usb.yml` | Builds an Ubuntu Server 24.04 ISO for a USB key that installs unattended after one confirmation; erases the install disk |
| `provision/configure.yml` | Mounts the data disk, enables ufw with rate-limited SSH and the LAN and cluster networks allowed, installs k3s without its built-in network plugin, deploys `bootstrap/`, waits for Argo CD to sync `cluster/`, checks that PolyStrata sees the GPU, saves `kubeconfig`; safe to rerun |
| `provision/group_vars/all.yml` | Settings shared by both playbooks |
| `provision/inventory.example.yml` | Template for the untracked `provision/inventory.yml` |
| `Brewfile` | Tools the steps above need |

### Bootstrap, deployed by `provision/configure.yml`

| Path | Purpose |
|---|---|
| `bootstrap/cilium.yaml` | Cilium, the pod network and network policy enforcer |
| `bootstrap/argocd.yaml` | Argo CD, its UI published over HTTP on port 8081 of the server, the deploy key it reads GitHub with, and the KSOPS plugin with the age key it decrypts `cluster/secrets/` with |
| `bootstrap/namespaces.yaml` | Namespace `logging`, used by Loki and Grafana |
| `bootstrap/root/apps.yaml` | Application `cluster`, which makes Argo CD apply `cluster/` |

### Cluster, applied by Argo CD from GitHub

| Path | Purpose |
|---|---|
| `cluster/kustomization.yaml` | Resources Argo CD applies; runs the KSOPS generator before syncing |
| `cluster/kata.yaml` | Kata Containers; adds the `kata-qemu-runtime-rs` runtime class, which runs a pod in its own virtual machine |
| `cluster/cert-manager.yaml` | cert-manager and its CSI driver, which issue TLS certificates to pods |
| `cluster/logging.yaml` | Loki, Grafana Alloy and Grafana in namespace `logging`: Alloy ships the stdout of every pod outside `logging` to Loki, kept 30 days; Grafana published over HTTP on port 3000 of the server, its links pointing at `root_url` |
| `cluster/dashboards.yaml` | Grafana dashboard "Qwen usage": requests, prompt and generated tokens, speed per model and request duration per model, and tokens and requests per caller, all from the proxy's request records in Loki, so it covers PolyStrata and the code model alike; also the AI factory LLM calls dashboard |
| `cluster/gpu-operator.yaml` | NVIDIA GPU Operator and the time-slicing config |
| `cluster/llama-cpp.yaml` | llama.cpp server with one GPU, reachable inside the cluster only, behind the internal API key; the model, context size and `llama-server` options are its `args`; models stored on the data disk; `replicas: 0` while PolyStrata holds the GPU |
| `cluster/llama-coder.yaml` | Small code-completion model on the CPU, reached through the proxy by requests whose `model` is `ggml-org/Qwen2.5-Coder-1.5B-Q8_0-GGUF` |
| `cluster/polystrata.yaml` | PolyStrata engine serving the abliterated UD-IQ2_XS GGUF of Qwen4 (`SC117/Qwen4-35B-A3B-abliterated-UD-GGUF`) with picture input, from `/var/lib/rancher/k3s/storage/polystrata`, which is filled by hand (see [Fill the PolyStrata folder](#-fill-the-polystrata-folder)), over plain HTTP inside the cluster; while it holds the GPU, `cluster/llama-cpp.yaml` has `replicas: 0` and the proxy's `BACKEND_HOST` names `polystrata-backend` |
| `cluster/llama-proxy.yaml` | Proxy published over HTTPS on port 8080 of the server and over plain HTTP on port 8090 inside the cluster: checks the caller's API key, forwards to `BACKEND_HOST`, or to the code model for requests naming `CODER_MODEL`, and logs one JSON line per request with caller, prompt and generated tokens |
| `cluster/litellm.yaml` | LiteLLM gateway published over HTTPS on port 4000 of the server, authenticated with `litellm-master-key`: sends requests for its configured models through `llama-proxy`; PostgreSQL stores its logs and keys on a 1 GiB volume |
| `cluster/secrets-generator.yaml` | KSOPS generator listing every encrypted Secret file |
| `cluster/secrets/*.sops.yaml` | SOPS-encrypted proxy certificate, API keys, caller keys, Grafana password and LiteLLM keys and database credentials |

### Local, untracked

| Path | Purpose |
|---|---|
| `kubeconfig` | Cluster credentials, saved by `provision/configure.yml` |
| `argocd-deploy-key`, `argocd-deploy-key.pub` | SSH key Argo CD reads GitHub with, generated by `provision/configure.yml` on its first run; add the `.pub` file to the GitHub repository as a read-only deploy key |
| `llama-api-keys/` | Plaintext caller API keys matching `callers.json` in `cluster/secrets/llama-proxy-callers.sops.yaml`, for local clients |
| `llama-tls.crt`, `llama-tls.key` | Plaintext proxy certificate and private key matching `cluster/secrets/llama-cpp-tls.sops.yaml`, for local clients and certificate renewal |
| `llama-api-key` | Plaintext internal API key matching `cluster/secrets/llama-cpp-api-key.sops.yaml` |
| `grafana-admin-password` | Plaintext Grafana password of user `admin`, matching `cluster/secrets/grafana-admin.sops.yaml` |
| `litellm-master-key`, `litellm-salt-key`, `litellm-db-password` | Plaintext copies of the LiteLLM values in `cluster/secrets/*.sops.yaml` |
| `litellm-ui-admin-password` | Password of the LiteLLM Admin UI user `admin@gpu-server.local`, kept untracked |

## ⚠️ Limits

### Install

- `provision/install.yml` erases `install_disk` on every run.
- `provision/install.yml` answers only `mac_address`; every other machine on the network is ignored.
- If `provision/install.yml` is interrupted, stop its boot server with `sudo pkill dnsmasq` on `boot_server`; while it runs, the server reinstalls on every network boot.
- The server must be powered off before a reinstall; a hung server needs its power button held.
- k3s reads its network plugin flags only when it is installed; changing them on an installed server needs [Install or reinstall](#2-install-or-reinstall).

### Firewall

- `provision/configure.yml` enables ufw: incoming denied, outgoing and routed allowed.
- SSH on port 22 is accepted from any source, limited to 6 new connections per 30 seconds from one IP; further connections are rejected for 30 seconds.
- Every other service is accepted only from `lan_cidr`, the pod network `10.42.0.0/16` and the service network `10.43.0.0/16`.
- Rerunning `provision/configure.yml` removes `LAN`, `k3s pods` and `k3s services` allow rules whose network is no longer configured; other rules are left alone.

### Storage

- `provision/configure.yml` formats `data_disk` only when no filesystem is labelled `k3s-storage`, and fails when `data_disk` is not a SATA device.
- To force a fresh format of the data disk, rename its label first with `sudo e2label /dev/sda old`.
- Only the llama.cpp model folder and `/var/lib/rancher/k3s/storage/polystrata` are reused after a reinstall; other volumes keep their files on the data disk but are not reattached.

### GPU and pods

- Without time-slicing, one pod holds the GPU at a time.
- Time-slicing does not isolate GPU memory; two pods share the same 8 GB.
- A pod runs in a virtual machine only when it sets `runtimeClassName: kata-qemu-runtime-rs`; such a pod cannot use the GPU.
- PolyStrata fills most of the 8 GB of GPU memory by design; no other GPU pod fits beside it.
- PolyStrata has no `/v1/completions` endpoint; code completion goes to the CPU code model.
- Each start of `cluster/polystrata.yaml` reruns PolyStrata's `setup.sh`, which reaches GitHub and PyPI only when its engine or Python packages are missing.
- The proxy asks for an API key on every path except `/health`, so the engines' chat pages do not open in a browser.
- With llama.cpp holding the GPU, the first run of `provision/configure.yml`, and any change of its `--hf-repo` model, downloads the model; the playbook fails if that takes more than 30 minutes; rerun it to continue.

### Certificate and keys

- The certificate is valid only for the host name in `provision/inventory.yml`, for 825 days; requests to the IP address fail verification.
- `~/.config/sops/age/keys.txt` is the root key for every encrypted Secret; back it up and never commit it. Without it, Argo CD cannot decrypt `cluster/secrets/*.sops.yaml`.
- To renew the certificate, replace `tls.crt` and `tls.key` in `cluster/secrets/llama-cpp-tls.sops.yaml` with `sops edit`, push, restart the pods that mount `llama-cpp-tls` (`litellm`, `llama-coder`, `llama-cpp`, `llama-proxy`), and trust the new certificate in the login keychain.
- To replace a caller's API key, change its key in `callers.json` in `cluster/secrets/llama-proxy-callers.sops.yaml` with `sops edit`, push, and replace the caller's file in `llama-api-keys/`; the proxy picks the new key up within about a minute.
- To replace the LiteLLM master key, edit `cluster/secrets/litellm-master-key.sops.yaml`, push, replace `litellm-master-key`, and restart the `litellm` pod.
- The LiteLLM PostgreSQL password is set only when the volume is first initialized; to change it, alter the role in PostgreSQL, then update `password` and `database-url` in `cluster/secrets/litellm-db.sops.yaml` and restart the `litellm` pod.
- A change to `proxy.py` in `cluster/llama-proxy.yaml` takes effect only after `llama-proxy/code-revision` in the same file is raised.
- Argo CD reverts any change made with `kubectl` to a resource from `cluster/`; change the file and push instead.
- Argo CD reads GitHub only after `argocd-deploy-key.pub` is added to the repository as a deploy key; until then `provision/configure.yml` fails waiting for the sync.
- Do not commit `kubeconfig`, `llama-api-key`, `llama-api-keys/`, `llama-tls.key`, `grafana-admin-password`, `litellm-master-key`, `litellm-salt-key`, `litellm-db-password`, `litellm-ui-admin-password`, `argocd-deploy-key`, `~/.config/sops/age/keys.txt` or `provision/inventory.yml`; only the encrypted `cluster/secrets/*.sops.yaml` files belong in Git.
