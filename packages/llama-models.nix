{ pkgs, ... }:

let
  #
  # Inkling 2 Mini
  #

  inklingModelName = "Inkling-2-Mini-UD-Q3_K_XL";

  inklingWeights = pkgs.fetchurl {
    name = "${inklingModelName}.gguf";
    url = "https://huggingface.co/unsloth/Inkling-2-Mini-GGUF/resolve/8078d149286eec7193795413b9e0643da6d11fa1/${inklingModelName}.gguf";
    hash = "sha256-4tA+jJKsIc/w4zCblfQN/SfRglGE8NK8Cdskl5cnNjk=";
  };

  inklingMmproj = pkgs.fetchurl {
    name = "mmproj-F16.gguf";
    url = "https://huggingface.co/unsloth/Inkling-2-Mini-GGUF/resolve/8078d149286eec7193795413b9e0643da6d11fa1/mmproj-F16.gguf";
    hash = "sha256-O/91/+stbgNxunvULjDSan2YrqaB+kSwO1ogiRz6LF8=";
  };

  #
  # Models
  #

  modelFiles = pkgs.runCommand "llama-models-files" { } ''
    mkdir -p "$out/${inklingModelName}"
    ln -s ${inklingWeights} "$out/${inklingModelName}/${inklingModelName}.gguf"
    ln -s ${inklingMmproj} "$out/${inklingModelName}/mmproj-F16.gguf"
  '';

  modelsIni = pkgs.writeText "models.ini" ''
    version = 1

    # 12.7 GiB of weights. The middle layers 6-17 run three times per token, so the 24
    # physical layers need 48 KV cache slots. 8 slots hold full attention: layer 5,
    # layer 11 three times, layer 17 three times, layer 23. They need 2.1 GiB of KV
    # cache at 128K with q8_0 keys and values. The other 40 slots use the 1024-token
    # sliding window and need only 0.09 GiB. The dense relative bias adds 0.79 GiB of
    # scratch at 128 query rows. llama.cpp 1.1.0 has no banded flash attention for this
    # bias on Vulkan, and its dense fallback covers the whole ubatch, so ubatch-size
    # caps it. A 512-token ubatch needs four times as much and does not fit in the
    # headroom below.
    #
    # That is 16.3 GiB with every layer on the GPU, over the 15.5 GiB ceiling of the
    # card, so the model spilled into system memory and the kernel killed it at about
    # 32K tokens.
    #
    # n-cpu-moe = 4 moves the expert weights of layers 0-3 to the CPU and frees 1.5 GiB
    # of VRAM (0.36 GiB for layer 0, 0.38 GiB for each of layers 1-3). These layers are
    # the prelude, so each one runs once per token. llama-bench on the target machine
    # gives 70.08 +- 4.70 t/s with the experts of all layers on the GPU and 33.87 +-
    # 0.96 t/s with the experts of the first 5 layers in RAM (2.1 GiB freed), so 4
    # layers cost about 25% of decode speed. Do not raise the number past 6: layers 6
    # and 7 run three times per token. The 14.7 GiB total leaves 0.8 GiB of headroom.
    #
    # If the service still runs out of VRAM, the fallback order is in
    # docs/vram-budget.md. Keep the KV cache at q8_0 for as long as it fits, because
    # q4_0 V hurts long-context recall. The 0.6 GiB vision encoder stays on the CPU.
    #
    # DSpark costs 0.84 GiB and the 4-layer offload leaves 0.76 GiB, so the drafter
    # needs n-cpu-moe = 5, which frees 0.55 GiB more and returns 0.34 GiB of headroom.
    # Layer 5 holds full attention, so that offload is as expensive per token as two
    # prelude layers. The drafter also loses speed: llama-bench gives 33.87 t/s with the
    # same CPU offload and no drafter, but llama-server with the drafter reached only
    # 10-15 t/s. Unsloth measures a 1.11x to 1.17x gain on a fully offloaded B200, so
    # the loss is specific to this build and backend. Re-test it after a llama.cpp or
    # Mesa upgrade, with and without the drafter at the same n-cpu-moe, before you pin
    # it again.
    #
    # The model card gives temp 1.0, top-p 1.0, top-k off and min-p 0.
    [${inklingModelName}]
    model = ${modelFiles}/${inklingModelName}/${inklingModelName}.gguf
    mmproj = ${modelFiles}/${inklingModelName}/mmproj-F16.gguf
    cache-type-k = q8_0
    cache-type-v = q8_0
    ctx-size = 131072
    flash-attn = true
    jinja = true
    min-p = 0
    n-cpu-moe = 4
    n-gpu-layers = all
    no-mmproj-offload = true
    presence-penalty = 0
    repeat-penalty = 1
    temp = 1.0
    top-k = 0
    top-p = 1.0
    ubatch-size = 128

  '';
in
pkgs.linkFarm "llama-models" [
  {
    name = "models.ini";
    path = modelsIni;
  }
  {
    name = inklingModelName;
    path = "${modelFiles}/${inklingModelName}";
  }
]
