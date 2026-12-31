# homelab

Infrastructure as code for a GPU server running Qwen4 and a Freebox VM running a Docker Compose stack.

| Machine | Directory | Guide |
|---|---|---|
| 🖥️ GPU server | `gpu-server/` | [`gpu-server/README.md`](gpu-server/README.md) |
| 📦 Freebox VM | `freebox-vm/` | [`freebox-vm/README.md`](freebox-vm/README.md) |

Root symlinks (`provision`, `bootstrap`, `cluster`, `docs`, `ansible.cfg`, `Brewfile`, `.sops.yaml`, `llama-tls.crt`) point into `gpu-server/`, so repository-root paths stay valid.
