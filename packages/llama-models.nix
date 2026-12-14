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
    # sliding window and need only 0.09 GiB.
    #
    # llama.cpp 1.1.1 has indexed (compact) relative bias in flash attention on Vulkan
    # (llama.cpp PR 32898). The graph gives one index per query and key pair, so flash
    # attention stays on. The bias table is [1025, 24, n_tokens]. Version 1.1.0 built a
    # dense bias mask of [heads, n_kv, n_tokens] instead. The dense mask needed 0.79 GiB
    # at 128 rows and grew with ubatch-size. The index tensor needs 0.06 GiB at 128 rows
    # and 0.25 GiB at 512 rows. The table needs 0.01 GiB and the full-attention mask
    # 0.03 GiB at 128 rows.
    #
    # Every layer on the GPU needs about 15.6 GiB at 128 rows. That is over the working
    # ceiling of the card. Do not try it: the model spills into system memory and the
    # kernel kills it.
    #
    # n-cpu-moe = 4 moves the expert weights of layers 0-3 to the CPU and frees 1.5 GiB
    # (0.36 GiB for layer 0, 0.38 GiB for each of layers 1-3). These layers are the
    # prelude, so each one runs once per token. Do not raise the number past 6: layers
    # 6 and 7 run three times per token.
    #
    # Measured on the target with llama.cpp 1.1.1. Short context is 640 tokens. Depth
    # is 128K. Each row gives tg128 and pp512 in t/s.
    #
    #   n-cpu-moe = 4, ubatch 128, short:   38.32 tg, 367.61 pp
    #   n-cpu-moe = 3, ubatch 128, short:   44.91 tg, 441.46 pp
    #   n-cpu-moe = 2, ubatch 128, short:   48.04 tg, 487.44 pp
    #   n-cpu-moe = 3, ubatch 512, depth:   30.61 tg, 420.24 pp
    #   n-cpu-moe = 2, ubatch 512, depth:   33.10 tg, 346.39 +- 117.18 pp
    #
    # The n-cpu-moe = 2 prefill number had one slow repetition. Its decode gain is
    # stable. ubatch 512 gives most of the prefill gain at depth: n-cpu-moe = 4 with
    # ubatch 128 reached 106.41 t/s pp.
    #
    # A llama-server load at 128K with n-cpu-moe = 2 and ubatch 512 used 14.89 GiB of
    # the 15.92 GiB of VRAM. That leaves 0.6 GiB to the 15.5 GiB working ceiling.
    # n-cpu-moe = 3 gives about 0.4 GiB more headroom.
    #
    # Keep the KV cache at q8_0 for as long as it fits, because q4_0 V hurts
    # long-context recall. The 0.6 GiB vision encoder stays on the CPU.
    #
    # DSpark loads and accepts in llama.cpp 1.1.1, but it is slower on this Vulkan
    # target. Measured with llama-server at 128K context, q8_0 KV, ubatch-size 512,
    # two prompts (322 and 365 tokens), three seeds, 128 generated tokens, temp 1.0,
    # top-p 1.0, top-k 0 and min-p 0. Each row gives median t/s and peak VRAM.
    #
    #   Short context, no drafter, n-cpu-moe = 2:   39.13 t/s, 14.67 GiB
    #   Short context, no drafter, n-cpu-moe = 4:   35.39 t/s, 13.91 GiB
    #   Short context, DSpark nmax 2, n-cpu-moe = 4: 25.22 t/s, 15.60 GiB
    #   Short context, DSpark nmax 2, low-VRAM draft: 25.94 t/s, 15.00 GiB
    #   Near-128K, no drafter, n-cpu-moe = 2:       33.21 t/s, 15.15 GiB
    #   Near-128K, DSpark nmax 2, low-VRAM draft:   25.37 t/s, 15.83 GiB
    #
    # The low-VRAM draft uses q8_0 draft KV and spec-draft-n-ubatch 128. Higher
    # spec-draft-n-max (3, 5, 7) and probabilistic draft sampling were slower. The
    # default drafter costs about 1.7 GiB at 128K context, not 0.84 GiB, and the
    # low-VRAM setup still leaves only 98 MiB below the card's 15.92 GiB total.
    # Unsloth measures a 1.11x to 1.17x gain on a fully offloaded B200, so the loss
    # is specific to this build and backend. Do not pin DSpark: keep n-cpu-moe = 2
    # without a drafter.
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
    n-cpu-moe = 2
    n-gpu-layers = all
    no-mmproj-offload = true
    presence-penalty = 0
    repeat-penalty = 1
    temp = 1.0
    top-k = 0
    top-p = 1.0
    ubatch-size = 512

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
