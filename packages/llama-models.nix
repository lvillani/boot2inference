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

    # Benchmark data from the target machine (Ryzen 5 3600, RX 9070 16 GB, 16 GB RAM)
    # with llama.cpp 1.1.1 (build 12977). All tests used ctx-size 131072,
    # cache-type-k/v q8_0, flash-attn on, parallel 1, and mmproj on the CPU.
    #
    # Vulkan, server loaded at 128K, short prompt, tg128 in t/s:
    #   n-cpu-moe = 0: 67.9 tg, VRAM 15639 MiB
    #   n-cpu-moe = 1: 42.7 tg, VRAM 15364 MiB
    #   n-cpu-moe = 2: 39.8 tg, VRAM 14974 MiB
    #   n-cpu-moe = 3: 37.2 tg, VRAM 14584 MiB
    #   n-cpu-moe = 4: 34.1 tg, VRAM 14194 MiB
    #
    # n-cpu-moe = 0 is the fastest Vulkan setting. It fits at 128K and leaves
    # 665 MiB of VRAM free. A 127k-token prompt test gave 781 pp t/s and 45.8 tg
    # t/s at depth, with 15723 MiB VRAM used. A 103k-token run reached 16126 MiB.
    #
    # ROCm, server loaded at 128K, same short prompt, tg128 in t/s:
    #   n-cpu-moe = 0: does not fit (fit refusal and OOM)
    #   n-cpu-moe = 1: 56.0 tg, VRAM 16146 MiB
    #   n-cpu-moe = 2: 53.5 tg, VRAM 15718 MiB
    #   n-cpu-moe = 3: 49.7 tg, VRAM 15256 MiB
    #   n-cpu-moe = 4: 46.6 tg, VRAM 14796 MiB
    # The ROCm MoE expert cache slab did not fit at 128K, so ROCm streamed the
    # CPU experts. Vulkan with n-cpu-moe = 0 is faster than the best ROCm setting.
    #
    # ubatch-size, short context (llama-bench pp512). Vulkan at n-cpu-moe = 0:
    #   128: 916 pp, 256: 1166 pp, 512: 1431 pp, 1024: 1429 pp.
    # ROCm at n-cpu-moe = 2:
    #   128: 800 pp, 256: 1087 pp, 512: 1502 pp, 1024: 1499 pp (tg about 60).
    # ubatch-size 512 gives the full prefill speed. ubatch-size 1024 adds 587 MiB
    # VRAM at 128K on Vulkan and gives no speed gain.
    #
    # threads = 6 is better than 12: at n-cpu-moe = 2, 6 threads gave 39.8 tg
    # and 12 threads gave 32.6 tg. At n-cpu-moe = 0 the result was the same.
    #
    # mmproj on the CPU costs no VRAM and no text speed compared with no mmproj.
    # mmproj on the GPU costs 709 MiB VRAM. It made image prefill about 3.6x
    # faster (362 vs 100 t/s), but it does not fit with n-cpu-moe = 0.
    #
    # DSpark adds about 1.05 GiB VRAM on Vulkan. It lost speed at all tested
    # n-cpu-moe values and n-max values:
    #   n-cpu-moe = 3, no draft: 37.2 tg; draft n-max 1: 34.0 tg;
    #   draft n-max 2: 26.7 tg; draft n-max 3: 23.0 tg.
    #   n-cpu-moe = 4, no draft: 34.1 tg; draft n-max 1: 28.8 tg.
    # On ROCm, DSpark reached only 11 to 12 tg and crashed with n-max 2.
    # Keep DSpark off.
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
    n-cpu-moe = 0
    n-gpu-layers = all
    no-mmproj-offload = true
    parallel = 1
    presence-penalty = 0
    repeat-penalty = 1
    temp = 1.0
    threads = 6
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
