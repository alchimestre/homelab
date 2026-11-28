# Homelab GPU server

Ansible playbooks that install a single-node k3s server with an NVIDIA GPU over PXE, and the manifests that run on it. Commands run from a Mac on the same wired network as the server.

## Files

| Path | Purpose |
|---|---|
| `provision/install.yml` | Wakes the server and installs Ubuntu Server 24.04 unattended; erases the install disk |
| `provision/configure.yml` | Mounts the data disk, installs k3s, saves `kubeconfig`; safe to rerun |
| `provision/group_vars/all.yml` | Settings shared by both playbooks |
| `provision/inventory.example.yml` | Template for the untracked `provision/inventory.yml` |
| `cluster/gpu-operator.yaml` | NVIDIA GPU Operator and an opt-in time-slicing config (2 shares per GPU) |
| `cluster/gpu-smoke-test.yaml` | Pod that runs `nvidia-smi` on one GPU |
| `cluster/ollama.yaml` | Ollama with one GPU; models stored on the data disk |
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

5. Configure the server.

   ```
   ansible-playbook provision/configure.yml
   ```

6. Point `kubectl` at the cluster.

   ```
   export KUBECONFIG=$PWD/kubeconfig
   ```

## Deploy GPU workloads

1. Install the GPU Operator.

   ```
   kubectl apply -f cluster/gpu-operator.yaml
   ```

2. Wait until every pod is `Running` or `Completed`.

   ```
   kubectl get pods -n gpu-operator
   ```

3. Run the smoke test.

   ```
   kubectl apply -f cluster/gpu-smoke-test.yaml
   ```

4. Check that the log lists the GPU.

   ```
   kubectl logs gpu-smoke-test
   ```

5. Delete the smoke test to free the GPU.

   ```
   kubectl delete -f cluster/gpu-smoke-test.yaml
   ```

6. Deploy Ollama.

   ```
   kubectl apply -f cluster/ollama.yaml
   ```

7. Chat with a model.

   ```
   kubectl exec -it deploy/ollama -- ollama run llama3.1:8b
   ```

8. Check that the model runs on the GPU.

   ```
   kubectl exec deploy/ollama -- ollama ps
   ```

9. To call the Ollama API at `http://localhost:11434`, forward its port.

   ```
   kubectl port-forward deploy/ollama 11434
   ```

10. To share the GPU between 2 pods, enable time-slicing on the node.

    ```
    kubectl label node gpu-server nvidia.com/device-plugin.config=time-sliced
    ```

## Limits

- `provision/install.yml` erases `install_disk` on every run.
- `provision/install.yml` answers only `mac_address`; every other machine on the network is ignored.
- If `provision/install.yml` is interrupted, stop its boot server with `sudo pkill dnsmasq`; while it runs, the server reinstalls on every network boot.
- `provision/configure.yml` formats `data_disk` only when no filesystem is labelled `k3s-storage`, and fails when `data_disk` is not a SATA device.
- To force a fresh format of the data disk, rename its label first with `sudo e2label /dev/sda old`.
- Only the Ollama model folder is reused after a reinstall; other volumes keep their files on the data disk but are not reattached.
- The server must be powered off before a reinstall; a hung server needs its power button held.
- Without time-slicing, one pod holds the GPU at a time.
- Time-slicing does not isolate GPU memory; two pods share the same 8 GB.
- Ollama has no authentication and is reachable only through `kubectl`.
- Do not commit `kubeconfig` or `provision/inventory.yml`.
