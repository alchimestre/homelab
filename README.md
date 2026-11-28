# Homelab GPU server

Ansible playbooks that install a single-node k3s server with an NVIDIA GPU over PXE, and the manifests that run on it. Commands run from a Mac on the same wired network as the server.

## Files

| Path | Purpose |
|---|---|
| `provision/install.yml` | Wakes the server and installs Ubuntu Server 24.04 unattended; erases the install disk |
| `provision/configure.yml` | Mounts the data disk, installs k3s, deploys `cluster/`, checks that llama.cpp sees the GPU, saves `kubeconfig`; safe to rerun |
| `provision/group_vars/all.yml` | Settings shared by both playbooks |
| `provision/inventory.example.yml` | Template for the untracked `provision/inventory.yml` |
| `cluster/gpu-operator.yaml` | NVIDIA GPU Operator and an opt-in time-slicing config; a template rendered and deployed by `provision/configure.yml` |
| `cluster/llama-cpp.yaml` | llama.cpp server with one GPU, published on port 8080 of the server; models stored on the data disk; a template rendered and deployed by `provision/configure.yml` |
| `Brewfile` | Tools the steps below need |

## Settings

| Variable | File | Default | Meaning |
|---|---|---|---|
| host name | `provision/inventory.yml` | `gpu-server` | Hostname of the server; must resolve on the network, or add `ansible_host` with its IP address |
| `mac_address` | `provision/inventory.yml` | none | Ethernet MAC address of the server, lowercase |
| `ansible_user` | `provision/inventory.yml` | `ubuntu` | Login user, key-only SSH, passwordless sudo |
| `install_disk` | `provision/group_vars/all.yml` | `/dev/nvme0n1` | Disk erased by every install |
| `data_disk` | `provision/group_vars/all.yml` | `/dev/sda` | SATA disk formatted once, reused afterwards |
| `ssh_public_key_file` | `provision/group_vars/all.yml` | `$HOME/.ssh/id_ed25519.pub` | Public key authorised for `ansible_user` |
| `gpu_time_slicing` | `provision/group_vars/all.yml` | `false` | Share the GPU between pods; rerun `provision/configure.yml` after changing it |
| `gpu_time_slicing_shares` | `provision/group_vars/all.yml` | `2` | Number of pods that share the GPU when `gpu_time_slicing` is on; at least 2 |
| `llama_model` | `provision/group_vars/all.yml` | `bartowski/Meta-Llama-3.1-8B-Instruct-GGUF:Q4_K_M` | Hugging Face repository and quantisation that llama.cpp downloads and serves |
| `llama_context_tokens` | `provision/group_vars/all.yml` | `8192` | Context size; larger values use more GPU memory |

## Firmware setup (once, at the server)

1. Disable Secure Boot.
2. Enable UEFI network boot and put it first in the boot order.
3. Enable wake-on-LAN.
4. Disable ErP and deep-sleep power saving.
5. Note the Ethernet MAC address.

## Install or reinstall

1. Install the tools.

   ```
   brew bundle
   ```

2. Create the inventory, then set `mac_address` in it.

   ```
   cp provision/inventory.example.yml provision/inventory.yml
   ```

3. Power the server off if it is running.

   ```
   ssh ubuntu@gpu-server sudo poweroff
   ```

4. Install Ubuntu; the playbook returns when the installed system has booted.

   ```
   ansible-playbook provision/install.yml --ask-become-pass
   ```

5. Configure the server and deploy the workloads; rerun it after changing a file in `cluster/`.

   ```
   ansible-playbook provision/configure.yml
   ```

6. Point `kubectl` at the cluster.

   ```
   export KUBECONFIG=$PWD/kubeconfig
   ```

## Use the GPU

1. Chat with the model in a browser.

   ```
   open http://gpu-server:8080
   ```

2. Call the OpenAI-compatible API.

   ```
   curl http://gpu-server:8080/v1/chat/completions -H 'Content-Type: application/json' -d '{"messages":[{"role":"user","content":"Hello"}]}'
   ```

3. Check that the model sits in GPU memory.

   ```
   kubectl exec deploy/llama-cpp -- nvidia-smi
   ```

## Limits

- `provision/install.yml` erases `install_disk` on every run.
- `provision/install.yml` answers only `mac_address`; every other machine on the network is ignored.
- If `provision/install.yml` is interrupted, stop its boot server with `sudo pkill dnsmasq`; while it runs, the server reinstalls on every network boot.
- `provision/configure.yml` formats `data_disk` only when no filesystem is labelled `k3s-storage`, and fails when `data_disk` is not a SATA device.
- To force a fresh format of the data disk, rename its label first with `sudo e2label /dev/sda old`.
- Only the llama.cpp model folder is reused after a reinstall; other volumes keep their files on the data disk but are not reattached.
- The server must be powered off before a reinstall; a hung server needs its power button held.
- Without time-slicing, one pod holds the GPU at a time.
- Time-slicing does not isolate GPU memory; two pods share the same 8 GB.
- llama.cpp has no authentication: every device on the network can use the model.
- The first run of `provision/configure.yml`, and any run after changing `llama_model`, downloads the model and fails if that takes more than 30 minutes; rerun it to continue.
- Do not commit `kubeconfig` or `provision/inventory.yml`.
