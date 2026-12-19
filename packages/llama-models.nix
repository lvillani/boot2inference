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
  # Muse Glimmer 1.5
  #

  museModelName = "Muse-Glimmer-1.5-30B-UD-Q3_K_XL";

  museWeights = pkgs.fetchurl {
    name = "${museModelName}.gguf";
    url = "https://huggingface.co/unsloth/Muse-Glimmer-1.5-30B-GGUF/resolve/2f2d818a542e31d00203291df69713c8fbbf11bf/${museModelName}.gguf";
    hash = "sha256-ilLCfiK4uHOR1gGjeboSLSfcfiO5esekd+heo0z45eA=";
  };

  museMmproj = pkgs.fetchurl {
    name = "mmproj-Muse-Glimmer-1.5-30B-Q8_0.gguf";
    url = "https://huggingface.co/unsloth/Muse-Glimmer-1.5-30B-GGUF/resolve/2f2d818a542e31d00203291df69713c8fbbf11bf/mmproj-Muse-Glimmer-1.5-30B-Q8_0.gguf";
    hash = "sha256-xHEL9lvRQ06AGTIgeokSlEsLABU8dIlJ/XayZvfl60g=";
  };

  #
  # Models
  #

  modelFiles = pkgs.runCommand "llama-models-files" { } ''
    mkdir -p "$out/${inklingModelName}"
    ln -s ${inklingWeights} "$out/${inklingModelName}/${inklingModelName}.gguf"
    ln -s ${inklingMmproj} "$out/${inklingModelName}/mmproj-F16.gguf"

    mkdir -p "$out/${museModelName}"
    ln -s ${museWeights} "$out/${museModelName}/${museModelName}.gguf"
    ln -s ${museMmproj} "$out/${museModelName}/mmproj-Muse-Glimmer-1.5-30B-Q8_0.gguf"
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

    # Muse Glimmer 1.5 is a dense 52-layer vision model. It has 13 full-attention
    # layers and 39 sliding-window layers (window 2048). Unsloth UD-Q3_K_XL is
    # 14.12 GB (13.15 GiB). The f16 KV cache needs 1.63 GiB at 128K for the
    # full-attention layers and 0.08 GiB for the sliding-window layers. With
    # ubatch-size 1024 the model uses 15142 MiB of VRAM at load and 15242 MiB
    # after a 121.8K-token prompt. That fits in 16 GiB, with about 1.0 GiB free.
    #
    # KLD against BF16 (Unsloth, 695K tokens, 10 task areas):
    #   UD-Q2_K_XL: 12.44 GB, avg top-1 91.30%, avg KLD 0.0711
    #   UD-IQ3_M:   13.35 GB, avg top-1 92.52%, avg KLD 0.0545
    #   UD-Q3_K_XL: 14.12 GB, avg top-1 93.35%, avg KLD 0.0454
    #   UD-IQ4_XS:  15.68 GB, avg top-1 94.86%, avg KLD 0.0312
    # UD-Q3_K_XL has 36% lower mean KLD than UD-Q2_K_XL and 2.05 points more
    # top-1. UD-IQ4_XS is 14.60 GiB and does not fit at 128K with the f16 KV
    # cache. UD-Q4_K_XL is a near-lossless conversion of the INT4 QAT model
    # (mean KLD 0.01330 in llama.cpp), but it is 14.61 GiB and does not fit.
    # UD-Q3_K_XL is the largest quant that fits at 128K in 16 GiB of VRAM.
    #
    # The Q8_0 vision encoder is 1.91 GiB and comes from the BF16 encoder. The
    # Q4_K_M encoder (1.55 GiB) comes from the INT4 QAT model, so use the Q8_0
    # encoder with this BF16-derived quant. It stays on the CPU because the GPU
    # has no free VRAM for it. Keep the KV cache at f16 for long-context recall.
    #
    # Benchmark data from the target machine (Ryzen 5 3600, RX 9070 16 GB,
    # 16 GB RAM) with Vulkan llama.cpp 1.2.0 (build 13489, commit b4db4eb).
    # Tests used ctx-size 131072, f16 KV cache, flash-attn on, parallel 1,
    # threads 6 and mmproj on the CPU.
    #
    # Short context (llama-bench, ubatch-size 512): 1139 pp512, 39.6 tg128.
    # Long context (llama-server, 121.8K-token prompt): 823 pp, 34.8 tg.
    #
    # ubatch-size 1024 keeps short pp512 the same (1141), and raises pp2048
    # from 1124 to 1151, pp8192 from 1077 to 1103, and the 121.8K prompt from
    # 823 to 837 pp. tg stays the same (34.7). It adds 294 MiB of VRAM at 128K:
    # 15142 MiB at load and 15242 MiB after the long prompt. ubatch-size 2048
    # reached 1100 pp8192, which is lower, and batch-size above 2048 gave no
    # gain. Use ubatch-size 1024.
    #
    # ROCm 1.1.1 (rdna-boosts) gave 859 pp512 and 36.4 tg128, against 1162 pp
    # and 39.8 tg for Vulkan 1.2.0 in the same llama-bench run. ROCm 1.1.1 also
    # cannot load the Muse Glimmer 1.5 projector ("unknown projector type:
    # muse-glimmer-1.5"): PR 35153 is in 1.2.0. Use the Vulkan 1.2.0 binary.
    #
    # threads 4, 6, 8 and 12 gave 39.6 to 39.7 tg128. 12 threads gave lower
    # pp512 (1124 vs 1139 for 6). The default 6 threads is the best value.
    #
    # q8_0 KV cache saves 806 MiB of VRAM (14042 MiB at load). It gave 38.8
    # tg128 at short context (f16: 39.2) and 35.3 tg and 847 pp at 121.8K
    # (f16: 34.8 tg, 823 pp). Keep f16 for long-context recall: the gain is
    # small and q8_0 can lower recall.
    #
    # flash-attn off gave 1114 pp512 and 39.4 tg128 (on: 1139 pp, 39.6 tg).
    # Keep flash-attn on.
    #
    # DFlash-2 lost speed at all tested settings. The numbers are short-context
    # server tg in t/s:
    #   no drafter, f16 KV, ubatch 512:              39.2
    #   no drafter, q8_0 KV, ubatch 512:             38.8
    #   CPU drafter, f16 KV, n-max 15:                8.1
    #   3 GPU layers, f16 KV, n-max 15:              11.4
    #   all 5 GPU layers, q8_0 KV, n-max 15:         19.8
    #   all 5 GPU layers, q8_0 KV, n-max 7:          20.4
    #   all 5 GPU layers, q8_0 KV, n-max 3:          28.6
    # The CPU drafter used 15347 MiB. The 3-layer GPU drafter used 16170 MiB.
    # The 5-layer GPU drafter needs q8_0 KV and used 15966 MiB. Draft acceptance
    # was low. Keep the drafter off.
    #
    # The model card gives temp 1.0, top-p 0.95 and top-k 64. Reasoning effort
    # defaults to xhigh.
    [${museModelName}]
    model = ${modelFiles}/${museModelName}/${museModelName}.gguf
    mmproj = ${modelFiles}/${museModelName}/mmproj-Muse-Glimmer-1.5-30B-Q8_0.gguf
    cache-type-k = f16
    cache-type-v = f16
    ctx-size = 131072
    flash-attn = true
    jinja = true
    min-p = 0
    n-gpu-layers = all
    no-mmproj-offload = true
    parallel = 1
    presence-penalty = 0
    repeat-penalty = 1
    temp = 1.0
    threads = 6
    top-k = 64
    top-p = 0.95
    ubatch-size = 1024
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
  {
    name = museModelName;
    path = "${modelFiles}/${museModelName}";
  }
]
