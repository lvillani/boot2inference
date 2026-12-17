# Put the signed EFI image and kernel into the ISO, and expose the unsigned files for
# the signing step in script/build.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  signedDir = builtins.getEnv "B2I_SIGNED_DIR";
  signedEfi = signedDir + "/efi.img";
  signedKernel = signedDir + "/bzImage";
  signedFilesExist =
    signedDir != "" && builtins.pathExists signedEfi && builtins.pathExists signedKernel;

  kernelSource = config.boot.kernelPackages.kernel + "/" + config.system.boot.loader.kernelFile;
  efiTarget = "/boot/efi.img";

  efiEntry = lib.findFirst (
    entry: entry.target == efiTarget
  ) (throw "boot2inference: isoImage.contents has no EFI boot image") config.isoImage.contents;

  isoContents = map (
    entry:
    if entry.target == efiTarget && signedDir != "" then
      entry
      // {
        source = builtins.path {
          name = "boot2inference-efi.img";
          path = signedEfi;
        };
      }
    else if entry.source == kernelSource && signedDir != "" then
      entry
      // {
        source = builtins.path {
          name = "boot2inference-bzImage";
          path = signedKernel;
        };
      }
    else
      entry
  ) config.isoImage.contents;

  isoImage = pkgs.callPackage (inputs.nixpkgs + "/nixos/lib/make-iso9660-image.nix") (
    {
      inherit (config.isoImage) compressImage squashfsCompression volumeID;
      contents = isoContents;
      isoName = "${config.image.baseName}.iso";
      bootable = config.isoImage.makeBiosBootable;
      bootImage = "/isolinux/isolinux.bin";
      syslinux = if config.isoImage.makeBiosBootable then pkgs.syslinux else null;
      squashfsContents = config.isoImage.storeContents;
    }
    // lib.optionalAttrs (config.isoImage.makeUsbBootable && config.isoImage.makeBiosBootable) {
      usbBootable = true;
      isohybridMbrImage = "${pkgs.syslinux}/share/syslinux/isohdpfx.bin";
    }
    // lib.optionalAttrs config.isoImage.makeEfiBootable {
      efiBootable = true;
      efiBootImage = "boot/efi.img";
    }
  );
in
if signedDir != "" && !signedFilesExist then
  throw "boot2inference: B2I_SIGNED_DIR must contain efi.img and bzImage"
else
  {
    system.build.baseEfiImage = efiEntry.source;
    system.build.isoImage = lib.mkIf (signedDir != "") (lib.mkForce isoImage);
    system.build.signingInputs = pkgs.runCommand "boot2inference-signing-inputs" { } ''
      mkdir -p "$out"
      ln -s ${efiEntry.source} "$out/efi.img"
      ln -s ${kernelSource} "$out/bzImage"
    '';
  }
