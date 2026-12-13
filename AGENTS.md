# AGENTS.md

NixOS flake that builds a boot-only ISO which runs a llama.cpp server on one tuned
gaming PC (Ryzen 5 3600, RX 9070 16 GB). Details in `README.md`.

The agent's machine is not the target. Take every hardware fact from `README.md` and
from the config; do not probe the local machine for GPU, CPU, or memory facts.

## Context window

The 128K context window is fixed: `ctx-size = 131072` is a requirement, not a
parameter to trade. Make a model fit at 128K by freeing VRAM instead: raise
`n-cpu-moe`, keep the vision encoder on the CPU, drop the drafter, or take a smaller
quant. State the VRAM cost you traded when you propose the change.

## Model files

GGUF files are multi-GB binaries. Work from `packages/llama-models.nix` and the
README for model facts. To inspect a GGUF, use `ls -l`, `stat`, or `xxd`/`head` on a
small slice. `cat`, `read`, or any full-file load into memory OOMs the agent.

## Builds

The user runs builds. Agents edit, inspect, and check the source files, then give the
user the command to run (`script/build`, `nix build .#...`).

## Layout

numtide/blueprint flake. Convention-based:

- `hosts/boot2inference/configuration.nix` — the NixOS config (llama-cpp service, avahi,
  wifi, ssh, autologin).
- `packages/*.nix` — flake packages. `llama-models.nix` pins model GGUFs and their
  parameters; `rom.nix` wraps rom.
- `script/` — build and flash entry points.

## Conventions

- Run `nix fmt` after you edit a Nix file. It runs nixfmt over the flake.
- Hardware-specific constants (ngl, model set) assume the README target machine.
  Change them only with that trade-off in mind.
- Keep model lists sorted alphabetically, not appended to the end: the model
  section in `README.md`, the models in `packages/llama-models.nix`, and any
  other model list. Insert new models at their sorted position.
- Keep `configuration.nix` sorted alphabetically: option groups by prefix (`boot.*`,
  `environment.*`, `services.*`, `system.*`), options inside a group, and `let`
  bindings. Write one assignment per line, as `services.getty.autologinUser = "root";`.
  Use an attrset only for `settings`, with sorted keys.
- Commit messages follow Conventional Commits (`feat:`, `fix:`, `chore:`, `docs:`).
