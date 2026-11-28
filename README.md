# Homelab GPU server

Unattended PXE install of a single-node k3s server with an NVIDIA GPU, and the manifests that run on it. Commands run from a Mac on the same wired network as the server.

## Files

| Path | Purpose |
|---|---|
| `provision/pxe.sh` | Wakes the server and serves an unattended Ubuntu Server 24.04 install that ends with k3s running |
| `cluster/gpu-operator.yaml` | NVIDIA GPU Operator and an opt-in time-slicing config (2 shares per GPU) |
| `cluster/gpu-smoke-test.yaml` | Pod that runs `nvidia-smi` on one GPU |
| `cluster/ollama.yaml` | Ollama with one GPU; models stored on the data disk |
| `Brewfile` | Tools `provision/pxe.sh` needs; `kubectl` and `python3` are also required |

## Settings

Environment variables read by `provision/pxe.sh`.

| Variable | Default | Meaning |
|---|---|---|
| `INSTALL_DISK` | `/dev/nvme0n1` | Disk erased and installed to on every run |
| `DATA_DISK` | `/dev/sda` | SATA disk formatted on the first install, reused afterwards |
| `SERVER_HOSTNAME` | `gpu-server` | Hostname of the server |
| `SERVER_USER` | `ubuntu` | Login user, key-only SSH, passwordless sudo |
| `SSH_PUBLIC_KEY_FILE` | `$HOME/.ssh/id_ed25519.pub` | Public key authorised for `SERVER_USER` |
| `INTERFACE` | interface of the default route | Mac network interface that serves the install |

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

2. Power the server off if it is running.

   ```
   ssh ubuntu@gpu-server sudo poweroff
   ```

3. Start the install with the server's MAC address in lowercase.

   ```
   provision/pxe.sh aa:bb:cc:dd:ee:ff
   ```

4. When the server powers itself off, stop the script with Ctrl-C.
5. Wake the server; it boots from disk and installs k3s on first boot.

   ```
   wakeonlan aa:bb:cc:dd:ee:ff
   ```
6. Fetch the cluster credentials.

   ```
   ssh ubuntu@gpu-server sudo cat /etc/rancher/k3s/k3s.yaml | sed 's/127.0.0.1/gpu-server/' > kubeconfig
   ```

7. Point `kubectl` at the cluster.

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

- `provision/pxe.sh` erases `INSTALL_DISK` on every run and erases `DATA_DISK` on the first run.
- `provision/pxe.sh` answers only the MAC address it is given; every other machine on the network is ignored.
- `DATA_DISK` is formatted only when it is a SATA device with no filesystem labelled `k3s-storage`.
- k3s is not installed when the data disk cannot be mounted; the reason is in `/var/log/cloud-init-output.log` on the server.
- To force a fresh format of the data disk, rename its label first with `sudo e2label /dev/sda old`.
- Only the Ollama model folder is reused after a reinstall; other volumes keep their files on the data disk but are not reattached.
- The server must be powered off before a reinstall; a hung server needs its power button held.
- Without time-slicing, one pod holds the GPU at a time.
- Time-slicing does not isolate GPU memory; two pods share the same 8 GB.
- Ollama has no authentication and is reachable only through `kubectl`.
- Do not commit `kubeconfig`; it holds cluster admin credentials.
