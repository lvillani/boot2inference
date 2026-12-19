# Make GRUB load the signed kernel without a shim under Secure Boot.
#
# Stock GRUB registers the shim_lock verifier under Secure Boot, which needs a
# shim protocol that the ISO does not have. The grub-mkimage wrapper adds
# --disable-shim-lock to turn it off.
#
# GRUB's lockdown verifier still defers kernel verification to shim_lock, so
# patch it to skip that request as well.
final: prev:

let
  inherit (prev) lib;

  # llama.cpp 1.2.0 and newer build Vulkan Shaderc from source and fetch these
  # pins from sources.json. Fetch the same pins here and give CMake a local
  # tree so the Nix build does not use the network.
  shadercTarball = prev.fetchurl {
    url = "https://codeload.github.com/google/shaderc/tar.gz/b64fd42c4a2a9d501c47aca5d3571f7673a5e9cc";
    hash = "sha256-sPc8L1DfXyTnj65tBPHpUTHGXqPqE/2JmKMXpdYypR8=";
  };
  glslangTarball = prev.fetchurl {
    url = "https://codeload.github.com/KhronosGroup/glslang/tar.gz/e1b562a8bed273a02f30b59b66a5d499793cede5";
    hash = "sha256-kHF0okcTxiAsFG8WS/gXg/H7x5yMuCGjDxjxWeuYAxI=";
  };
  spirvToolsTarball = prev.fetchurl {
    url = "https://codeload.github.com/KhronosGroup/SPIRV-Tools/tar.gz/ef96ed763b43b59b33b31b362f09a02b729fa1c9";
    hash = "sha256-gsYhRgg/1VhzWjFxz5fPxHkDyn02hILof5S9RIg8DwA=";
  };
  spirvHeadersTarball = prev.fetchurl {
    url = "https://codeload.github.com/KhronosGroup/SPIRV-Headers/tar.gz/04fd3caa1e8267e4d95c806cad901181728e1006";
    hash = "sha256-OS9IAUCarZxPG3d0XxeZUv1iZOTIvQ/BvEXfpoB79tA=";
  };
  shadercSource =
    prev.runCommand "llama-cpp-shaderc-source"
      {
        nativeBuildInputs = [
          prev.gnutar
          prev.gzip
        ];
      }
      ''
        mkdir -p "$out"
        tar -xzf ${shadercTarball} -C "$out" --strip-components=1
        mkdir -p "$out/third_party/glslang" "$out/third_party/spirv-tools" "$out/third_party/spirv-headers"
        tar -xzf ${glslangTarball} -C "$out/third_party/glslang" --strip-components=1
        tar -xzf ${spirvToolsTarball} -C "$out/third_party/spirv-tools" --strip-components=1
        tar -xzf ${spirvHeadersTarball} -C "$out/third_party/spirv-headers" --strip-components=1
      '';
in
{
  # Muse Glimmer 1.5 vision needs llama.cpp PR 35153 (commit b4db4eb).
  # Nixpkgs 1.1.1 does not include it. The web UI package lock is the same as
  # llama.cpp 1.2.0, so use the 1.2.0 npm dependency hash.
  llama-cpp = prev.llama-cpp.overrideAttrs (old: {
    version = "1.2.0";
    src = prev.fetchFromGitHub {
      owner = "ggml-org";
      repo = "llama.cpp";
      rev = "b4db4ebf88c515e9d525c4065748741e0912e829";
      hash = "sha256-+7LW7yrRtrwTX4lB+OBYvILdVK9lTxnYIAXbPxFgIZk=";
    };
    npmDepsHash = "sha256-DTRhawes52okfj8z8F5fhrU7KeAOUoxyAcb1xaaRyiw=";
    preConfigure =
      builtins.replaceStrings [ "LLAMA_BUILD_NUMBER=12977" ] [ "LLAMA_BUILD_NUMBER=13489" ]
        old.preConfigure;
    cmakeFlags =
      map (
        flag: builtins.replaceStrings [ "=12977" "=1579b02" ] [ "=13489" "=b4db4eb" ] flag
      ) old.cmakeFlags
      ++ lib.optional (lib.any (
        flag: lib.hasPrefix "-DGGML_VULKAN:BOOL=TRUE" flag
      ) old.cmakeFlags) "-DGGML_VULKAN_SHADERC_SOURCE_DIR=${shadercSource}";
    nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [ prev.python3 ];
  });

  llama-cpp-vulkan = prev.llama-cpp-vulkan.override {
    llama-cpp = final.llama-cpp;
  };

  grub2_efi = prev.grub2_efi.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [ ./grub-skip-lockdown-verifier.patch ];
    postInstall = (old.postInstall or "") + ''
      mv $out/bin/grub-mkimage $out/bin/grub-mkimage.real
      cat > $out/bin/grub-mkimage <<EOF
      #!${prev.runtimeShell}
      exec $out/bin/grub-mkimage.real --disable-shim-lock "\$@"
      EOF
      chmod +x $out/bin/grub-mkimage
    '';
  });
}
